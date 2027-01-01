import SwiftUI

@main
struct Lab: App {
    @State private var done = false
    var body: some Scene {
        WindowGroup {
            VStack(spacing: 20) {
                Color.gray.frame(width: 200, height: 20).overlay { Color.red.scaleEffect(x: 0.3, anchor: .leading) }
                Color.gray.frame(width: 200, height: 20).overlay { Color.blue.scaleEffect(x: 0.3, anchor: .bottomTrailing) }
                Slider(value: .constant(0.3)).frame(width: 200)
            }
            .environment(\.layoutDirection, .rightToLeft)
            .task { await look() }
        }
    }

    @MainActor private func look() async {
        for (name, way) in [("ltr", LayoutDirection.leftToRight), ("rtl", .rightToLeft)] {
            for (at, anchor) in [("leading", UnitPoint.leading), ("trailing", .trailing)] {
                let view = Color.white.frame(width: 200, height: 20).overlay { Color.red.scaleEffect(x: 0.3, anchor: anchor) }.environment(\.layoutDirection, way)
                let renderer = ImageRenderer(content: view)
                renderer.scale = 1
                guard let image = renderer.cgImage, let data = image.dataProvider?.data as Data? else { print("LAB \(name) \(at) no image"); continue }
                let step = image.bitsPerPixel / 8, row = image.bytesPerRow * 10
                func red(_ x: Int) -> Bool { let p = Array(data[(row + x * step)..<(row + x * step + step)]); return !(p[0] > 200 && p[1] > 200 && p[2] > 200) }
                print("LAB \(name) \(at): left \(red(10)), right \(red(190)), width \(image.width)")
            }
        }
        // The same on the screen itself: the pictures show it.
        try? await Task.sleep(for: .seconds(20))
        print("LAB end")
    }
}
