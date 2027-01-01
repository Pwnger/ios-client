import SwiftUI

/// A small film of the first start: `t` goes from 0 to 1, and its last frame says the same as the whole. A field of 100 by 100.
typealias Scene = (GraphicsContext, Double) -> Void

/// Plays a film once. The clock stands still when it is over, and with reduced motion only the last frame is shown.
struct Film: View {
    let scene: Scene
    let since: Date
    static let seconds = 2.6
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var over = false

    var body: some View {
        TimelineView(.animation(paused: still || over)) { time in
            Canvas { context, size in
                let side = min(size.width, size.height)
                var field = context
                field.translateBy(x: (size.width - side) / 2, y: (size.height - side) / 2)
                field.scaleBy(x: side / 100, y: side / 100)
                scene(field, still || over ? 1 : min(max(time.date.timeIntervalSince(since) / Self.seconds, 0), 1))
            }
        }
        .task(id: since) {
            over = false
            try? await Task.sleep(for: .seconds(Self.seconds + 0.1))
            if !Task.isCancelled { over = true }
        }
        .accessibilityHidden(true)
    }
}

extension Double {
    /// How much of the way between two moments is behind, soft at both ends.
    fileprivate func part(_ from: Double, _ to: Double) -> Double {
        let x = Swift.min(Swift.max((self - from) / (to - from), 0), 1)
        return x * x * (3 - 2 * x)
    }

    /// The same with a leap over the end and back.
    fileprivate func pop(_ from: Double, _ to: Double) -> Double {
        let x = Swift.min(Swift.max((self - from) / (to - from), 0), 1) - 1
        return 1 + 2.7 * x * x * x + 1.7 * x * x
    }
}

private func at(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x, y: y) }

private func between(_ a: CGPoint, _ b: CGPoint, _ part: Double) -> CGPoint { at(a.x + (b.x - a.x) * part, a.y + (b.y - a.y) * part) }

private func around(_ degrees: Double, _ far: Double) -> CGPoint {
    at(50 + far * cos(degrees * .pi / 180), 50 + far * sin(degrees * .pi / 180))
}

extension GraphicsContext {
    fileprivate func line(_ path: Path, _ color: Color, _ width: Double, dash: [CGFloat] = []) {
        stroke(path, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round, dash: dash))
    }

    fileprivate func bar(_ color: Color, _ from: CGPoint, _ to: CGPoint, _ width: Double) {
        line(Path { $0.move(to: from); $0.addLine(to: to) }, color, width)
    }

    fileprivate func bars(_ points: [CGPoint], _ color: Color, _ width: Double) { line(Path { $0.addLines(points) }, color, width) }

    fileprivate func card(_ color: Color, _ left: Double, _ top: Double, _ right: Double, _ bottom: Double, _ round: Double = 6) {
        let rect = CGRect(x: left, y: top, width: right - left, height: bottom - top)
        fill(Path(roundedRect: rect, cornerRadius: min(round, rect.width / 2, rect.height / 2), style: .continuous), with: .color(color))
    }

    fileprivate func dot(_ color: Color, _ middle: CGPoint, _ far: Double) {
        let far = max(far, 0)
        fill(Path(ellipseIn: CGRect(x: middle.x - far, y: middle.y - far, width: far * 2, height: far * 2)), with: .color(color))
    }

    fileprivate func arc(_ color: Color, _ middle: CGPoint, _ far: Double, _ from: Double, _ sweep: Double, _ width: Double) {
        line(Path { $0.addRelativeArc(center: middle, radius: far, startAngle: .degrees(from), delta: .degrees(sweep)) }, color, width)
    }

    /// Draws something bigger or smaller, turned and moved, about a point.
    fileprivate func about(
        _ point: CGPoint, scale: Double = 1, tall: Double? = nil, turn: Double = 0, down: Double = 0, _ draw: (GraphicsContext) -> Void
    ) {
        // A matrix of zeros draws nothing and complains.
        guard abs(scale) > 0.001, abs(tall ?? 1) > 0.001 else { return }
        var inner = self
        inner.translateBy(x: point.x, y: point.y + down)
        inner.rotate(by: .degrees(turn))
        inner.scaleBy(x: scale, y: tall ?? scale)
        inner.translateBy(x: -point.x, y: -point.y)
        draw(inner)
    }
}

