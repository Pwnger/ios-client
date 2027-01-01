import SwiftUI

struct Line: Identifiable, Equatable { let id: Int64; let tall: Double }

/// now: as in the app. follow: every change of the room below sends the list to its end again. glide: the same with an animation.
/// once: a new position instead of a way to the end. frame: the bar stands below the list and not over it. pad: the bar is an overlay and the
/// contents leave room for it. plain: follow, with the anchor only for the beginning and for short chats.
enum Way: String, CaseIterable { case now, follow, glide, once, frame, pad, plain }

struct Case: Hashable { let way: Way; let rows: Int }

struct Room: Equatable { let below: Double; let box: Double }

@main struct Lab: App {
    var body: some Scene { WindowGroup { Root() } }
}

struct Root: View {
    @State private var path: [Case] = []
    var body: some View {
        NavigationStack(path: $path) {
            List { Text("Chats") }.navigationTitle("Chats").navigationDestination(for: Case.self) { Page(how: $0) }
        }
        .task {
            try? await Task.sleep(for: .seconds(2))
            for way in Way.allCases {
                for rows in [4, 20] {
                    path = [Case(way: way, rows: rows)]
                    try? await Task.sleep(for: .seconds(rows == 4 ? 9.5 : 12.5))
                    path = []
                    try? await Task.sleep(for: .seconds(0.8))
                }
            }
            print("LAB end")
        }
    }
}

struct Page: View {
    let how: Case
    @State private var rows: [Line]?
    @State private var place = ScrollPosition(idType: Int64.self, edge: .bottom)
    @State private var seen: ScrollGeometry?
    @State private var tray = false
    @State private var text = ""
    @State private var tall = 90.0
    /// How far from the end the list has been since the last word about it.
    @State private var worst = 0.0
    @FocusState private var here: Bool

    var body: some View {
        whole
            .navigationTitle("Alice").toolbarTitleDisplayMode(.inline)
            .task {
                try? await Task.sleep(for: .milliseconds(60))
                rows = (0..<how.rows).map { Line(id: Int64($0), tall: [36, 90, 282, 61][$0 % 4]) }
                try? await Task.sleep(for: .seconds(1))
                say("open")
                tray = true
                try? await Task.sleep(for: .seconds(1.2))
                say("tray")
                tray = false
                try? await Task.sleep(for: .seconds(1.2))
                say("shut")
                here = true
                try? await Task.sleep(for: .seconds(1.2))
                say("keys")
                (here, tray) = (false, true)
                try? await Task.sleep(for: .seconds(1.2))
                say("keys to tray")
                withAnimation(.spring) { rows?.append(Line(id: 99, tall: 61)) }
                withAnimation(.smooth) { place.scrollTo(edge: .bottom) }
                try? await Task.sleep(for: .seconds(1))
                say("letter")
                (here, tray) = (true, false)
                try? await Task.sleep(for: .seconds(1.2))
                say("tray to keys")
                guard how.rows > 4 else { return }
                here = false
                try? await Task.sleep(for: .seconds(1))
                place.scrollTo(id: Int64(8), anchor: .center)
                try? await Task.sleep(for: .seconds(0.6))
                say("above")
                tray = true
                try? await Task.sleep(for: .seconds(1.2))
                say("above with tray")
            }
    }

    @ViewBuilder private var whole: some View {
        let list = ZStack { if let rows { self.list(rows) } else { Color.clear } }
            .background(Color.gray.opacity(0.1))
            .safeAreaBar(edge: .top) { Color.clear.frame(height: 0) }
        switch how.way {
        case .frame: VStack(spacing: 0) { list; bar }
        case .pad: list.overlay(alignment: .bottom) { bar.onGeometryChange(for: Double.self) { $0.size.height } action: { tall = $0 } }
        default: list.safeAreaBar(edge: .bottom) { bar }
        }
    }

    private var bar: some View {
        VStack(spacing: 8) {
            TextField("Message", text: $text).focused($here).frame(maxWidth: .infinity).frame(height: 48).padding(.horizontal, 12).glassEffect()
            if tray { Color.blue.frame(height: 300).clipShape(.rect(cornerRadius: 30)).transition(.move(edge: .bottom).combined(with: .opacity)) }
        }
        .padding(.horizontal, 12).padding(.bottom, 8)
        .animation(.smooth, value: tray)
    }

    private func list(_ rows: [Line]) -> some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(rows) { row in
                    RoundedRectangle(cornerRadius: 12).fill(row.id % 2 == 0 ? Color.mint : .orange).frame(height: row.tall - 3).padding(.bottom, 3)
                        .padding(.horizontal, 12)
                        .transition(.scale(scale: 0.4, anchor: .bottomTrailing).combined(with: .opacity))
                }
            }
            .scrollTargetLayout()
            .padding(.vertical, 8)
            .padding(.bottom, how.way == .pad ? tall : 0)
        }
        .modifier(Placed(place: $place, way: how.way))
        .onScrollTargetVisibilityChange(idType: Int64.self, threshold: 0.05) { _ in }
        .onScrollGeometryChange(for: ScrollGeometry.self) { $0 } action: { _, now in
            seen = now
            if abs(off(now)) > abs(worst) { worst = off(now) }
        }
        .onScrollGeometryChange(for: Room.self) { Room(below: $0.contentInsets.bottom, box: $0.containerSize.height) } action: { _, _ in
            guard place.edge == .bottom else { return }
            switch how.way {
            case .follow, .plain: place.scrollTo(edge: .bottom)
            case .glide: withAnimation(.smooth) { place.scrollTo(edge: .bottom) }
            case .once: place = ScrollPosition(idType: Int64.self, edge: .bottom)
            default: break
            }
        }
        .scrollDismissesKeyboard(.interactively)
    }

    /// From the lowest place the list can have. The screen of this phone is 874 points high.
    private func off(_ g: ScrollGeometry) -> Double {
        let high = how.way == .frame ? g.containerSize.height + g.contentInsets.bottom + 116 : 874
        return g.contentOffset.y - (g.contentSize.height + g.contentInsets.bottom - high)
    }

    private func say(_ when: String) {
        guard let g = seen else { return print("LAB \(how.way) \(how.rows) \(when) nothing") }
        let n = { (x: Double) in String(Int(x.rounded())) }
        print("LAB \(how.way) \(how.rows) \(when): off \(n(off(g))) worst \(n(worst)) y \(n(g.contentOffset.y)) content \(n(g.contentSize.height)) box \(n(g.containerSize.height)) in \(n(g.contentInsets.top))+\(n(g.contentInsets.bottom)) edge \(place.edge == .bottom)")
        worst = 0
    }
}

struct Placed: ViewModifier {
    @Binding var place: ScrollPosition
    let way: Way
    func body(content: Self.Content) -> some View {
        switch way {
        case .plain: content.defaultScrollAnchor(.bottom, for: .initialOffset).defaultScrollAnchor(.bottom, for: .alignment).scrollPosition($place, anchor: .bottom)
        default: content.defaultScrollAnchor(.bottom).scrollPosition($place, anchor: .bottom)
        }
    }
}
