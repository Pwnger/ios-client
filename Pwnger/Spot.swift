import CoreLocation
import SwiftUI

/// For how long an answer tells where we are now, in seconds.
private let fresh = 20.0

/// A place, as it stands in a letter.
struct Point: Equatable {
    let lat: Double
    let lon: Double
    let accuracy: Int32

    init?(_ content: Content?) {
        guard case .spot(let lat, let lon, let accuracy) = content else { return nil }
        (self.lat, self.lon, self.accuracy) = (lat, lon, accuracy)
    }

    private func part(_ x: Double) -> String { String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), x) }
    var text: String { "\(part(lat)), \(part(lon))" }
    var spoken: String { "\(said("spot")), \(text), \(said("accuracy", Int(accuracy)))" }

    /// Where it can be opened. The system gives these addresses to the program of the same name, and without it to the browser.
    var maps: [(name: String, address: String)] {
        let (lat, lon) = (part(lat), part(lon))
        return [
            ("Apple Maps", "https://maps.apple.com/place?coordinate=\(lat),\(lon)"),
            ("Google Maps", "https://www.google.com/maps/search/?api=1&query=\(lat)%2C\(lon)"),
            ("HERE WeGo", "https://share.here.com/l/\(lat),\(lon)?z=17"),
            ("OpenStreetMap", "https://www.openstreetmap.org/?mlat=\(lat)&mlon=\(lon)#map=17/\(lat)/\(lon)"),
            ("Yandex Maps", "https://yandex.com/maps/?pt=\(lon),\(lat)&z=17&l=map"),
        ]
    }

    /// This one has no site: it is offered only where it is.
    var organic: String { "om://map?v=1&ll=\(part(lat)),\(part(lon))" }
}

/// A place in a chat: where it is and how exactly, and no map. Any map would have to ask somebody for it.
struct Pinned: View {
    let at: Point

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "mappin").font(.title3).foregroundStyle(Ink.onPrimary).frame(width: 42, height: 42).background(Ink.primary, in: .circle)
            VStack(alignment: .leading, spacing: 1) {
                Text(at.text).font(.subheadline.weight(.semibold).monospacedDigit())
                Text(said("accuracy", Int(at.accuracy))).font(.caption).opacity(0.75)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(at.spoken)
        .accessibilityHint(said("open_map"))
        .accessibilityAddTraits(.isButton)
    }
}

/// Asks which map is to show a place: that one learns of it. Not by `openURL`: in a chat that one asks about every link.
struct Mapping: ViewModifier {
    @Binding var at: Point?

    func body(content: Self.Content) -> some View {
        content.confirmationDialog(said("open_map"), isPresented: Binding { at != nil } set: { if !$0 { at = nil } }, titleVisibility: .visible, presenting: at) { at in
            if let organic = URL(string: at.organic), UIApplication.shared.canOpenURL(organic) { Button("Organic Maps") { UIApplication.shared.open(organic) } }
            ForEach(at.maps, id: \.name) { map in Button(map.name) { if let address = URL(string: map.address) { UIApplication.shared.open(address) } } }
            Button(said("cancel"), role: .cancel) {}
        } message: { _ in
            Text(said("maps_about"))
        }
    }
}

/// A place for one viewing.
struct Spotted: View {
    let page: Page
    @Environment(Core.self) private var core
    @State private var at: Point?
    @State private var opening: Point?

    var body: some View {
        ZStack {
            if let at {
                VStack(spacing: 24) {
                    Pinned(at: at).padding(20).glassEffect(.regular.interactive(), in: .rect(cornerRadius: 28, style: .continuous)).onTapGesture { opening = at }
                    Button(said("open_map"), systemImage: "map") { opening = at }.buttonStyle(.glass).controlSize(.large)
                }
                .transition(.scale(scale: 0.8).combined(with: .opacity))
            } else {
                ProgressView()
            }
        }
        .animation(.leap, value: at)
        .modifier(Mapping(at: $opening))
        .task {
            guard at == nil else { return }
            if let blob = await core.view(page) { at = Point(await core.ask { try $0.place(blob: blob) }) }
            if at == nil { core.leave(page) }
        }
    }
}

