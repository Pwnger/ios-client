import SwiftUI

struct Line: Identifiable, Equatable { let id: Int64; let tall: Double }

/// now: as in the app. still: the panel comes without an animation. loose: the position has no anchor. sizes: the anchor is not for changes of size.
/// inset: safeAreaInset. free: no position, only the anchor. told: after the panel the list is sent to its end.
enum Way: String, CaseIterable { case now, still, loose, sizes, inset, free, told }

struct Case: Hashable { let way: Way; let rows: Int }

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
                    try? await Task.sleep(for: .seconds(8.5))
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
                try? await Task.sleep(for: .seconds(1.3))
                if how.way == .told { withAnimation(.smooth) { place.scrollTo(edge: .bottom) }; try? await Task.sleep(for: .seconds(0.8)) }
                say("tray")
                tray = false
                try? await Task.sleep(for: .seconds(1.3))
                say("shut")
                here = true
                try? await Task.sleep(for: .seconds(1.3))
                say("keys")
                (here, tray) = (false, true)
                try? await Task.sleep(for: .seconds(1.3))
                say("keys to tray")
                withAnimation(.spring) { rows?.append(Line(id: 99, tall: 61)) }
                withAnimation(.smooth) { place.scrollTo(edge: .bottom) }
                try? await Task.sleep(for: .seconds(1))
                say("letter")
            }
    }

    @ViewBuilder private var whole: some View {
        let list = ZStack { if let rows { self.list(rows) } else { Color.clear } }
            .background(Color.gray.opacity(0.1))
            .safeAreaBar(edge: .top) { Color.clear.frame(height: 0) }
        if how.way == .inset { list.safeAreaInset(edge: .bottom) { bar } } else { list.safeAreaBar(edge: .bottom) { bar } }
    }

    private var bar: some View {
        VStack(spacing: 8) {
            TextField("Message", text: $text).focused($here).frame(maxWidth: .infinity).frame(height: 48).padding(.horizontal, 12).glassEffect()
            if tray { Color.blue.frame(height: 300).clipShape(.rect(cornerRadius: 30)).transition(.move(edge: .bottom).combined(with: .opacity)) }
        }
        .padding(.horizontal, 12).padding(.bottom, 8)
        .animation(how.way == .still ? nil : .smooth, value: tray)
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
        }
        .modifier(Placed(place: $place, way: how.way))
        .onScrollTargetVisibilityChange(idType: Int64.self, threshold: 0.05) { _ in }
        .onScrollGeometryChange(for: ScrollGeometry.self) { $0 } action: { _, now in seen = now }
        .scrollDismissesKeyboard(.interactively)
    }

    private func say(_ when: String) {
        guard let g = seen else { return print("LAB \(how.way) \(how.rows) \(when) nothing") }
        let n = { (x: Double) in String(Int(x.rounded())) }
        print("LAB \(how.way) \(how.rows) \(when): off by \(n(g.visibleRect.maxY - g.contentSize.height - g.contentInsets.bottom)) y \(n(g.contentOffset.y)) content \(n(g.contentSize.height)) box \(n(g.containerSize.height)) in \(n(g.contentInsets.top))+\(n(g.contentInsets.bottom)) edge \(String(describing: place.edge)) id \(String(describing: place.viewID(type: Int64.self)))")
    }
}

struct Placed: ViewModifier {
    @Binding var place: ScrollPosition
    let way: Way
    func body(content: Self.Content) -> some View {
        switch way {
        case .loose: content.defaultScrollAnchor(.bottom).scrollPosition($place)
        case .sizes: content.defaultScrollAnchor(.bottom, for: .initialOffset).defaultScrollAnchor(.bottom, for: .alignment).scrollPosition($place, anchor: .bottom)
        case .free: content.defaultScrollAnchor(.bottom)
        default: content.defaultScrollAnchor(.bottom).scrollPosition($place, anchor: .bottom)
        }
    }
}
