import SwiftUI

/// What does SwiftUI mirror by itself when the language is written from the right?
@main struct Lab: App {
    var body: some Scene { WindowGroup { Probe().environment(\.layoutDirection, .rightToLeft) } }
}

struct Probe: View {
    @State private var drag = 0.0
    var body: some View {
        VStack(spacing: 20) {
            Color.red.frame(width: 40, height: 40).offset(x: 50)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { print("LAB offset frame outside", $0) }
            Color.gray.frame(width: 200, height: 40).overlay(alignment: .topLeading) {
                Color.blue.frame(width: 20, height: 20).offset(x: 30)
                    .background(GeometryReader { g in Color.clear.onAppear { print("LAB leading + offset 30 in 200:", g.frame(in: .named("box")).minX) } })
            }.coordinateSpace(.named("box"))
            Color.gray.frame(width: 200, height: 40).overlay {
                GeometryReader { _ in
                    Color.green.frame(width: 20, height: 20)
                        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("pos")).midX } action: { print("LAB position 30 in 200:", $0) }
                        .position(x: 30, y: 20)
                }
            }.coordinateSpace(.named("pos"))
            Canvas { c, s in c.fill(Path(CGRect(x: 0, y: 0, width: 60, height: s.height)), with: .color(.purple)) }.frame(width: 200, height: 40).border(.black)
            Path { $0.addRect(CGRect(x: 0, y: 0, width: 60, height: 40)) }.fill(.orange).frame(width: 200, height: 40).border(.black)
            Rectangle().trim(from: 0, to: 0.3).stroke(.pink, lineWidth: 6).frame(width: 200, height: 40)
            HStack { Image(systemName: "arrowshape.turn.up.left.fill"); Image(systemName: "chevron.right"); Image(systemName: "chevron.forward"); Image(systemName: "paperplane.fill"); Image(systemName: "rectangle.portrait.and.arrow.right"); Image(systemName: "play.fill") }.font(.largeTitle)
            Text("مرحبا يا عالم, hello!")
            Text("Hello, world!").frame(maxWidth: .infinity, alignment: .leading).border(.black)
        }.padding()
    }
}
