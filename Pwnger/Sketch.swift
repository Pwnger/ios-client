import Foundation
import Observation

/// What the person does to a photo before it is sent. All places are shares of the photo as it is turned now.
@MainActor @Observable
final class Sketch {
    /// A line drawn with a finger. `width` is a share of the shorter side of the photo.
    struct Line: Equatable {
        let color: UInt32
        let width: Double
        var points: [CGPoint]
    }

    static let whole = CGRect(x: 0, y: 0, width: 1, height: 1)
    /// The smallest part of a side that a crop leaves.
    private static let least = 0.1
    /// The core makes photos no bigger than this.
    private static let most = 2048.0

    /// Quarter turns clockwise.
    private(set) var turns = 0
    private(set) var crop = whole
    var lines: [Line] = []
    /// As it was opened, in points.
    private let opened: CGSize

    init(_ size: CGSize) { opened = size }

    var touched: Bool { turns != 0 || crop != Self.whole || !lines.isEmpty }

    /// The size of the whole photo as it is turned now.
    var size: CGSize { turns % 2 == 0 ? opened : CGSize(width: opened.height, height: opened.width) }

    /// The size of what will be sent.
    var sent: CGSize {
        let (width, height) = (size.width * crop.width, size.height * crop.height)
        let scale = min(Self.most / max(width, height), 1)
        return CGSize(width: max((width * scale).rounded(), 1), height: max((height * scale).rounded(), 1))
    }

    /// Everything drawn turns together with the photo.
    func turn() {
        turns = (turns + 1) % 4
        crop = CGRect(x: 1 - crop.maxY, y: crop.minX, width: crop.height, height: crop.width)
        for i in lines.indices { lines[i].points = lines[i].points.map { CGPoint(x: 1 - $0.y, y: $0.x) } }
    }

    /// Moves one corner of the crop.
    func pull(left: Bool, top: Bool, by: CGSize) {
        func inside(_ value: Double, _ low: Double, _ high: Double) -> Double { min(max(value, low), max(low, high)) }
        let c = crop
        let x = (left ? inside(c.minX + by.width, 0, c.maxX - Self.least) : c.minX, left ? c.maxX : inside(c.maxX + by.width, c.minX + Self.least, 1))
        let y = (top ? inside(c.minY + by.height, 0, c.maxY - Self.least) : c.minY, top ? c.maxY : inside(c.maxY + by.height, c.minY + Self.least, 1))
        crop = CGRect(x: x.0, y: y.0, width: x.1 - x.0, height: y.1 - y.0)
    }

    func shift(by: CGSize) {
        crop.origin = CGPoint(x: min(max(crop.minX + by.width, 0), 1 - crop.width), y: min(max(crop.minY + by.height, 0), 1 - crop.height))
    }

    func uncrop() { crop = Self.whole }
}
