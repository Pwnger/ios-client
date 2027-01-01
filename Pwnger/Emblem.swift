import SwiftUI

/// A closed line around a middle: `far` tells how far it is at an angle, 1 at most.
struct Lobed: Equatable {
    var count: Double
    var depth: Double

    static let circle = Lobed(count: 0, depth: 0)
    static let cookie4 = Lobed(count: 4, depth: 0.2)
    static let cookie6 = Lobed(count: 6, depth: 0.16)
    static let cookie7 = Lobed(count: 7, depth: 0.14)
    static let cookie9 = Lobed(count: 9, depth: 0.12)
    static let cookie12 = Lobed(count: 12, depth: 0.1)
    static let clover = Lobed(count: 4, depth: 0.34)
    static let sunny = Lobed(count: 8, depth: 0.2)
    static let burst = Lobed(count: 10, depth: 0.3)

    func far(_ angle: Double) -> Double { 1 - depth / 2 + depth / 2 * cos(count * angle) }
}

/// On the way from one line to another.
struct Blob: SwiftUI.Shape {
    var from: Lobed
    var to: Lobed
    var part: Double

    init(_ from: Lobed, _ to: Lobed? = nil, part: Double = 0) {
        (self.from, self.to, self.part) = (from, to ?? from, part)
    }

    var animatableData: Double {
        get { part }
        set { part = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let (middle, side) = (CGPoint(x: rect.midX, y: rect.midY), min(rect.width, rect.height) / 2)
        return Path { path in
            for step in 0..<180 {
                let angle = Double(step) * .pi / 90 - .pi / 2
                // The first lobe looks up.
                let far = from.far(angle + .pi / 2) * (1 - part) + to.far(angle + .pi / 2) * part
                let point = CGPoint(x: middle.x + side * far * cos(angle), y: middle.y + side * far * sin(angle))
                if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
            path.closeSubpath()
        }
    }
}

enum Mood { case resting, seeking, linked, blocked }

/// The app's mark, which is also the connection state. Three layers, like the Tor onion: while the connection is being
/// sought they spin against each other, once found they stop and smooth out, when blocked they bristle.
struct Emblem: View {
    var mood = Mood.resting
    @State private var since = Date.now
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        // No endless motion without a reason: it lasts only while the connection is being sought.
        TimelineView(.animation(paused: mood != .seeking || still)) { time in
            let turn = mood == .seeking && !still ? time.date.timeIntervalSince(since) / 14 * 360 : 0
            GeometryReader { room in
                let side = min(room.size.width, room.size.height)
                ZStack {
                    layer(.cookie9, mood == .blocked ? Ink.errorSoft : Ink.primarySoft, side, turn)
                    layer(.cookie6, mood == .blocked ? Ink.error : Ink.primary, side * 0.68, -2 * turn)
                    layer(.cookie4, mood == .blocked ? Ink.errorSoft : Ink.signal, side * 0.3, 3 * turn)
                }
                .frame(width: room.size.width, height: room.size.height)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .animation(.spring(duration: 0.7, bounce: 0.45), value: mood)
        .onChange(of: mood) { since = .now }
        .accessibilityHidden(true)
    }

    private func layer(_ shape: Lobed, _ color: Color, _ side: Double, _ turn: Double) -> some View {
        Blob(shape, mood == .blocked ? .burst : .circle, part: mood == .blocked ? 1 : mood == .linked ? 0.5 : 0)
            .fill(color)
            .frame(width: side, height: side)
            .rotationEffect(.degrees(turn))
    }
}

extension Status {
    var mood: Mood {
        switch link {
        case .ready: .linked
        case .blocked: .blocked
        case .starting: .seeking
        case .off, .offline: .resting
        }
    }

    /// Of the way into the network.
    var done: Double? { if case .starting(let percent) = link { Double(percent) / 100 } else { nil } }
}

/// The mark with a ring: while the connection is being sought, it shows how much is done.
struct Beacon: View {
    let mood: Mood
    /// Of the way into the network, 0 to 1, or nothing to show.
    let done: Double?
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        Emblem(mood: mood)
            .scaleEffect(0.76)
            .overlay {
                if let done {
                    TimelineView(.animation(paused: still)) { time in
                        Ripple(done: done, phase: time.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2) * .pi)
                            .stroke(Ink.primary, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                            .animation(.spring(duration: 1), value: done)
                    }
                    .transition(.scale(scale: 1.2).combined(with: .opacity))
                }
            }
            .animation(.glide, value: done == nil)
    }
}

/// A part of a circle that is a wave.
private struct Ripple: SwiftUI.Shape {
    var done: Double
    let phase: Double

    var animatableData: Double {
        get { done }
        set { done = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height) / 2 - 2
        return Path { path in
            let steps = max(Int(done * 120), 1)
            for step in 0...steps {
                let angle = Double(step) / 120 * 2 * .pi - .pi / 2
                let far = side - 1.5 + 1.5 * sin(angle * 12 + phase)
                let point = CGPoint(x: rect.midX + far * cos(angle), y: rect.midY + far * sin(angle))
                if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
        }
    }
}