/// Something bright falls over a conversation, is struck out and drops away.
let noAds: Scene = { c, t in
    for (i, r) in [(14.0, 24.0, 62.0, 40.0), (36, 46, 86, 62), (14, 68, 50, 82)].enumerated() {
        let grown = t.pop(Double(i) * 0.07, 0.25 + Double(i) * 0.07)
        c.about(at(i == 1 ? r.2 : r.0, r.3), scale: grown) { $0.card(i == 1 ? Ink.signal : Ink.primary, r.0, r.1, r.2, r.3, 8) }
    }
    let (falls, struck, gone) = (t.pop(0.25, 0.45), t.part(0.5, 0.62), t.part(0.68, 1))
    guard falls > 0.01, gone < 1 else { return }
    // It is gone before it reaches the list below.
    c.about(at(50, 50), scale: 1 - gone, turn: -6 + 40 * gone, down: -90 * (1 - falls) + 80 * gone) { c in
        c.card(Ink.warm, 16, 24, 84, 74, 7)
        c.card(Ink.onWarm, 24, 32, 44, 52, 4)
        for (i, right) in [74.0, 68, 76].enumerated() {
            c.bar(Ink.onWarm, at(52, 35 + Double(i) * 8), at(right, 35 + Double(i) * 8), 3)
        }
        c.card(Ink.onWarm, 24, 60, 60, 67, 3.5)
        if struck > 0 { c.bar(Ink.error, at(12, 80), between(at(12, 80), at(88, 18), struck), 6) }
    }
}

/// An eye looks about and closes.
let noEyes: Scene = { c, t in
    let open = min(t.pop(0, 0.2), 1) * (1 - t.part(0.6, 0.82))
    let lower = Path { $0.move(to: at(12, 52)); $0.addQuadCurve(to: at(88, 52), control: at(50, 92)) }
    if open > 0.02 {
        // The lower lid stays where it is, the upper one comes down to it.
        let lid = Path {
            $0.move(to: at(12, 52))
            $0.addQuadCurve(to: at(88, 52), control: at(50, 52 - 52 * open))
            $0.addQuadCurve(to: at(12, 52), control: at(50, 92))
        }
        c.fill(lid, with: .color(Ink.ground))
        let look = 11 * (t.part(0.18, 0.32) - 2 * t.part(0.36, 0.5) + t.part(0.52, 0.62))
        c.about(at(50, 56), tall: open) { c in
            c.dot(Ink.primary, at(50 + look, 52), 14)
            c.dot(Ink.signal, at(50 + look, 52), 6)
        }
        c.line(lid, Ink.primary, 5)
        return
    }
    let lashes = t.pop(0.8, 1)
    c.line(lower, Ink.primary, 6)
    for (x, y, way) in [(24.0, 63.0, -7.0), (41, 71, -3), (59, 71, 3), (76, 63, 7)] {
        c.bar(Ink.primary, at(x, y), at(x + way * lashes, y + 12 * lashes), 5)
    }
}

/// The lines of a questionnaire shrink to nothing, and a key is left.
let noForms: Scene = { c, t in
    for i in 0..<3 {
        let i = Double(i)
        let here = t.pop(i * 0.06, 0.2 + i * 0.06) * (1 - t.part(0.36 + i * 0.09, 0.52 + i * 0.09))
        if here <= 0.01 { continue }
        let y = 28 + i * 22
        c.dot(Ink.signal, at(20, y), 7 * here)
        c.bar(Ink.primary, at(34, y), at(34 + (52 - i * 9) * here, y), 8 * min(here, 1))
    }
    let key = t.pop(0.68, 0.95)
    guard key > 0.01 else { return }
    c.about(at(50, 50), scale: key, turn: -35 * key) { c in
        c.arc(Ink.primary, at(30, 50), 13, 0, 360, 8)
        c.bar(Ink.primary, at(44, 50), at(84, 50), 8)
        c.bar(Ink.primary, at(70, 50), at(70, 62), 8)
        c.bar(Ink.primary, at(83, 50), at(83, 60), 8)
        c.dot(Ink.signal, at(30, 50), 4)
    }
}

