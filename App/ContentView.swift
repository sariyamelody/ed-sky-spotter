import SwiftUI
import SkyCore

struct ContentView: View {
    @EnvironmentObject var tracker: TargetTracker
    @EnvironmentObject var pointer: SkyPointer
    @EnvironmentObject var camera: CameraModel
    @EnvironmentObject var sim: SimulatedSky
    @State private var showDebug = false
    @State private var showStats = false
    @State private var lastDrag: CGSize = .zero

    var body: some View {
        GeometryReader { geo in
            ZStack {
                if sim.isOn {
                    SimBackdrop()
                } else if camera.denied {
                    Color.black.overlay(Text("Camera access is off.\nThe reticle still works against a black sky — enable Camera in Settings to see through it.")
                        .multilineTextAlignment(.center).foregroundStyle(.secondary).padding())
                } else {
                    CameraPreview(session: camera.session)
                }

                if tracker.showSky { SkyOverlay(size: geo.size, fieldOfView: camera.fieldOfView) }

                // The image centre is the camera boresight, so the reticle sits dead centre.
                StarMarkers(size: geo.size, fieldOfView: camera.fieldOfView)

                GuideOverlay(size: geo.size, fieldOfView: camera.fieldOfView)

                Reticle(diameter: reticleDiameter(height: geo.size.height), locked: tracker.isLocked)
                    .position(x: geo.size.width / 2, y: geo.size.height / 2)

                VStack(spacing: 8) {
                    TopBar(showDebug: $showDebug, showStats: $showStats)
                    Spacer()
                    TargetPanel()
                }
                .padding(.horizontal, 12)
            }
            .contentShape(Rectangle())
            .onTapGesture { tracker.toggleLock() }   // tap anywhere on the sky to freeze/unfreeze
            .gesture(DragGesture(minimumDistance: 6).onChanged { g in
                guard sim.isOn else { return }
                sim.drag(dx: g.translation.width - lastDrag.width, dy: g.translation.height - lastDrag.height,
                         degreesPerPoint: camera.fieldOfView / geo.size.height)
                lastDrag = g.translation
            }.onEnded { _ in lastDrag = .zero })
            .background(Color.black)
        }
        .ignoresSafeArea(edges: .top)
        .sheet(isPresented: $showStats) { StatsSheet() }
    }

    /// Reticle ring is the catalog search radius, scaled to the camera's real field of view.
    private func reticleDiameter(height: Double) -> Double {
        let d = 2 * tracker.matchRadius * height / max(camera.fieldOfView, 30)
        return min(max(d, 56), 180)
    }
}

extension View {
    /// A 48-point tap area (Apple's minimum is 44) so the button works with gloves or cold fingers.
    func hitTarget(alignment: Alignment = .center) -> some View {
        imageScale(.large).frame(minWidth: 48, minHeight: 48, alignment: alignment).contentShape(Rectangle())
    }
}

struct Reticle: View {
    let diameter: Double
    let locked: Bool
    var body: some View {
        let tint: Color = locked ? .orange : .cyan
        ZStack {
            Circle().strokeBorder(tint.opacity(0.9), lineWidth: 1.5).frame(width: diameter, height: diameter)
            Group {
                Rectangle().frame(width: 1, height: 14).offset(y: -diameter / 2 - 7)
                Rectangle().frame(width: 1, height: 14).offset(y: diameter / 2 + 7)
                Rectangle().frame(width: 14, height: 1).offset(x: -diameter / 2 - 7)
                Rectangle().frame(width: 14, height: 1).offset(x: diameter / 2 + 7)
            }.foregroundStyle(tint)
            Circle().fill(tint).frame(width: 4, height: 4)
        }
    }
}

/// Rings the stars under the reticle on the live feed; the selected one gets a bold ring and its name.
struct StarMarkers: View {
    @EnvironmentObject var tracker: TargetTracker
    let size: CGSize
    let fieldOfView: Double   // degrees along the sensor's long axis, which is the screen's height in portrait

    var body: some View {
        let focal = (size.height / 2) / tan(fieldOfView * .pi / 360)
        ZStack {
            ForEach(tracker.markers) { m in
                let p = CGPoint(x: size.width / 2 + m.x * focal, y: size.height / 2 - m.y * focal)
                if p.x > -40, p.x < size.width + 40, p.y > -40, p.y < size.height + 40 {
                    MarkerView(marker: m, locked: tracker.isLocked).position(p)
                }
            }
        }
        .allowsHitTesting(false)
    }
}

