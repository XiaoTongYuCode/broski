import AVFoundation
import Testing
@testable import BroskiPersona

struct DictationTests {
    @Test func replacesInterimWordsAndPreservesFinalSegments() {
        var draft = DictationDraft()
        #expect(draft.receive("打", final: false) == "打")
        #expect(draft.receive("打开文件。", final: true) == "打开文件。")
        #expect(draft.receive("读第十", final: false) == "打开文件。读第十")
        #expect(draft.receive("读第十二页。", final: true) == "打开文件。读第十二页。")
    }

    @Test func captureOwnsSamplesAfterTapReturns() async throws {
        let input = DictationInput()
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 2))
        buffer.frameLength = 2
        buffer.floatChannelData![0][0] = 0.25
        buffer.floatChannelData![0][1] = -0.5
        input.append(buffer)
        buffer.floatChannelData![0][0] = 0
        input.continuation.finish()
        var it = input.samples.makeAsyncIterator()
        let first = try await it.next()
        #expect(first == [0.25, -0.5])
        let end = try await it.next()
        #expect(end == nil)
    }
}

extension DictationTests {
    @Test func monoCapturePreservesOrderAndFinishesBetweenTurns() async throws {
        for _ in 0..<3 {
            let input = DictationInput()
            input.append([0.25, -0.5])
            input.append([0, 0.125])
            input.continuation.finish()
            var chunks: [[Float]] = []
            for try await chunk in input.samples { chunks.append(chunk) }
            #expect(chunks == [[0.25, -0.5], [0, 0.125]])
        }
    }

    @Test func overloadedCaptureReportsDroppedAudio() async throws {
        let input = DictationInput()
        for _ in 0..<1000 { input.append([0]) }
        input.continuation.finish()
        do {
            for try await _ in input.samples {}
            Issue.record("Dropped audio must not be submitted as a complete utterance")
        } catch is DictationFailure {}
    }
}
