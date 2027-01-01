import SwiftUI

struct Line: Identifiable, Equatable { let id: Int64; var tall: Double }

struct Case: Hashable { let again: Bool; let seed: Int; let count: Int }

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
            for again in [false, true] {
                for seed in 1...4 {
                    path = [Case(again: again, seed: seed, count: seed == 1 ? 9 : 60)]
                    try? await Task.sleep(for: .seconds(13))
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
    @State private var shown: [Int64] = []
    @State private var bar = 48.0
    @State private var atEnd = true

    var body: some View {
        ZStack { if rows != nil { list } else { Color.clear } }
            .background(Color.gray.opacity(0.1))
            .safeAreaBar(edge: .top) { Color.clear.frame(height: 0) }
            .safeAreaBar(edge: .bottom) { Text("Message").frame(maxWidth: .infinity).frame(height: bar).background(.yellow.opacity(0.5)).padding(.horizontal, 12).padding(.bottom, 8) }
            .navigationTitle("\(how.seed) \(atEnd ? "end" : "-")").toolbarTitleDisplayMode(.inline)
            .task {
                try? await Task.sleep(for: .milliseconds(60))
                var n = UInt64(how.seed) &* 7919
                let talls = (0..<how.count).map { _ in n = n &* 6364136223846793005 &+ 1442695040888963407; return [36.0, 36, 61, 61, 82, 90, 120, 180, 300, 420][Int((n >> 33) % 10)] }
                rows = talls.enumerated().map { Line(id: Int64($0), tall: $1) }
                let last = how.count - 1
                try? await Task.sleep(for: .seconds(1)); say("open")
                withAnimation(.spring) { rows?[last - 1].tall += 60 }
                try? await Task.sleep(for: .seconds(1)); say("grown")
                withAnimation(.spring) { bar = 348 }
                try? await Task.sleep(for: .seconds(1)); say("panel")
                withAnimation(.spring) { rows?.append(Line(id: 900, tall: 61)) }
                down()
                try? await Task.sleep(for: .seconds(1)); say("said over the panel")
                withAnimation(.spring) { bar = 48 }
                try? await Task.sleep(for: .seconds(1)); say("closed")
                withAnimation(.spring) { rows?.append(Line(id: 901, tall: 300)) }
                down()
                try? await Task.sleep(for: .seconds(1)); say("more")
                for i in 0..<4 { withAnimation(.spring) { rows?.append(Line(id: 902 + Int64(i), tall: 82)) }; down(); try? await Task.sleep(for: .milliseconds(120)) }
                try? await Task.sleep(for: .seconds(1)); say("four at once")
                withAnimation(.smooth) { place.scrollTo(id: Int64(3), anchor: .center) }
                try? await Task.sleep(for: .seconds(1)); say("to the fourth")
                withAnimation(.spring) { rows?.append(Line(id: 950, tall: 82)) }
                try? await Task.sleep(for: .seconds(1)); say("one comes meanwhile")
                down()
                try? await Task.sleep(for: .seconds(1.3)); say("down again")
            }
    }

    private func down() {
        withAnimation(.smooth, completionCriteria: .logicallyComplete) { place.scrollTo(edge: .bottom) } completion: {
            if how.again, !atEnd, place.edge == .bottom { place.scrollTo(edge: .bottom) }
        }
    }

    private var list: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(rows ?? []) { row in
                    RoundedRectangle(cornerRadius: 12).fill(row.id % 2 == 0 ? Color.mint : .orange).overlay { Text("\(row.id)") }
                        .frame(height: max(0, row.tall - 3)).padding(.bottom, 3)
                        .padding(.horizontal, 12)
                        .transition(.scale(scale: 0.4, anchor: .bottomTrailing).combined(with: .opacity))
                }
            }
            .scrollTargetLayout()
            .padding(.vertical, 8)
        }
        .defaultScrollAnchor(.bottom)
        .scrollPosition($place, anchor: .bottom)
        .onScrollTargetVisibilityChange(idType: Int64.self, threshold: 0.05) { shown = $0 }
        .onScrollGeometryChange(for: ScrollGeometry.self) { $0 } action: { _, now in seen = now }
        .onScrollGeometryChange(for: Bool.self) { $0.visibleRect.maxY > $0.contentSize.height + $0.contentInsets.bottom - 40 } action: { _, now in atEnd = now }
    }

    private func say(_ when: String) {
        guard let g = seen else { return print("LAB \(how) \(when) nothing") }
        let n = { (x: Double) in String(Int(x.rounded())) }
        let whole = g.containerSize.height + g.contentInsets.top + g.contentInsets.bottom
        let right = max(g.contentSize.height + g.contentInsets.bottom - whole, -g.contentInsets.top)
        print("LAB \(how.again ? "again" : "once ") \(how.seed) \(when): off by \(n(g.contentOffset.y - right)) content \(n(g.contentSize.height)) \(atEnd ? "end" : "-") shown \(shown.min() ?? -1)...\(shown.max() ?? -1) of \(rows?.last?.id ?? -1)")
    }
}
