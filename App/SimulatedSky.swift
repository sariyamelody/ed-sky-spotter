import Foundation
import SwiftUI
import SkyCore

/// Drives the tracker from a made-up phone instead of the sensors, so everything can be tried indoors:
/// drag to aim, pick a place and time. Real motion samples are ignored while it's on.
@MainActor
final class SimulatedSky: ObservableObject {
    struct Place: Hashable { let name: String; let lat: Double; let lon: Double; let zone: String }
    static let places = [
        Place(name: "Los Angeles", lat: 34.05, lon: -118.25, zone: "America/Los_Angeles"),
        Place(name: "New York", lat: 40.71, lon: -74.0, zone: "America/New_York"),
        Place(name: "London", lat: 51.5, lon: -0.12, zone: "Europe/London"),
        Place(name: "Sydney", lat: -33.87, lon: 151.21, zone: "Australia/Sydney"),
    ]

    @Published var isOn = false { didSet { pointer?.simulating = isOn; if isOn { push() } } }
    @Published var alt = 45.0 { didSet { push() } }
    @Published var az = 180.0 { didSet { push() } }
    @Published var place = SimulatedSky.places[0] { didSet { push() } }
    @Published var date = Date() { didSet { push() } }

    let stars: [Star] = (try? StarCatalog.loadBundled().stars) ?? []
    private weak var tracker: TargetTracker?
    private weak var pointer: SkyPointer?

    func attach(tracker: TargetTracker, pointer: SkyPointer) { self.tracker = tracker; self.pointer = pointer }

    private func push() {
        guard isOn else { return }
        tracker?.update(rotation: Pointing.rotation(alt: alt, az: az), latitude: place.lat, longitude: place.lon, date: date)
    }

    /// Dragging moves the sky with your finger: drag right to look further left, drag down to look higher.
    func drag(dx: Double, dy: Double, degreesPerPoint: Double) {
        az = (az - dx * degreesPerPoint).truncatingRemainder(dividingBy: 360)
        if az < 0 { az += 360 }
        alt = min(max(alt + dy * degreesPerPoint, -10), 88)
    }

    /// Tonight at 22:00 local time at the chosen place.
    func tonight() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: place.zone) ?? .current
        date = cal.date(bySettingHour: 22, minute: 0, second: 0, of: Date()) ?? Date()
    }

    func shift(hours: Double) { date = date.addingTimeInterval(hours * 3600) }

    /// Point at a catalog star (if it is above the horizon at the chosen place and time).
    func aim(at star: Star) {
        let jd = Astro.julianDate(date)
        let eq = Astro.raDec(of: Astro.precessFromJ2000(star.direction, jd: jd))
        let h = Astro.equatorialToHorizontal(ra: eq.ra, dec: eq.dec, lat: place.lat, lst: Astro.lst(date: date, longitude: place.lon))
        alt = min(max(h.alt, -10), 88); az = h.az
    }

    var timeText: String {
        let f = DateFormatter(); f.timeZone = TimeZone(identifier: place.zone); f.dateFormat = "d MMM HH:mm"
        return f.string(from: date)
    }
}

/// Controls shown under the top bar while the simulator is on.
struct SimBar: View {
    @EnvironmentObject var sim: SimulatedSky
    private let quick = ["Polaris", "Sirius", "Vega", "Betelgeuse", "Arcturus", "Rigel"]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Menu(sim.place.name) {
                    ForEach(SimulatedSky.places, id: \.self) { p in Button(p.name) { sim.place = p; sim.tonight() } }
                }
                Menu("Aim at") {
                    ForEach(quick, id: \.self) { n in
                        if let s = sim.stars.first(where: { $0.proper == n }) { Button(n) { sim.aim(at: s) } }
                    }
                }
                Spacer()
                Button { sim.shift(hours: -1) } label: { Image(systemName: "minus") }
                Text(sim.timeText).font(.caption.monospaced())
                Button { sim.shift(hours: 1) } label: { Image(systemName: "plus") }
                Button("22:00") { sim.tonight() }
            }
            .font(.caption)
            Text("SIMULATOR · drag to aim").font(.caption2.weight(.bold)).foregroundStyle(.yellow)
        }
        .padding(8).background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
    }
}

/// Stand-in for the camera feed.
struct SimBackdrop: View {
    var body: some View {
        LinearGradient(colors: [Color(red: 0.01, green: 0.02, blue: 0.08), Color(red: 0.05, green: 0.08, blue: 0.2)], startPoint: .top, endPoint: .bottom)
    }
}
