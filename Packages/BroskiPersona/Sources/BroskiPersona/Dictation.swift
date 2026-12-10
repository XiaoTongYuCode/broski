import AVFoundation
import Speech

/// The audio tap owns its buffers only until it returns. Queue owned mono samples.
struct DictationInput: Sendable {
    let samples: AsyncThrowingStream<[Float], Error>
    let continuation: AsyncThrowingStream<[Float], Error>.Continuation

    init() {
        (samples, continuation) = AsyncThrowingStream.makeStream(bufferingPolicy: .bufferingOldest(96))
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        guard let data = buffer.floatChannelData, buffer.frameLength > 0 else { return }
        let mono = (0..<Int(buffer.frameLength)).map { data[0][$0 * buffer.stride] }
        append(mono)
    }

    func append(_ mono: [Float]) {
        if case .dropped = continuation.yield(mono) {
            continuation.finish(throwing: DictationFailure("识别跟不上录音，已暂停。请检查末尾文字后继续。"))
        }
    }
}

struct DictationFailure: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

struct DictationDraft {
    private var committed = ""

    mutating func receive(_ text: String, final: Bool) -> String {
        let display = committed + text
        if final { committed = display }
        return display
    }
}

enum Dictation {
    static func run(_ input: DictationInput, rate: Double,
                    ready: @MainActor @Sendable () throws -> Void,
                    update: @escaping @MainActor @Sendable (String) -> Void) async throws {
        let locale = Locale(identifier: "zh_CN")
        guard SpeechTranscriber.isAvailable,
              await SpeechTranscriber.supportedLocale(equivalentTo: locale) != nil else {
            throw DictationFailure("此设备暂不支持本机普通话识别。")
        }
        let module = SpeechTranscriber(locale: locale, preset: .progressiveTranscription)
        if let install = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
            try await install.downloadAndInstall()
        }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module]) else {
            throw DictationFailure("没有可用的识别音频格式。")
        }
        let analyzer = SpeechAnalyzer(modules: [module])
        try await analyzer.prepareToAnalyze(in: format)
        try Task.checkCancellation()
        let (stream, sink) = AsyncStream<AnalyzerInput>.makeStream()
        try await analyzer.start(inputSequence: stream)
        let results = Task {
            var draft = DictationDraft()
            do {
                for try await result in module.results {
                    let text = String(result.text.characters)
                    await update(draft.receive(text, final: result.isFinal))
                }
            } catch {
                input.continuation.finish()
                throw error
            }
        }
        do {
            try await ready()
            try await convert(input.samples, rate: rate, format: format, sink: sink)
            sink.finish()
            try Task.checkCancellation()
            try await analyzer.finalizeAndFinishThroughEndOfInput()
            try await results.value
        } catch {
            sink.finish()
            results.cancel()
            await analyzer.cancelAndFinishNow()
            throw error
        }
    }

    private static func convert(_ samples: AsyncThrowingStream<[Float], Error>, rate: Double, format: AVAudioFormat,
                                sink: AsyncStream<AnalyzerInput>.Continuation) async throws {
        guard let source = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
              let converter = AVAudioConverter(from: source, to: format) else {
            throw DictationFailure("无法转换麦克风音频。")
        }
        converter.primeMethod = .none
        for try await chunk in samples {
            try Task.checkCancellation()
            guard !chunk.isEmpty, let buffer = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: AVAudioFrameCount(chunk.count)) else { continue }
            buffer.frameLength = buffer.frameCapacity
            buffer.floatChannelData![0].update(from: chunk, count: chunk.count)
            let capacity = AVAudioFrameCount(ceil(Double(chunk.count) * format.sampleRate / rate)) + 64
            guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else {
                throw DictationFailure("无法分配音频缓冲区。")
            }
            let once = SingleBuffer(buffer)
            var error: NSError?
            let status = converter.convert(to: output, error: &error) { _, state in
                guard let next = once.take() else { state.pointee = .noDataNow; return nil }
                state.pointee = .haveData
                return next
            }
            if let error { throw error }
            guard status != .error else { throw DictationFailure("音频转换失败。") }
            if output.frameLength > 0 { sink.yield(AnalyzerInput(buffer: output)) }
        }
    }
}

// AVAudioConverter invokes its input block synchronously within a single convert call.
private final class SingleBuffer: @unchecked Sendable {
    private var value: AVAudioPCMBuffer?
    init(_ value: AVAudioPCMBuffer) { self.value = value }
    func take() -> AVAudioPCMBuffer? { defer { value = nil }; return value }
}