/// Everybody hangs on one middle; it goes, and they hold on to each other.
let noCentre: Scene = { c, t in
    let all = (0..<6).map { around(Double($0) * 60 - 90, 36) }
    let (left, joined) = (1 - t.part(0.38, 0.56), t.part(0.5, 0.85))
    for (i, one) in all.enumerated() {
        let near = t.part(0.1 + Double(i) * 0.03, 0.3 + Double(i) * 0.03) * left
        if near > 0.01 { c.bar(Ink.onPrimarySoft.opacity(0.6 * left), at(50, 50), between(at(50, 50), one, near), 2.5) }
        if joined > 0.01 {
            for step in 1...2 { c.bar(Ink.primary.opacity(step == 1 ? 1 : 0.45), one, between(one, all[(i + step) % 6], joined), step == 1 ? 3 : 2) }
        }
    }
    if left > 0.01 { c.dot(Ink.error, at(50, 50), 13 * t.pop(0, 0.18) * left) }
    for (i, one) in all.enumerated() {
        c.dot(i % 3 == 0 ? Ink.signal : Ink.primary, one, 7.5 * t.pop(0.08 + Double(i) * 0.03, 0.3 + Double(i) * 0.03))
    }
}

/// A lock snaps shut, and two rings close around it: the classical cipher and the one that withstands a quantum computer.
let strong: Scene = { c, t in
    let (here, shut) = (t.pop(0, 0.22), t.pop(0.3, 0.48))
    c.about(at(50, 55), scale: here) { c in
        let up = 44 - 11 * (1 - shut)
        c.line(Path {
            $0.move(to: at(38, up + 6))
            $0.addLine(to: at(38, up - 6))
            $0.addCurve(to: at(62, up - 6), control1: at(38, up - 23), control2: at(62, up - 23))
            $0.addLine(to: at(62, shut > 0.6 ? up + 6 : up))
        }, Ink.primary, 6)
        c.card(Ink.primary, 29, 46, 71, 77, 8)
        c.dot(Ink.primarySoft, at(50, 59), 4.5)
        c.bar(Ink.primarySoft, at(50, 61), at(50, 67), 3.5)
    }
    let (first, second) = (t.part(0.48, 0.85), t.part(0.6, 1))
    if first > 0.01 { c.arc(Ink.signal, at(50, 54), 44, -90, 360 * first, 3) }
    if second > 0.01 { c.arc(Ink.primary, at(50, 54), 50, 90, 360 * second, 3) }
}

/// A letter goes from one stop to another and rests at each.
let slow: Scene = { c, t in
    let stops = [at(8, 66), at(29, 32), at(50, 66), at(71, 32), at(92, 66)]
    c.line(Path { $0.addLines(stops) }, Ink.onWarmSoft.opacity(0.35), 2.5, dash: [1, 6])
    let legs = (0..<4).map { t.part(0.12 + Double($0) * 0.21, 0.28 + Double($0) * 0.21) }
    for (i, done) in legs.enumerated() where done > 0 { c.bar(Ink.signal, stops[i], between(stops[i], stops[i + 1], done), 3.5) }
    for i in 1...3 {
        let here = t.pop(0.02 * Double(i), 0.14 + 0.02 * Double(i))
        // It swells when the letter is in it.
        let rests = legs[i - 1] * (1 - legs[i])
        for (k, color) in [Ink.warm, Ink.warmSoft, Ink.warm].enumerated() { c.dot(color, stops[i], (9.5 - Double(k) * 3 + rests * 1.5) * here) }
    }
    var now = stops[0]
    for (i, done) in legs.enumerated() where done > 0 { now = between(stops[i], stops[i + 1], done) }
    c.card(Ink.primary, now.x - 9, now.y - 6.5, now.x + 9, now.y + 6.5, 2.5)
    c.bars([at(now.x - 7, now.y - 4), at(now.x, now.y + 1.5), at(now.x + 7, now.y - 4)], Ink.onPrimary, 1.8)
}

/// A field of empty places, and a few of them light up around us.
let few: Scene = { c, t in
    func place(_ i: Int) -> CGPoint { at(14 + Double(i % 5) * 18, 14 + Double(i / 5) * 18) }
    for i in 0..<25 { c.dot(Ink.onWarmSoft.opacity(0.22), place(i), 3 * t.pop(Double(i) * 0.008, 0.15 + Double(i) * 0.008)) }
    for (i, one) in [6, 8, 16, 19].enumerated() {
        let found = t.part(0.35 + Double(i) * 0.1, 0.55 + Double(i) * 0.1)
        if found <= 0.01 { continue }
        c.bar(Ink.primary.opacity(0.5), place(12), between(place(12), place(one), found), 2)
        c.dot(Ink.primary, place(one), 6.5 * t.pop(0.45 + Double(i) * 0.1, 0.65 + Double(i) * 0.1))
    }
    c.dot(Ink.signal, place(12), 9 * t.pop(0.18, 0.38))
}