private extension CLLocation {
    /// What is known is replaced by something more exact or much newer.
    func beats(_ old: CLLocation?) -> Bool {
        // One from the future is of the time before the clock was put back.
        guard horizontalAccuracy >= 0, abs(timestamp.timeIntervalSinceNow) < fresh else { return false }
        return old.map { horizontalAccuracy <= $0.horizontalAccuracy || abs(timestamp.timeIntervalSince($0.timestamp)) > fresh / 2 } ?? true
    }
}

/// Where we are. Only the accuracy is shown, and it goes only by the button.
struct Locating: View {
    let mayVanish: Bool
    /// Takes the latitude, the longitude, the accuracy in metres and whether it is for one viewing.
    let send: (Double, Double, Int32, Bool) -> Void
    @Environment(Core.self) private var core
    @Environment(\.dismiss) private var dismiss
    @State private var best: CLLocation?
    /// The phone stands still, and no news are to be expected.
    @State private var still = false
    /// Why it cannot be known.
    @State private var trouble: String?
    @State private var once = false
    @State private var sent = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 24) {
                Rings(on: trouble == nil && best == nil)
                Text(trouble.map { said($0) } ?? best.map { said("accuracy", Int($0.horizontalAccuracy.rounded(.up))) } ?? said("locating"))
                    .font(.headline).multilineTextAlignment(.center).contentTransition(.numericText()).accessibilityIdentifier("accuracy")
                if mayVanish { Toggle(said("once"), systemImage: "1.circle", isOn: $once).padding(.horizontal, 16).padding(.vertical, 12).background(Ink.card, in: .capsule) }
                if trouble == nil {
                    Main(said("send"), enabled: best != nil) {
                        guard let best, !sent else { return }
                        sent = true
                        send(best.coordinate.latitude, best.coordinate.longitude, Int32(min(best.horizontalAccuracy.rounded(.up), 1_000_000)), once)
                        dismiss()
                    }
                    .accessibilityIdentifier("send-spot")
                } else {
                    Main(said("turn_on")) { if let own = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(own) } }
                }
            }
            .padding(24)
            .frame(maxHeight: .infinity)
            .background(Ink.ground)
            .navigationTitle(said("spot"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(said("close"), systemImage: "xmark") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
        .animation(.glide, value: best)
        .animation(.glide, value: trouble)
        // Behind the lock nobody looks.
        .task(id: core.away) { if !core.away { await look() } }
        // No news for a while: we may be somewhere else already.
        .task(id: Known(best: best, still: still)) {
            guard let now = best, !still, (try? await Task.sleep(for: .seconds(min(max(fresh + now.timestamp.timeIntervalSinceNow, 0), fresh)))) != nil else { return }
            best = nil
        }
    }

    private struct Known: Equatable {
        let best: CLLocation?
        let still: Bool
    }

    private func look() async {
        // The system asks the person by itself as long as this is here.
        let asking = CLServiceSession(authorization: .whenInUse)
        defer { asking.invalidate() }
        // Whoever comes back may have gone far.
        (best, still, trouble) = (nil, false, nil)
        do {
            for try await news in CLLocationUpdate.liveUpdates() {
                trouble = news.authorizationDeniedGlobally ? "spot_off" : news.authorizationDenied || news.authorizationRestricted ? "no_spot" : nil
                still = news.stationary
                if trouble != nil { best = nil } else if let now = news.location, now.beats(best) { best = now }
            }
        } catch {
            if !Task.isCancelled { trouble = "no_spot" }
        }
    }
}

/// The pin with rings running from it while the phone is listening.
private struct Rings: View {
    let on: Bool

    var body: some View {
        TimelineView(.animation(paused: !on)) { now in
            ZStack {
                if on {
                    ForEach(0..<3) { i in
                        let part = (now.date.timeIntervalSinceReferenceDate / 2.4 + Double(i) / 3).truncatingRemainder(dividingBy: 1)
                        Circle().stroke(Ink.primary, lineWidth: 2).scaleEffect(0.45 + part * 0.55).opacity(1 - part)
                    }
                    .transition(.opacity)
                }
                Image(systemName: "mappin").font(.largeTitle).foregroundStyle(Ink.onPrimary).frame(width: 64, height: 64).background(Ink.primary, in: .circle).symbolEffect(.bounce, value: on)
            }
        }
        .frame(width: 140, height: 140)
        .accessibilityHidden(true)
    }
}
