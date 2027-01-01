import SwiftUI

struct Line: Identifiable, Equatable { let id: Int64; var tall: Double }

enum Way: String, CaseIterable { case now, noedge, late, latenoedge, roles }

struct Case: Hashable { let way: Way; let more: Double }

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
                for more in [0.0, 240, 400, 900] {
                    path = [Case(way: way, more: more)]
                    try? await Task.sleep(for: .seconds(6.6))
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
    @State private var place: ScrollPosition
    @State private var seen: ScrollGeometry?
    @State private var bar = 48.0
    @State private var atEnd = true

    init(how: Case) {
        self.how = how
        let edge = how.way != .noedge && how.way != .latenoedge
        _place = State(initialValue: edge ? ScrollPosition(idType: Int64.self, edge: .bottom) : ScrollPosition(idType: Int64.self))
    }

    var body: some View {
        ZStack {
            Color.gray.opacity(0.1)
            if rows != nil || how.way != .late && how.way != .latenoedge { list }
        }
        .navigationTitle("\(how.way.rawValue) \(Int(how.more)) \(atEnd ? "end" : "-")").toolbarTitleDisplayMode(.inline)
        .task {
            try? await Task.sleep(for: .milliseconds(60))
            rows = (0..<8).map { Line(id: $0, tall: [36, 90, 82, 36, 36, 100, 61, 61][Int($0)]) } + [Line(id: 8, tall: how.more)]
            try? await Task.sleep(for: .seconds(1)); say("open")
            withAnimation(.spring) { rows?[7].tall += 60 }
            try? await Task.sleep(for: .seconds(1)); say("grown")
            withAnimation(.spring) { bar = 348 }
            try? await Task.sleep(for: .seconds(1)); say("panel")
            withAnimation(.spring) { bar = 48 }
            try? await Task.sleep(for: .seconds(1)); say("closed")
            withAnimation(.spring) { rows?.append(Line(id: 9, tall: 61)) }
            withAnimation(.smooth) { place.scrollTo(edge: .bottom) }
            try? await Task.sleep(for: .seconds(1)); say("more")
            withAnimation(.smooth) { place.scrollTo(id: Int64(0), anchor: .center) }
            try? await Task.sleep(for: .seconds(0.8)); say("up")
        }
    }

    private var list: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(rows ?? []) { row in
                    RoundedRectangle(cornerRadius: 12).fill(row.id % 2 == 0 ? Color.mint : .orange).frame(height: max(0, row.tall - 3)).padding(.bottom, 3)
                        .padding(.horizontal, 12)
                        .transition(.scale(scale: 0.4, anchor: .bottomTrailing).combined(with: .opacity))
                }
            }
            .scrollTargetLayout()
            .padding(.vertical, 8)
        }
        .modifier(Anchored(roles: how.way == .roles))
        .scrollPosition($place, anchor: .bottom)
        .onScrollTargetVisibilityChange(idType: Int64.self, threshold: 0.05) { _ in }
        .onScrollGeometryChange(for: ScrollGeometry.self) { $0 } action: { _, now in seen = now }
        .onScrollGeometryChange(for: Bool.self) { $0.visibleRect.maxY > $0.contentSize.height + $0.contentInsets.bottom - 40 } action: { _, now in atEnd = now }
        .safeAreaBar(edge: .top) { Color.clear.frame(height: 0) }
        .safeAreaBar(edge: .bottom) { Text("Message").frame(maxWidth: .infinity).frame(height: bar).background(.yellow.opacity(0.5)).padding(.horizontal, 12).padding(.bottom, 8) }
    }

    private func say(_ when: String) {
        guard let g = seen else { return print("LAB \(how.way) \(how.more) \(when) nothing") }
        let n = { (x: Double) in String(Int(x.rounded())) }
        let whole = g.containerSize.height + g.contentInsets.top + g.contentInsets.bottom
        let right = max(g.contentSize.height + g.contentInsets.bottom - whole, -g.contentInsets.top)
        print("LAB \(how.way) \(n(how.more)) \(when): off by \(n(g.contentOffset.y - right)) x \(n(g.contentOffset.x)) content \(n(g.contentSize.height)) in \(n(g.contentInsets.top))+\(n(g.contentInsets.bottom)) \(atEnd ? "end" : "-")")
    }
}

struct Anchored: ViewModifier {
    let roles: Bool
    func body(content: Self.Content) -> some View {
        if roles { content.defaultScrollAnchor(.bottom, for: .initialOffset).defaultScrollAnchor(.bottom, for: .alignment) } else { content.defaultScrollAnchor(.bottom) }
    }
}