struct MarkerView: View {
    let marker: TargetTracker.Marker
    let locked: Bool
    var body: some View {
        let tint: Color = marker.isSelected ? (locked ? .orange : .cyan) : .white
        ZStack {
            Circle().strokeBorder(tint.opacity(marker.isSelected ? 1 : 0.55), lineWidth: marker.isSelected ? 2.5 : 1)
                .frame(width: marker.isSelected ? 38 : 18, height: marker.isSelected ? 38 : 18)
            Text(marker.star.displayName)
                .font(marker.isSelected ? .footnote.weight(.bold) : .caption2)
                .foregroundStyle(tint).shadow(color: .black, radius: 2)
                .fixedSize()
                .offset(y: marker.isSelected ? 32 : 18)
        }
    }
}

struct TopBar: View {
    @EnvironmentObject var tracker: TargetTracker
    @EnvironmentObject var pointer: SkyPointer
    @EnvironmentObject var sim: SimulatedSky
    @EnvironmentObject var camera: CameraModel
    @Binding var showDebug: Bool
    @Binding var showStats: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("ED Sky Spotter").font(.headline)
                Spacer()
                if !sim.isOn {
                    Button { camera.nightMode.toggle() } label: { Image(systemName: camera.nightMode ? "moon.stars.fill" : "moon").hitTarget() }
                }
                Button { sim.isOn.toggle() } label: { Image(systemName: sim.isOn ? "iphone.gen3.radiowaves.left.and.right" : "iphone.gen3").hitTarget() }
                Menu {
                    Toggle("Star overlay", isOn: $tracker.showSky)
                    Picker("Faintest star drawn", selection: $tracker.skyMagnitudeLimit) {
                        Text("Mag 3 · city sky").tag(3.0)
                        Text("Mag 4 · suburbs").tag(4.0)
                        Text("Mag 5 · dark rural sky").tag(5.0)
                        Text("Mag 6.5 · whole catalog").tag(6.5)
                    }
                } label: { Image(systemName: tracker.showSky ? "sparkles" : "sparkle").hitTarget() }
                Button { showDebug.toggle() } label: { Image(systemName: "scope").hitTarget() }
            }
            if sim.isOn { SimBar() }
            GuideBar()
            if let p = (sim.isOn ? nil : pointer.problem) ?? tracker.catalogError {
                Text(p).font(.caption).padding(8).frame(maxWidth: .infinity, alignment: .leading)
                    .background(.red.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
            }
            if showDebug {
                Button { showStats = true } label: { Label("Debug stats", systemImage: "chart.bar.doc.horizontal") }.font(.caption)
            }
            if showDebug, let a = tracker.aim {
                // Sanity check on a real sky: Polaris should read alt ≈ your latitude, az ≈ 0°.
                Text(String(format: "alt %.1f°  az %.1f°   RA %.2fh  Dec %.1f°   %@",
                            a.alt, a.az, a.ra / 15, a.dec,
                            sim.isOn ? sim.place.name : (pointer.location.map { String(format: "%.2f, %.2f", $0.coordinate.latitude, $0.coordinate.longitude) } ?? "no fix")))
                    .font(.caption.monospaced())
            }
            if showDebug, !sim.isOn {
                Text("camera: \(camera.exposureNote)").font(.caption.monospaced())
            }
        }
        .padding(.top, 50).padding(.horizontal, 4)
        .shadow(radius: 4)
    }
}

/// Key in an Elite system name; the arrows then point you at it.
struct GuideBar: View {
    @EnvironmentObject var tracker: TargetTracker
    @State private var entering = false
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if entering {
                HStack {
                    TextField("System name, e.g. Colonia", text: $text)
                        .textInputAutocapitalization(.words).autocorrectionDisabled()
                        .submitLabel(.go).focused($focused).onSubmit(go)
                        .padding(8).background(.black.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
                    Button("Go", action: go).disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
                    Button { entering = false; focused = false } label: { Image(systemName: "xmark.circle.fill") }
                }
            }
            switch tracker.guideStatus {
            case .searching: Text("Looking up “\(text)”…").font(.caption)
            case .failed(let m): Text(m).font(.caption).foregroundStyle(.red)
            case .active:
                if let t = tracker.guideTarget {
                    HStack {
                        Text("Guiding to \(t.name) · \(Int(t.distanceLy.rounded())) ly").font(.caption.weight(.semibold)).foregroundStyle(.green)
                        Spacer()
                        Button("Stop") { tracker.stopGuiding() }.font(.caption)
                    }
                }
            case .idle: EmptyView()
            }
            if !entering {
                Button { entering = true; focused = true } label: { Label("Find a system", systemImage: "location.north.line").hitTarget(alignment: .leading) }
                    .font(.subheadline)
            }
        }
    }

    private func go() {
        let name = text
        focused = false; entering = false
        Task { await tracker.startGuiding(toSystem: name) }
    }
}

