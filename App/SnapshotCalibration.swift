import SwiftUI
import SkyCore

/// Compass calibration from a snapshot: freeze a camera frame together with the sensor reading, lower the phone,
/// then drag and twist the predicted star rings onto the stars in the picture. Nothing has to be tapped while
/// aiming at a star you can barely see, and a bump from tapping doesn't matter: the picture and the reading are
/// taken at the same moment, after a short countdown.
struct SnapshotCalibrationView: View {
    @EnvironmentObject var tracker: TargetTracker
    @EnvironmentObject var camera: CameraModel
    @Environment(\.dismiss) private var dismiss

    @State private var countdown: Int?
    @State private var frozen: (image: UIImage, snapshot: TargetTracker.Snapshot)?
    @State private var problem: String?
    // Alignment: rings are turned `angle` clockwise about the screen centre, then slid by `shift` (screen points).
    @State private var shift: CGSize = .zero
    @State private var angle: Angle = .zero
    @GestureState private var dragging: CGSize = .zero
    @GestureState private var turning: Angle = .zero
    @State private var zoom: CGFloat = 1
    @GestureState private var pinching: CGFloat = 1

    var body: some View {
        GeometryReader { geo in
            let size = geo.size, focal = (size.height / 2) / tan(camera.fieldOfView * .pi / 360)
            ZStack {
                if let frozen {
                    stage(frozen, size: size, focal: focal)
                        .scaleEffect(zoom * pinching)
                        .gesture(alignGesture.simultaneously(with: MagnificationGesture().updating($pinching) { v, s, _ in s = v }
                            .onEnded { zoom = min(max(zoom * $0, 1), 6) }))
                    alignControls(frozen, focal: focal)
                } else {
                    CameraPreview(session: camera.session)
                    SkyOverlay(size: size, fieldOfView: camera.fieldOfView)
                    aimControls
                }
            }
            .frame(width: size.width, height: size.height)
            .clipped()
        }
        .ignoresSafeArea()
        .background(Color.black)
    }

    // MARK: Aiming

    private var aimControls: some View {
        VStack(spacing: 14) {
            card {
                Text("Snapshot calibration").font(.headline)
                Text("Point the camera at a patch of sky with a few bright stars you can see in the picture. Tap Capture, then hold still for the countdown.")
                    .font(.callout)
                if let problem { Text(problem).font(.callout.weight(.semibold)).foregroundStyle(.orange) }
            }
            .padding(.top, 60)
            Spacer()
            if let countdown {
                Text("Hold still… \(countdown)").font(.largeTitle.weight(.bold)).shadow(radius: 4)
            }
            HStack(spacing: 12) {
                Button("Cancel") { dismiss() }.buttonStyle(.bordered).controlSize(.large)
                Button { startCountdown() } label: { Label("Capture", systemImage: "camera.circle.fill").frame(maxWidth: .infinity, minHeight: 44) }
                    .buttonStyle(.borderedProminent).controlSize(.large).disabled(countdown != nil)
            }
            .padding(.horizontal, 20).padding(.bottom, 40)
        }
    }

    private func startCountdown() {
        problem = nil
        countdown = 2
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        Task { @MainActor in
            for n in [1, 0] {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                countdown = n > 0 ? n : nil
                UIImpactFeedbackGenerator(style: n > 0 ? .light : .heavy).impactOccurred()
            }
            // Take the picture and the sensor reading together.
            guard let image = camera.snapshotImage(), let snap = tracker.takeSnapshot() else {
                problem = "The camera or sensors aren't ready yet. Try again."; return
            }
            guard snap.marks.contains(where: { $0.mag < 2.5 }) else {
                problem = "No bright stars in that view. Aim somewhere with a few bright stars."; return
            }
            frozen = (image, snap); shift = .zero; angle = .zero; zoom = 1
        }
    }

    // MARK: Aligning

