import SwiftUI
import SkyCore

struct TargetPanel: View {
    @EnvironmentObject var tracker: TargetTracker
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let star = tracker.selected {
                StarHeader(star: star, expanded: $expanded)
                if let sys = tracker.system {
                    CompactSystem(system: sys, expanded: $expanded)
                } else {
                    NotInGame(star: star, live: tracker.details)
                }
                if tracker.candidates.count > 1 { Candidates() }
                if expanded {
                    // Everything else lives behind the chevron, in a capped scroll area, so the reticle stays visible.
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            RealStarFacts(star: star)
                            DetailsSection()
                            Attribution()
                        }
                    }.frame(maxHeight: 260)
                }
            } else {
                Text("Point the reticle at a star").font(.headline)
                Text("Tap anywhere to freeze a target, then read it or open Inara.").font(.footnote).foregroundStyle(.secondary)
                Attribution()
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18))
        .padding(.bottom, 8)
    }

    private struct Attribution: View {
        @EnvironmentObject var tracker: TargetTracker
        var body: some View {
            Text("Stars: HYG database (CC BY-SA 4.0) · Systems: EDSM snapshot · Powerplay: Spansh\(tracker.mapGenerated.isEmpty ? "" : " \(tracker.mapGenerated)") · Not affiliated with Frontier or Inara")
                .font(.system(size: 9)).foregroundStyle(.tertiary)
        }
    }
}

/// One-glance version of the Elite system: name, distance, Inara and live-details buttons on a single row.
struct CompactSystem: View {
    @EnvironmentObject var tracker: TargetTracker
    let system: EDSystemRef
    @Binding var expanded: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                if system.name.caseInsensitiveCompare(tracker.selected?.displayName ?? "") != .orderedSame {
                    Text("ED: \(system.name)").font(.headline)
                }
                Text(String(format: "Elite system · %.0f ly from Sol", system.position.distanceFromSol)).font(.caption).foregroundStyle(.secondary)
                Spacer()
            }
            if system.via == "direction" {
                Text("Paired by sky direction only; ED's distance differs by \(String(format: "%.0f", system.offsetLy ?? 0)) ly. Double-check.")
                    .font(.caption2).foregroundStyle(.orange)
            } else if system.via == "position" {
                Text("Matched by sky position").font(.caption2).foregroundStyle(.secondary)
            }
            HStack {
                Link(destination: system.inaraURL) { Label("Inara", systemImage: "arrow.up.right.square").frame(maxWidth: .infinity) }
                    .buttonStyle(.borderedProminent)
                switch tracker.details {
                case .loading: ProgressView().frame(maxWidth: .infinity)
                case .loaded: Button { expanded = true } label: { Label("Details", systemImage: "checkmark.circle").frame(maxWidth: .infinity) }.buttonStyle(.bordered)
                default: Button { tracker.requestDetails(); expanded = true } label: { Label("Live details", systemImage: "arrow.down.circle").frame(maxWidth: .infinity) }.buttonStyle(.bordered)
                }
            }
        }
    }
}

/// What we know about the real star, all from the bundled catalog.
struct RealStarFacts: View {
    let star: Star
    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 2) {
            if let c = star.spectralClassName { row("Class", c + (star.spectral.map { " (\($0))" } ?? "")) }
            if let t = star.temperatureK { row("Temperature", "≈ \(Int((t / 100).rounded()) * 100) K") }
            if let l = star.luminosity { row("Luminosity", l >= 10 ? String(format: "%.0f× Sol", l) : String(format: "%.2f× Sol", l)) }
            if let m = star.absMag { row("Absolute mag", String(format: "%.1f", m)) }
            if let v = star.variability, !v.isEmpty { row("Variable", v) }
            if !designations.isEmpty { row("Also known as", designations) }
        }.font(.footnote)
    }
    private var designations: String {
        var d: [String] = []
        if star.displayName != star.proper, star.proper != nil { d.append(star.displayName) }
        if let h = star.hip { d.append("HIP \(h)") }
        if let h = star.hd { d.append("HD \(h)") }
        if let h = star.hr { d.append("HR \(h)") }
        if let g = star.gliese { d.append(g.replacingOccurrences(of: "Gl ", with: "Gliese ")) }
        return d.joined(separator: " · ")
    }
    @ViewBuilder private func row(_ k: String, _ v: String) -> some View {
        GridRow(alignment: .firstTextBaseline) { Text(k).foregroundStyle(.secondary); Text(v).fixedSize(horizontal: false, vertical: true) }
    }
}

/// Known offline: no network needed to show this.
struct InGameSystem: View {
    let system: EDSystemRef
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Elite: Dangerous").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                Text(String(format: "%.1f ly from Sol", system.position.distanceFromSol)).font(.caption).foregroundStyle(.secondary)
            }
            if system.via == "direction" {
                Text("ED calls this system “\(system.name)”. Paired by sky direction only: ED puts it \(String(format: "%.1f", system.offsetLy ?? 0)) ly from where the catalogue does. Double-check before flying.")
                    .font(.caption).foregroundStyle(.orange)
            } else if system.via == "position" {
                Text("ED calls this system “\(system.name)” (matched by sky position).").font(.caption2).foregroundStyle(.secondary)
            }
            Link(destination: system.inaraURL) {
                Label("Inara: \(system.name)", systemImage: "arrow.up.right.square").frame(maxWidth: .infinity)
            }.buttonStyle(.borderedProminent)
        }
    }
}

