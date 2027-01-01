import SwiftUI

struct Line: Identifiable, Equatable { let id: Int64; let tall: Double }

enum Way: String, CaseIterable { case now, loose, rows, both }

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
                for more in [0.0, 200, 240, 260, 280, 300, 340, 400, 700] {
                    path = [Case(way: way, more: more)]
                    try? await Task.sleep(for: .seconds(3.4))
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

    var body: some View {
        list
            .defaultScrollAnchor(.bottom)
            .modifier(Placed(place: $place, anchored: how.way == .now || how.way == .rows))
            .onScrollTargetVisibilityChange(idType: Int64.self, threshold: 0.05) { _ in }
            .onScrollGeometryChange(for: ScrollGeometry.self) { $0 } action: { _, now in seen = now }
            .background(Color.gray.opacity(0.1))
            .safeAreaBar(edge: .top) { Color.clear.frame(height: 0) }
            .safeAreaBar(edge: .bottom) { Text("Message").frame(maxWidth: .infinity).frame(height: 48).glassEffect().padding(.horizontal, 12).padding(.bottom, 8) }
            .navigationTitle("Alice").toolbarTitleDisplayMode(.inline)
            .task {
                try? await Task.sleep(for: .milliseconds(60))
                rows = (0..<8).map { Line(id: $0, tall: [36, 90, 82, 36, 36, 100, 61, 61][Int($0)]) } + [Line(id: 8, tall: how.more)]
                try? await Task.sleep(for: .seconds(1.2))
                say("open")
                withAnimation(.spring) { rows?.append(Line(id: 9, tall: 61)) }
                withAnimation(.smooth) { place.scrollTo(edge: .bottom) }
                try? await Task.sleep(for: .seconds(1))
                say("more")
                withAnimation(.smooth) { place.scrollTo(id: Int64(0), anchor: .center) }
                try? await Task.sleep(for: .seconds(0.8))
                say("up")
            }
    }

    private var list: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(rows ?? []) { row in
                    RoundedRectangle(cornerRadius: 12).fill(row.id % 2 == 0 ? Color.mint : .orange).frame(height: row.tall - 3).padding(.bottom, 3)
                        .padding(.horizontal, how.way == .rows || how.way == .both ? 12 : 0)
                        .transition(.scale(scale: 0.4, anchor: .bottomTrailing).combined(with: .opacity))
                }
            }
            .scrollTargetLayout()
            .padding(.horizontal, how.way == .rows || how.way == .both ? 0 : 12)
            .padding(.vertical, 8)
        }
    }

    private func say(_ when: String) {
        guard let g = seen else { return print("LAB \(how.way) \(how.more) \(when) nothing") }
        let n = { (x: Double) in String(Int(x.rounded())) }
        print("LAB \(how.way) \(n(how.more)) \(when): x \(n(g.contentOffset.x)) y \(n(g.contentOffset.y)) content \(n(g.contentSize.width))x\(n(g.contentSize.height)) box \(n(g.containerSize.height)) in \(n(g.contentInsets.top))+\(n(g.contentInsets.bottom)) visible \(n(g.visibleRect.minY))..\(n(g.visibleRect.maxY)) bounds \(n(g.bounds.minY))..\(n(g.bounds.maxY)) edge \(String(describing: place.edge))")
    }
}

struct Placed: ViewModifier {
    @Binding var place: ScrollPosition
    let anchored: Bool
    func body(content: Self.Content) -> some View {
        if anchored { content.scrollPosition($place, anchor: .bottom) } else { content.scrollPosition($place) }
    }
}