/// FSS-style guidance: stacked ^ carets pointing the way to turn, or a bracket on the target once it's on screen.
struct GuideOverlay: View {
    @EnvironmentObject var tracker: TargetTracker
    let size: CGSize
    let fieldOfView: Double
    private let green = Color(red: 0.35, green: 1, blue: 0.5)

    var body: some View {
        ZStack {
            if let g = tracker.guide {
                let focal = (size.height / 2) / tan(fieldOfView * .pi / 360)
                let p = g.offset.map { CGPoint(x: size.width / 2 + $0.x * focal, y: size.height / 2 - $0.y * focal) }
                let onScreen = p.map { $0.x > 30 && $0.x < size.width - 30 && $0.y > 30 && $0.y < size.height - 30 } ?? false
                if g.isOnTarget(within: tracker.matchRadius) {
                    label("ON TARGET · \(g.target.name)").position(x: size.width / 2, y: size.height / 2 - 70)
                } else if onScreen, let p {
                    brackets(g.target.name).position(p)
                } else {
                    arrow(g)
                }
            }
        }
        .allowsHitTesting(false)
        .font(.system(.title, design: .monospaced).weight(.bold))
        .foregroundStyle(green).shadow(color: .black, radius: 2)
    }

    /// Carets on a ring around the reticle, rotated toward the target. More carets = farther to turn.
    private func arrow(_ g: GuideState) -> some View {
        let r = min(size.width * 0.36, 150.0)
        let a = g.bearing * .pi / 180
        let n = g.separation > 60 ? 3 : g.separation > 20 ? 2 : 1
        return ZStack {
            VStack(spacing: -14) {
                ForEach(0..<n, id: \.self) { i in Text("^").opacity(1 - 0.28 * Double(i)) }
            }
            .rotationEffect(.degrees(g.bearing))
            .position(x: size.width / 2 + r * sin(a), y: size.height / 2 - r * cos(a))
            label(String(format: "%.0f°  %@", g.separation, g.target.name))
                .position(x: size.width / 2, y: size.height / 2 + r + 40)
        }
    }

    private func brackets(_ name: String) -> some View {
        VStack(spacing: 2) {
            Text("[ ^ ]")
            Text(name).font(.system(.caption, design: .monospaced).weight(.bold))
        }
    }

    private func label(_ t: String) -> some View { Text(t).font(.system(.caption, design: .monospaced).weight(.bold)) }
}

/// AR star map of naked-eye stars, cyan if it exists in Elite (so you know it's a valid pick), grey if not.
/// Open rings, bigger for brighter stars, so the real star stays visible inside its ring: a star sitting off-centre
/// in its ring shows how far the phone's compass and tilt are off.
struct SkyOverlay: View {
    @EnvironmentObject var tracker: TargetTracker
    let size: CGSize
    let fieldOfView: Double

    var body: some View {
        let focal = (size.height / 2) / tan(fieldOfView * .pi / 360)
        Canvas { ctx, sz in
            for d in tracker.sky {
                let p = CGPoint(x: sz.width / 2 + d.x * focal, y: sz.height / 2 - d.y * focal)
                guard p.x > -20, p.x < sz.width + 20, p.y > -20, p.y < sz.height + 20 else { continue }
                let r = min(max(10 - 1.6 * d.star.mag, 2.5), 11)
                let tint: Color = d.hasSystem ? .cyan : .white.opacity(0.6)
                ctx.stroke(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)), with: .color(tint), lineWidth: 1.5)
                if d.star.mag < 3 {
                    ctx.draw(Text(d.star.displayName).font(.caption2).foregroundColor(tint), at: CGPoint(x: p.x + r + 4, y: p.y), anchor: .leading)
                }
            }
        }
        .allowsHitTesting(false)
    }
}

/// Match-rate and state dump with one-tap copy, for pasting into a bug report or chat.
struct StatsSheet: View {
    @EnvironmentObject var tracker: TargetTracker
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var copied = false

    var body: some View {
        NavigationStack {
            ScrollView { Text(text).font(.caption.monospaced()).frame(maxWidth: .infinity, alignment: .leading).padding() .textSelection(.enabled) }
                .navigationTitle("Debug stats").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) { Button("Done") { dismiss() } }
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        Button("Refresh") { text = tracker.debugReport() }
                        Button(copied ? "Copied ✓" : "Copy") { UIPasteboard.general.string = text; copied = true }
                    }
                }
        }
        .onAppear { text = tracker.debugReport() }
    }
}