/// The phone stays in touch by itself, wave after wave, and its charge runs down.
let hungry: Scene = { c, t in
    let here = t.pop(0, 0.18)
    let left = 1 - 0.78 * t.part(0.2, 0.9)
    c.about(at(50, 62), scale: here) { c in
        c.line(Path(roundedRect: CGRect(x: 14, y: 44, width: 66, height: 36), cornerRadius: 9), Ink.primary, 5)
        c.card(Ink.primary, 84, 55, 90, 69, 3)
        c.card(left > 0.35 ? Ink.primary : Ink.error, 21, 51, 21 + 52 * left, 73, 4)
    }
    for i in 0..<3 {
        // Three times over; the last wave stays.
        let gone = t * 3.5 - Double(i) * 0.22
        let out = t > 0.85 ? 1 : gone - gone.rounded(.down)
        c.arc(Ink.signal.opacity(min(max(here, 0), 1) * out), at(47, 34), 8 + Double(i) * 8, 225, 90, 3.5)
    }
}

/// A small letter gets one wrapping after another, and all of it goes up and down the wire.
let heavy: Scene = { c, t in
    for i in [2, 1, 0] {
        // The innermost has the colour of the ground: it is the gap inside the first wrapping.
        let from = i == 2 ? 0.48 : 0.26
        let (w, h) = (16 + Double(i) * 7.5, 12 + Double(i) * 7.5)
        c.about(at(50, 50), scale: t.pop(from, from + 0.18)) {
            $0.card([Ink.warmSoft, Ink.signal, Ink.warm][i], 50 - w, 50 - h, 50 + w, 50 + h, 5 + Double(i) * 2)
        }
    }
    c.about(at(50, 50), scale: t.pop(0.02, 0.2)) { c in
        c.card(Ink.primary, 39, 42, 61, 58, 3)
        c.bars([at(41.5, 45), at(50, 52), at(58.5, 45)], Ink.onPrimary, 2)
    }
    let long = 40 * t.part(0.6, 0.9)
    guard long >= 1 else { return }
    for (x, tail, way) in [(6.0, 70.0, -1.0), (94, 30, 1)] {
        let tip = tail + way * long
        c.bar(Ink.primary, at(x, tail), at(x, tip), 4.5)
        for side in [-6.0, 6] { c.bar(Ink.primary, at(x, tip), at(x + side, tip - way * 8), 4.5) }
    }
}

/// The phone is put aside, its screen goes dark, and the letters wait outside until it is picked up.
let asleep: Scene = { c, t in
    let (here, dark, wakes) = (t.pop(0, 0.18), t.part(0.24, 0.36), t.part(0.8, 0.92))
    let night = dark * (1 - wakes)
    c.about(at(64, 50), scale: here) { c in
        c.card(Ink.primary, 42, 10, 86, 90, 9)
        c.card(Ink.primarySoft, 47, 17, 81, 83, 5)
        c.card(Ink.onPrimarySoft.opacity(night), 47, 17, 81, 83, 5)
        // The moon over the dark screen.
        var moon = c
        moon.opacity = night
        moon.dot(Ink.warmSoft, at(64, 36), 8)
        moon.dot(Ink.onPrimarySoft, at(68, 33), 7)
    }
    for i in 0..<3 {
        let k = Double(i)
        let comes = t.part(0.36 + k * 0.12, 0.52 + k * 0.12)
        if comes <= 0.01 { continue }
        // They come up to the glass one by one and go in all together.
        let goes = t.pop(0.88 + k * 0.02, 0.96 + k * 0.02)
        let x = -14 + 30 * comes + 48 * goes
        let y = 28 + k * 22 + (58 + k * 9 - 28 - k * 22) * goes
        c.card(Ink.signal, x - 9, y - 6.5, x + 9, y + 6.5, 2.5)
        c.bars([at(x - 7, y - 4), at(x, y + 1.5), at(x + 7, y - 4)], Ink.onSignal, 1.8)
    }
}