/// Live EDSM details: only fetched when you tap the button (and cached for a day).
struct DetailsSection: View {
    @EnvironmentObject var tracker: TargetTracker
    var body: some View {
        switch tracker.details {
        case .notRequested:
            if tracker.system != nil {
                Button { tracker.requestDetails() } label: { Label("Get live details (permit, Powerplay, economy…)", systemImage: "arrow.down.circle").frame(maxWidth: .infinity) }
                    .buttonStyle(.bordered)
            }
        case .loading: HStack { ProgressView(); Text("Asking EDSM…").font(.subheadline) }
        case .loaded(let info, let cached): SystemDetails(info: info, cached: cached)
        case .failed(let msg):
            Text(msg).font(.subheadline).foregroundStyle(.red)
            Button("Try again") { tracker.requestDetails() }.buttonStyle(.bordered)
        case .notFound: EmptyView()
        }
    }
}

struct StarHeader: View {
    @EnvironmentObject var tracker: TargetTracker
    let star: Star
    @Binding var expanded: Bool
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(star.displayName).font(.title3.weight(.bold))
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button { tracker.toggleLock() } label: {
                Label(tracker.isLocked ? "Locked" : "Live", systemImage: tracker.isLocked ? "lock.fill" : "dot.radiowaves.left.and.right")
                    .font(.subheadline.weight(.semibold))
            }.buttonStyle(.bordered).controlSize(.large).tint(tracker.isLocked ? .orange : .cyan)
            Button { withAnimation { expanded.toggle() } } label: { Image(systemName: expanded ? "chevron.down" : "chevron.up").hitTarget() }
        }
    }
    private var subtitle: String {
        var p = [String(format: "mag %.1f", star.mag)]
        if let s = star.spectral, !s.isEmpty { p.append(s) }
        if let d = star.distanceLy { p.append(d < 100 ? String(format: "%.1f ly", d) : String(format: "%.0f ly", d)) }
        return p.joined(separator: " · ")
    }
}

struct SystemDetails: View {
    let info: SystemInfo
    var cached = false
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Live from EDSM" + (cached ? " (saved)" : "")).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Link(destination: info.edsmURL) { Text("Open in EDSM").font(.caption) }
            }
            if info.requiresPermit {
                Label("Permit required" + (info.permitName.map { ": \($0)" } ?? ""), systemImage: "exclamationmark.lock.fill")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(.red)
            }
            if let pp = info.powerplay { PowerplayRow(pp: pp) }
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 3) {
                if let p = info.position { row("From Sol", String(format: "%.1f ly", p.distanceFromSol)) }
                if let t = info.primaryStarType { row("Primary star", t + (info.primaryStarScoopable == true ? " · scoopable" : info.primaryStarScoopable == false ? " · not scoopable" : "")) }
                if let i = info.info, let pop = i.population, pop > 0 {
                    row("Population", pop.formatted())
                    if let a = i.allegiance { row("Allegiance", [a, i.government].compactMap { $0 }.joined(separator: " · ")) }
                    if let e = i.economy { row("Economy", [e, i.secondEconomy].compactMap { $0 }.joined(separator: " / ")) }
                    if let s = i.security { row("Security", s) }
                    if let f = i.faction { row("Controlling", f + (i.factionState.map { " (\($0))" } ?? "")) }
                } else {
                    row("Population", "Uninhabited")
                }
                if let st = info.stations {
                    row("Stations", st.isEmpty ? "None" : "\(st.count) — " + st.prefix(3).map { "\($0.name) (\($0.type))" }.joined(separator: ", "))
                }
                if let b = info.bodyCount { row("Bodies", "\(b) known") }
            }.font(.footnote)
        }
    }
    @ViewBuilder private func row(_ k: String, _ v: String) -> some View {
        GridRow(alignment: .firstTextBaseline) {
            Text(k).foregroundStyle(.secondary)
            Text(v).fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct PowerplayRow: View {
    let pp: SystemInfo.Powerplay
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if pp.isInPowerplay {
                Label([pp.controllingPower, pp.state].compactMap { $0 }.joined(separator: " · "), systemImage: "flag.fill")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(.purple)
                if let c = pp.controlProgress { ProgressView(value: min(max(c, 0), 1)).tint(.purple) }
                HStack(spacing: 10) {
                    if let r = pp.reinforcement { Text("Reinforcement \(r.formatted())") }
                    if let u = pp.undermining { Text("Undermining \(u.formatted())") }
                }.font(.caption).foregroundStyle(.secondary)
                let others = pp.powers.filter { $0 != pp.controllingPower }
                if !others.isEmpty { Text("Also present: " + others.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary) }
            } else {
                Label("Not in Powerplay", systemImage: "flag").font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
}

struct NotInGame: View {
    @EnvironmentObject var tracker: TargetTracker
    let star: Star
    let live: TargetTracker.Details
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("No Elite system known for this star", systemImage: "questionmark.circle").font(.subheadline.weight(.semibold))
            Text("Names checked: " + SystemNames.candidates(for: star).prefix(6).joined(separator: ", "))
                .font(.caption).foregroundStyle(.secondary)
            switch live {
            case .loading: HStack { ProgressView(); Text("Checking EDSM…").font(.footnote) }
            case .notFound: Text("EDSM has nothing for it either.").font(.caption).foregroundStyle(.secondary)
            case .failed(let m): Text(m).font(.caption).foregroundStyle(.red)
            default: Button("Check EDSM live") { tracker.requestDetails() }.buttonStyle(.bordered).font(.footnote)
            }
            Link("Search Inara for “\(star.displayName)”", destination: Inara.systemURL(name: star.displayName)).font(.footnote)
        }
    }
}

struct Candidates: View {
    @EnvironmentObject var tracker: TargetTracker
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack {
                ForEach(tracker.candidates) { m in
                    Button { tracker.select(m.star) } label: {
                        Text(m.star.displayName).font(.subheadline)
                    }
                    .buttonStyle(.bordered).controlSize(.large).tint(m.star.id == tracker.selected?.id ? .cyan : .gray)
                }
            }
        }
    }
}
