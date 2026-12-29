import SwiftUI
@preconcurrency import AVFoundation
import CoreImage

@MainActor
final class CameraModel: ObservableObject {
    let session = AVCaptureSession()
    /// Horizontal field of view of the sensor's long axis, in degrees (sizes the reticle).
    @Published private(set) var fieldOfView: Double = 63
    @Published private(set) var denied = false
    /// Long exposure at the sensor's top ISO with focus held at infinity, so bright stars show in the preview.
    /// Daylight turns the picture white; switch it off then.
    @Published var nightMode = true { didSet { applyExposure() } }
    /// What the camera is actually doing, for the debug readout ("night 1/10 s · ISO 2304").
    @Published private(set) var exposureNote = ""
    private var device: AVCaptureDevice?
    private var configured = false
    private let frames = FrameGrabber()
    private let frameQueue = DispatchQueue(label: "camera.frames")

    func start() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: configureAndRun()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { ok in
                Task { @MainActor in ok ? self.configureAndRun() : (self.denied = true) }
            }
        default: denied = true
        }
    }

    private func configureAndRun() {
        if !configured {
            guard let dev = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
                  let input = try? AVCaptureDeviceInput(device: dev), session.canAddInput(input) else { denied = true; return }
            session.beginConfiguration()
            session.sessionPreset = .high
            session.addInput(input)
            // Frames for snapshot calibration; only the newest one is kept.
            let out = AVCaptureVideoDataOutput()
            out.alwaysDiscardsLateVideoFrames = true
            out.setSampleBufferDelegate(frames, queue: frameQueue)
            if session.canAddOutput(out) { session.addOutput(out) }
            session.commitConfiguration()
            fieldOfView = Double(dev.activeFormat.videoFieldOfView)
            device = dev
            configured = true
        }
        let s = session
        // Exposure settings go on once the session runs; starting it applies the preset's defaults.
        DispatchQueue.global(qos: .userInitiated).async {
            if !s.isRunning { s.startRunning() }
            Task { @MainActor in self.applyExposure() }
        }
    }

    /// The newest camera frame, upright and brightened so faint stars show, or nil before the first frame arrives.
    func snapshotImage() -> UIImage? {
        guard let buffer = frames.latest() else { return nil }
        var image = CIImage(cvPixelBuffer: buffer).oriented(.right)   // the sensor is landscape; the app is portrait
        image = image.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: 1.2])
            .applyingFilter("CIGammaAdjust", parameters: ["inputPower": 0.75])
        guard let cg = CIContext().createCGImage(image, from: image.extent) else { return nil }
        return UIImage(cgImage: cg)
    }

    /// The longest exposure and highest ISO the active camera format allows, for the session log.
    var formatLimits: String {
        guard let f = device?.activeFormat else { return "no camera" }
        return String(format: "max exposure %.2f s · max ISO %.0f", f.maxExposureDuration.seconds, f.maxISO)
    }

    /// What the sensor is really doing right now (it can differ from what was asked for).
    var liveExposure: String {
        guard let d = device else { return "no camera" }
        return String(format: "1/%.0f s ISO %.0f frame 1/%.0f s focus %.2f", 1 / d.exposureDuration.seconds, d.iso,
                      1 / max(d.activeVideoMaxFrameDuration.seconds, 1e-6), d.lensPosition)
    }

    private func applyExposure() {
        guard let dev = device, (try? dev.lockForConfiguration()) != nil else { return }
        defer { dev.unlockForConfiguration() }
        if nightMode {
            // Capped at 1/10 s: 1/4 s left the preview a frame or more behind the overlay, which follows the gyro at 30 Hz.
            let f = dev.activeFormat
            let slowestFPS = f.videoSupportedFrameRateRanges.map(\.minFrameRate).min() ?? 30
            let seconds = min(0.1, f.maxExposureDuration.seconds, 1 / slowestFPS)
            let d = CMTime(seconds: seconds, preferredTimescale: 1_000_000)
            dev.activeVideoMaxFrameDuration = d
            dev.activeVideoMinFrameDuration = d
            dev.setExposureModeCustom(duration: d, iso: f.maxISO)
            if dev.isLockingFocusWithCustomLensPositionSupported { dev.setFocusModeLocked(lensPosition: 1) }   // 1 = farthest
            exposureNote = String(format: "night 1/%.0f s · ISO %.0f", 1 / seconds, f.maxISO)
        } else {
            dev.activeVideoMinFrameDuration = .invalid   // .invalid restores the format's default frame rate
            dev.activeVideoMaxFrameDuration = .invalid
            if dev.isExposureModeSupported(.continuousAutoExposure) { dev.exposureMode = .continuousAutoExposure }
            if dev.isFocusModeSupported(.continuousAutoFocus) { dev.focusMode = .continuousAutoFocus }
            exposureNote = "auto exposure"
        }
    }
}

struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }

    func makeUIView(context: Context) -> PreviewView {
        let v = PreviewView()
        v.previewLayer.session = session
        v.previewLayer.videoGravity = .resizeAspectFill
        return v
    }
    func updateUIView(_ uiView: PreviewView, context: Context) {}
}

/// Keeps the newest frame from the video output. Called on the frame queue, read on the main thread.
final class FrameGrabber: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var buffer: CVPixelBuffer?

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let b = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        lock.lock(); buffer = b; lock.unlock()
    }

    func latest() -> CVPixelBuffer? { lock.lock(); defer { lock.unlock() }; return buffer }
}