    private var alignGesture: some Gesture {
        DragGesture(minimumDistance: 1)
            .updating($dragging) { v, s, _ in s = v.translation }
            .onEnded { v in shift.width += v.translation.width / (zoom); shift.height += v.translation.height / (zoom) }
            .simultaneously(with: RotationGesture().updating($turning) { v, s, _ in s = v }.onEnded { angle += $0 })
    }

    /// The frozen picture with the predicted rings drawn on top, moved by the alignment.
    private func stage(_ f: (image: UIImage, snapshot: TargetTracker.Snapshot), size: CGSize, focal: Double) -> some View {
        let t = CGSize(width: shift.width + dragging.width / zoom, height: shift.height + dragging.height / zoom)
        let a = (angle + turning).radians
        return ZStack {
            Image(uiImage: f.image).resizable().scaledToFill().frame(width: size.width, height: size.height).clipped()
            Canvas { ctx, sz in
                let c = CGPoint(x: sz.width / 2, y: sz.height / 2)
                for m in f.snapshot.marks {
                    let dx = m.x * focal, dy = -m.y * focal
                    let p = CGPoint(x: c.x + dx * cos(a) - dy * sin(a) + t.width, y: c.y + dx * sin(a) + dy * cos(a) + t.height)
                    guard p.x > -20, p.x < sz.width + 20, p.y > -20, p.y < sz.height + 20 else { continue }
                    let r = m.isBody ? 9.0 : min(max(11 - 1.8 * m.mag, 3), 12)
                    let tint: Color = m.isBody ? (SolarSystem.Body(rawValue: m.name)?.color ?? .yellow) : .cyan
                    ctx.stroke(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)), with: .color(tint), lineWidth: 1.5 / zoom)
                    if m.mag < 2.6 {
                        ctx.draw(Text(m.name).font(.system(size: 11 / zoom)).foregroundColor(tint), at: CGPoint(x: p.x + r + 3, y: p.y), anchor: .leading)
                    }
                }
            }
        }
        .frame(width: size.width, height: size.height)
    }

    /// Where the alignment carried the predicted chart onto the picture's centre, in focal lengths (+x right, +y up).
    private func centerOffset(focal: Double) -> (x: Double, y: Double) {
        let a = -angle.radians, t = shift
        let x = -(t.width * cos(a) - t.height * sin(a)), y = -(t.width * sin(a) + t.height * cos(a))
        return (x / focal, -y / focal)
    }

    private func alignControls(_ f: (image: UIImage, snapshot: TargetTracker.Snapshot), focal: Double) -> some View {
        let e = Calibration.headingError(rotation: f.snapshot.rotation, centerOffset: centerOffset(focal: focal))
        return VStack(spacing: 10) {
            card {
                Text("Line up the rings").font(.headline)
                Text("Lower the phone and take your time. Drag to slide the rings, twist with two fingers, pinch to zoom, until the rings sit on the stars.")
                    .font(.callout)
                Text(String(format: "Compass %.1f° %@ · tilt %.1f° %@", abs(e.compass), e.compass >= 0 ? "east" : "west",
                            abs(e.tilt), e.tilt >= 0 ? "high" : "low"))
                    .font(.callout.monospacedDigit().weight(.semibold))
                    .foregroundStyle(abs(e.tilt) > 2 ? .orange : .green)
            }
            .padding(.top, 60)
            Spacer()
            HStack(spacing: 12) {
                Button("Retake") { frozen = nil }.buttonStyle(.bordered).controlSize(.large)
                Button("Cancel") { dismiss() }.buttonStyle(.bordered).controlSize(.large)
                Button {
                    tracker.calibrate(from: f.snapshot, center: centerOffset(focal: focal))
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    dismiss()
                } label: { Text("Save").frame(maxWidth: .infinity, minHeight: 44) }
                    .buttonStyle(.borderedProminent).controlSize(.large)
            }
            .padding(.horizontal, 20).padding(.bottom, 40)
        }
    }

    private func card<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 6, content: content)
            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 12))
            .padding(.horizontal, 16)
    }
}
