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
        dictationError = nil
        dictating = true
        start(transcribe: true)
    }

    public func finishDictation() {
        guard dictating, !finishing else { return }
        guard status == .listening else { stop(); return }
        finishing = true
        releaseAudio()
        inputStream?.continuation.finish()
    }

    private func start(transcribe: Bool) {
        generation += 1
        let id = generation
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
                let audio = AVAudioEngine()
                let input = audio.inputNode
                let format = input.outputFormat(forBus: 0)
                guard format.sampleRate > 0, format.channelCount > 0 else {
                    fail()
                    return
                }
                if transcribe {
                    let stream = DictationInput()
                    inputStream = stream
                    let prefix = transcript.isEmpty ? "" : transcript + "\n"
                    recognition = Task {
                        do {
                            try await Dictation.run(stream, rate: format.sampleRate) {
                                guard self.generation == id else { throw CancellationError() }
                                try self.listen(audio, id: id, stream: stream)
                            } update: { text in
                                if self.generation == id { self.transcript = prefix + text }
                            }
                        } catch {
                            if self.generation == id { self.dictationError = error.localizedDescription }
                        }
                        if self.generation == id { self.stop() }
                    }
                } else {
                    try listen(audio, id: id, stream: nil)
                }
            } catch { fail() }
        }
    }

    private func listen(_ audio: AVAudioEngine, id: Int, stream: DictationInput?) throws {
        capture = audio
        audio.inputNode.installTap(onBus: 0, bufferSize: 2048, format: nil,
                                   block: Self.meter(stream) { [weak self] level, dt in
            Task { @MainActor in
                guard let self, self.generation == id, self.status == .listening else { return }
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

    private func fail() {
        stop()
        status = .unavailable
    }

    public func stop() {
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
