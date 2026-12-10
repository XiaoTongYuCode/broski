import Accelerate
import AVFoundation
import Observation

@Observable @MainActor
public final class VoiceAttention {
    public enum Status { case off, starting, listening, denied, unavailable }
    public private(set) var status = Status.off
    public var isOn: Bool { status == .starting || status == .listening }

    public var transcript = ""
    public private(set) var dictating = false
    public private(set) var finishing = false
    public private(set) var dictationError: String?
    public private(set) var continuous = false
    @ObservationIgnored private var sendOnFinish = false
    @ObservationIgnored private var lastSpeech = ContinuousClock.now
    @ObservationIgnored private var utterance = ""
    @ObservationIgnored private var pending: (id: UUID, draft: String, remainder: String)?
    public private(set) var liveText = ""
    @ObservationIgnored private var hideText: Task<Void, Never>?
    #if os(macOS)
    private var microphone: MacMicrophone?
    #endif
    private var inputStream: DictationInput?
    private var recognition: Task<Void, Never>?

    private let persona: PersonaEngine
    private var capture: AVAudioEngine?
    private var generation = 0
    private var dynamics = VoiceDynamics()
    private var monitor: Task<Void, Never>?
    #if os(iOS)
    private var ownsSession = false
    #endif

    public init(engine: PersonaEngine) { persona = engine }

    public func toggle() {
        if isOn { stop(); return }
        start(transcribe: false)
    }

    public func startDictation() {
        stop()
        beginDictation()
    }

    private func beginDictation() {
        utterance = ""
        lastSpeech = .now
        dictationError = nil
        dictating = true
        start(transcribe: true)
    }

    public func setContinuous(_ enabled: Bool) {
        continuous = enabled && persona.conversation.online
        lastSpeech = .now
    }

    public func sendDraft() {
        if dictating { finishDictation(send: true); return }
        send(transcript, keeping: "")
    }

    private func send(_ text: String, keeping remainder: String) {
        guard let id = persona.conversation.submit(text) else { continuous = false; return }
        pending = (id, transcript, remainder)
    }

    // Only remove a draft after admission. Never erase edits made while waiting.
    public func checkConversation() {
        let bridge = persona.conversation
        bridge.tick()
        if !bridge.online { continuous = false }
        if let pending, !bridge.sending {
            self.pending = nil
            guard bridge.accepted == pending.id else { continuous = false; return }
            if transcript == pending.draft { transcript = pending.remainder }
            if continuous && !isOn && !dictating { beginDictation() }
        }
        if continuous, dictating, !finishing, status == .listening,
           !utterance.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           ContinuousClock.now - lastSpeech >= .milliseconds(1500) {
            finishDictation(send: true)
        }
    }

    public func finishDictation(send: Bool = false) {
        if !send { continuous = false }
        guard dictating, !finishing else { return }
        guard status == .listening else { stop(); return }
        sendOnFinish = send
        finishing = true
        releaseAudio()
        inputStream?.continuation.finish()
    }

    private func start(transcribe: Bool) {
        generation += 1
        let id = generation
        dictationError = nil
        status = .starting
        Task { [self] in
            let allowed = await AVCaptureDevice.requestAccess(for: .audio)
            guard generation == id else { return }
            guard allowed else { stop(); status = .denied; return }
            do {
                #if os(iOS)
                let session = AVAudioSession.sharedInstance()
                try session.setCategory(.playAndRecord, mode: .default, options: [.mixWithOthers])
                try session.setActive(true)
                ownsSession = true
                #endif
                #if os(macOS)
                guard AVCaptureDevice.default(for: .audio) != nil else {
                    fail("没有麦克风。请在系统设置的声音输入中选择设备，再点耳朵。")
                    return
                }
                let rate = MacMicrophone.rate
                #else
                let audio = AVAudioEngine()
                let input = audio.inputNode
                let format = input.outputFormat(forBus: 0)
                guard format.sampleRate > 0, format.channelCount > 0 else {
                    fail()
                    return
                }
                let rate = format.sampleRate
                #endif
                if transcribe {
                    let stream = DictationInput()
                    inputStream = stream
                    let previous = transcript
                    let prefix = previous.isEmpty ? "" : previous + "\n"
                    recognition = Task {
                        do {
                            try await Dictation.run(stream, rate: rate) {
                                guard self.generation == id else { throw CancellationError() }
                                #if os(macOS)
                                self.listen(id: id, stream: stream)
                                #else
                                try self.listen(audio, id: id, stream: stream)
                                #endif
                            } update: { text in
                                guard self.generation == id else { return }
                                if self.utterance != text { self.lastSpeech = .now; self.persona.heardSpeech() }
                                self.hideText?.cancel()
                                self.liveText = text.trimmingCharacters(in: .whitespacesAndNewlines)
                                self.utterance = text
                                self.transcript = prefix + text
                            }
                        } catch {
                            if self.generation == id { self.dictationError = error.localizedDescription }
                        }
                        guard self.generation == id else { return }
                        let submit = self.sendOnFinish && self.dictationError == nil
                        let resume = self.continuous && submit
                        self.stop()
                        if submit {
                            self.continuous = resume
                            self.send(self.utterance, keeping: previous)
                        }
                    }
                } else {
                    #if os(macOS)
                    listen(id: id, stream: nil)
                    #else
                    try listen(audio, id: id, stream: nil)
                    #endif
                }
            } catch { fail() }
        }
    }

