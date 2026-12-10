#if os(macOS)
@preconcurrency import AVFoundation
import Accelerate

/// Capture input independently of the current speaker and its sample rate.
/// Session configuration, callbacks and teardown share a serial queue across turns.
final class MacMicrophone: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    static let rate = 48_000.0
    private static let queue = DispatchQueue(label: "Broski.microphone")
    private let session = AVCaptureSession()
    private let stream: DictationInput?
    private let report: @Sendable (Double, Double) -> Void
    private let failure: @Sendable (String) -> Void
    private var timer: DispatchSourceTimer?
    private var lastBuffer = ContinuousClock.now

    init(stream: DictationInput?, report: @escaping @Sendable (Double, Double) -> Void,
         failure: @escaping @Sendable (String) -> Void) {
        self.stream = stream
        self.report = report
        self.failure = failure
    }

    func start() {
        Self.queue.async { [self] in
            guard let device = AVCaptureDevice.default(for: .audio) else {
                failure("没有麦克风。请连接设备，在系统设置的声音输入中选中它，再点耳朵。")
                return
            }
            do {
                let input = try AVCaptureDeviceInput(device: device)
                let output = AVCaptureAudioDataOutput()
                output.audioSettings = [
                    AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: Self.rate,
                    AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 32,
                    AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false
                ]
                guard session.canAddInput(input) else { throw DictationFailure("无法打开麦克风，请检查系统声音输入。") }
                session.addInput(input)
                guard session.canAddOutput(output) else { throw DictationFailure("无法读取麦克风，请重新连接。") }
                session.addOutput(output)
                output.setSampleBufferDelegate(self, queue: Self.queue)
                session.startRunning()
                guard session.isRunning else { throw DictationFailure("麦克风启动失败，请检查系统声音输入。") }
                lastBuffer = .now
                let timer = DispatchSource.makeTimerSource(queue: Self.queue)
                timer.schedule(deadline: .now() + 1, repeating: 1)
                timer.setEventHandler { [weak self] in
                    guard let self else { return }
                    if !session.isRunning || ContinuousClock.now - lastBuffer > .seconds(6) {
                        failure("麦克风已断开或没有音频输入，请重新连接后再点耳朵。")
                    }
                }
                self.timer = timer
                timer.resume()
            } catch { failure(error.localizedDescription) }
        }
    }

    func stop() {
        Self.queue.async { [self] in
            timer?.cancel()
            timer = nil
            session.stopRunning()
            for output in session.outputs { session.removeOutput(output) }
            for input in session.inputs { session.removeInput(input) }
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput buffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let count = CMSampleBufferGetNumSamples(buffer)
        guard count > 0 else { return }
        guard let description = CMSampleBufferGetFormatDescription(buffer),
              let format = CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee,
              format.mSampleRate == Self.rate, format.mChannelsPerFrame == 1,
              format.mBitsPerChannel == 32, format.mFormatFlags & kAudioFormatFlagIsFloat != 0,
              let data = CMSampleBufferGetDataBuffer(buffer) else {
            failure("麦克风格式不可用，请切换声音输入后重试。")
            return
        }
        var samples = [Float](repeating: 0, count: count)
        let result = samples.withUnsafeMutableBytes {
            CMBlockBufferCopyDataBytes(data, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!)
        }
        guard result == noErr else { return }
        lastBuffer = .now
        stream?.append(samples)
        var rms: Float = 0
        vDSP_rmsqv(samples, 1, &rms, vDSP_Length(count))
        report(20 * log10(max(Double(rms), 0.0001)), Double(count) / Self.rate)
    }
}
#endif
