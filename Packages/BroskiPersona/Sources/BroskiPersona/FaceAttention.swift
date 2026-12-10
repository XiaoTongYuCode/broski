@preconcurrency import AVFoundation
import Foundation
import Vision

/// Shares one camera between optional eye contact and window gestures.
/// Nothing leaves the device; frames are analysed with Vision and dropped.
@MainActor
@Observable
public final class FaceAttention {
    public enum Status: Equatable, Sendable {
        case off, starting, watching, sawYou, denied, unavailable
    }

    public private(set) var status: Status = .off
    private let engine: PersonaEngine
    private var tracker: CameraTracker?
    private var lastSeen: Date?

    public init(engine: PersonaEngine) {
        self.engine = engine
    }

    public private(set) var isOn = false
    public private(set) var seesHand = false
    public private(set) var handFeedback: String?
    @ObservationIgnored private var gestures = HandGestures()
    @ObservationIgnored private var lastHand: Double = 0
    @ObservationIgnored private var feedbackUntil: Double = 0
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var active = true
    @ObservationIgnored private var trackingHands = false
    @ObservationIgnored private var target: UUID?
    @ObservationIgnored private var expectedZoom: Double?

    public func toggle() { isOn ? stop() : start() }
    public func start() { guard !isOn else { return }; isOn = true; configure() }
    public func stop() {
        isOn = false
        configure()
    }

    public func setActive(_ value: Bool) {
        guard value != active else { return }
        active = value
        configure()
    }

    private func configure() {
        generation += 1
        gestures = HandGestures()
        seesHand = false
        handFeedback = nil
        lastHand = 0
        guard active, isOn else {
            tracker?.stop()
            tracker = nil
            status = .off
            engine.attend(to: nil, source: .face)
            return
        }
        let token = generation
        status = .starting
        Task {
            let allowed = await Self.requestAccess()
            guard generation == token else { return }
            guard allowed else {
                isOn = false
                status = .denied
                return
            }
            let camera = CameraTracker { [weak self] source, center, hand, time in
                Task { @MainActor in
                    guard let self, self.tracker === source else { return }
                    self.receive(center)
                    let needsHands = self.engine.windows.count > 0
                    if needsHands != self.trackingHands {
                        self.trackingHands = needsHands
                        source.setHandTracking(needsHands)
                        self.gestures = HandGestures()
                        self.seesHand = false
                        self.handFeedback = nil
                        self.lastHand = 0
                    }
                    if needsHands { self.receiveHand(hand, time: time) }
                }
            }
            trackingHands = engine.windows.count > 0
            camera.setHandTracking(trackingHands)
            guard camera.start() else {
                isOn = false
                status = .unavailable
                return
            }
            tracker = camera
            status = .watching
        }
    }

    private func receiveHand(_ sample: HandSample?, time: Double) {
        if sample != nil { lastHand = time }
        let visible = time - lastHand < 0.32 && lastHand > 0
        if seesHand != visible { seesHand = visible }
        if handFeedback != nil && time > feedbackUntil { handFeedback = nil }
        let windows = engine.windows
        guard let current = windows.current else { target = nil; return }
        if target != current.id || expectedZoom != current.zoom {
            gestures = HandGestures()
            target = current.id
            expectedZoom = current.zoom
        }
        guard let action = gestures.update(sample, zoom: current.zoom) else { return }
        switch action {
        case .move(let direction):
            guard windows.count > 1 else { return }
            windows.move(by: direction)
            handFeedback = "\(direction > 0 ? "←" : "→")  \(windows.index + 1) / \(windows.count)"
        case .zoom(let value):
            windows.setZoom(value)
            handFeedback = value >= WindowOrbit.fillZoom ? "已铺满" : "缩放 \(Int((value * 100).rounded()))%"
        }
        target = windows.selected
        expectedZoom = windows.current?.zoom
        feedbackUntil = time + 0.85
    }

    private func receive(_ center: SIMD2<Double>?) {
        guard tracker != nil else { return }
        guard let center else {
            if let lastSeen, Date().timeIntervalSince(lastSeen) > 1.5, status == .sawYou { status = .watching }
            return
        }
        // First sighting after a while: a little hello.
        if lastSeen.map({ Date().timeIntervalSince($0) > 4 }) ?? true {
            engine.perform(.smile)
        }
        lastSeen = Date()
        status = .sawYou
        // The camera sits above the screen: bias the target down so Broski looks at your eyes,
        // not over your head. Exaggerate a little so small head moves are noticeable.
        engine.attend(to: SIMD2(center.x * 1.4, center.y * 1.2 - 0.15), source: .face)
    }

    private static func requestAccess() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .video)
        default: return false
        }
    }
}

/// Camera + Vision pipeline. Lives off the main actor; reports face centres in -1…1 (+y up,
/// +x towards the viewer's right as they face the screen), or nil when no face is visible.
private final class CameraTracker: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "broski.camera", qos: .userInitiated)
    private let report: @Sendable (CameraTracker, SIMD2<Double>?, HandSample?, Double) -> Void
    private let faces = VNDetectFaceRectanglesRequest()
    private let hands = VNDetectHumanHandPoseRequest()
    private var detectHands = false
    private var lastFrame = -Double.infinity

    init(report: @escaping @Sendable (CameraTracker, SIMD2<Double>?, HandSample?, Double) -> Void) {
        self.report = report
        super.init()
        hands.maximumHandCount = 1
    }

    func setHandTracking(_ enabled: Bool) {
        queue.async { self.detectHands = enabled }
    }

    func start() -> Bool {
        #if os(iOS)
        let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front)
        #else
        let device = AVCaptureDevice.default(for: .video)
        #endif
        guard let device, let input = try? AVCaptureDeviceInput(device: device) else { return false }

        session.beginConfiguration()
        session.sessionPreset = .vga640x480
        guard session.canAddInput(input) else { session.commitConfiguration(); return false }
        session.addInput(input)
        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: queue)
        guard session.canAddOutput(output) else { session.commitConfiguration(); return false }
        session.addOutput(output)
        if let connection = output.connection(with: .video) {
            #if os(iOS)
            if connection.isVideoRotationAngleSupported(90) { connection.videoRotationAngle = 90 }
            #endif
            if connection.isVideoMirroringSupported {
                connection.automaticallyAdjustsVideoMirroring = false
                connection.isVideoMirrored = false
            }
        }
        session.commitConfiguration()
        queue.async { self.session.startRunning() }
        return true
    }

    func stop() {
        queue.async { self.session.stopRunning() }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let time = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
        guard time.isFinite, time - lastFrame >= 1.0 / 16,
              let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        lastFrame = time
        var requests: [VNRequest] = [faces]
        if detectHands { requests.append(hands) }
        do {
            try VNImageRequestHandler(cvPixelBuffer: pixels, orientation: .up).perform(requests)
        } catch {
            report(self, nil, nil, time)
            return
        }
        let center = faces.results?.max(by: { $0.boundingBox.width < $1.boundingBox.width }).map {
            SIMD2((0.5 - Double($0.boundingBox.midX)) * 2, (Double($0.boundingBox.midY) - 0.5) * 2)
        }
        let aspect = Double(CVPixelBufferGetWidth(pixels)) / Double(CVPixelBufferGetHeight(pixels))
        let hand = detectHands ? hands.results?.first.flatMap { HandSample.read($0, aspect: aspect, time: time) } : nil
        report(self, center, hand, time)
    }
}