    #if os(macOS)
    private func listen(id: Int, stream: DictationInput?) {
        let mic = MacMicrophone(stream: stream, report: { [weak self] level, dt in
            Task { @MainActor in
                guard let self, self.generation == id, self.microphone != nil else { return }
                if self.status == .starting { self.status = .listening }
                if level > -36 { self.lastSpeech = .now; self.persona.heardSpeech() }
                self.persona.voiceResponse = self.dynamics.sample(level: level, duration: dt)
            }
        }, failure: { [weak self] message in
            Task { @MainActor in
                guard let self, self.generation == id, self.microphone != nil else { return }
                self.fail(message)
            }
        })
        microphone = mic
        mic.start()
    }
    #else
    private func listen(_ audio: AVAudioEngine, id: Int, stream: DictationInput?) throws {
        capture = audio
        audio.inputNode.installTap(onBus: 0, bufferSize: 2048, format: nil,
                                   block: Self.meter(stream) { [weak self] level, dt in
            Task { @MainActor in
                guard let self, self.generation == id, self.status == .listening else { return }
                if level > -36 { self.lastSpeech = .now; self.persona.heardSpeech() }
                self.persona.voiceResponse = self.dynamics.sample(level: level, duration: dt)
            }
        })
        try audio.start()
        status = .listening
        monitor = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled, let self, self.generation == id else { return }
                if !audio.isRunning { self.fail(); return }
            }
        }
    }

    private nonisolated static func meter(_ stream: DictationInput?, _ report: @escaping @Sendable (Double, Double) -> Void) -> AVAudioNodeTapBlock {
        { buffer, _ in
            guard let data = buffer.floatChannelData, buffer.frameLength > 0 else { return }
            stream?.append(buffer)
            var rms: Float = 0
            vDSP_rmsqv(data[0], vDSP_Stride(buffer.stride), &rms, vDSP_Length(buffer.frameLength))
            report(20 * log10(max(Double(rms), 0.0001)), Double(buffer.frameLength) / buffer.format.sampleRate)
        }
    }

    #endif

    private func fail(_ message: String = "麦克风不可用，请检查声音输入。") {
        dictationError = message
        stop()
        status = .unavailable
    }

    public func stop() {
        if !liveText.isEmpty {
            hideText?.cancel()
            hideText = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(4)) } catch { return }
                self?.liveText = ""
            }
        }
        continuous = false
        sendOnFinish = false
        generation += 1
        inputStream?.continuation.finish()
        inputStream = nil
        recognition?.cancel()
        recognition = nil
        dictating = false
        finishing = false
        releaseAudio()
    }

    private func releaseAudio() {
        #if os(macOS)
        microphone?.stop()
        microphone = nil
        #endif
        monitor?.cancel()
        monitor = nil
        capture?.stop()
        capture?.inputNode.removeTap(onBus: 0)
        capture = nil
        #if os(iOS)
        if ownsSession {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            ownsSession = false
        }
        #endif
        dynamics = VoiceDynamics()
        persona.voiceResponse = PoseDelta()
        status = .off
    }
}
