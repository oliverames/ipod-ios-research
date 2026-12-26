/// Turns keys, trackpad scrolling and a mouse wheel into what a thumb would do
/// on the click wheel. It holds no clock: the host passes milliseconds in and
/// applies the actions that come back, in order.
public struct WheelInput {
    public enum Action: Equatable, Sendable {
        case touch(Int), lift, press(WheelButtons), release(WheelButtons)
    }
    public enum Direction: Sendable { case up, down }

    /// Wheel positions that move a menu by one row at the pace used here.
    public static let row = 8
    /// Trackpad points for one wheel position.
    static let pointsPerPosition = 3.0
    static let tick = 10.0 // milliseconds between reports
    static let fastest = 6 // positions in one report
    static let backlog = 30.0 // positions that may still be waiting when events stop
    static let restBeforeLift = 60.0
    static let holdDelay = 350.0
    static let shortestPress = 50.0

    private var pending = 0.0
    private var position = 0
    private var touching = false
    private var lastMotion = 0.0
    private var nextTick = 0.0
    private var scrollKey: (direction: Direction, since: Double)?
    private var repeating = false
    private var held: [(button: WheelButtons, since: Double)] = []
    private var releases: [(button: WheelButtons, at: Double)] = []
    private var queue: [Action] = []

    public init() {}

    public var pressed: WheelButtons { held.reduce(into: []) { $0.insert($1.button) } }

    // MARK: Buttons

    public mutating func press(_ b: WheelButtons, at now: Double) {
        guard !held.contains(where: { $0.button == b }) else { return }
        // A press must not drag the selection along with it.
        stopTurning()
        if let i = releases.firstIndex(where: { $0.button == b }) {
            releases.remove(at: i)
            queue.append(.release(b))
        }
        held.append((b, now))
        queue.append(.press(b))
    }

    public mutating func release(_ b: WheelButtons, at now: Double) {
        guard let i = held.firstIndex(where: { $0.button == b }) else { return }
        // Very short taps are stretched so that the firmware sees both edges.
        releases.append((b, max(now, held[i].since + Self.shortestPress)))
        held.remove(at: i)
    }

    /// Lets go of everything, for when the window loses focus.
    public mutating func releaseAll() {
        stopTurning()
        scrollKey = nil
        for b in held.map(\.button) + releases.map(\.button) { queue.append(.release(b)) }
        held = []; releases = []
    }

    // MARK: Turning

    /// One arrow press moves one row. Holding it keeps turning, faster over time.
    public mutating func startTurning(_ d: Direction, at now: Double) {
        guard scrollKey?.direction != d else { return }
        scrollKey = (d, now); repeating = false
        turn(d == .down ? Double(Self.row) : -Double(Self.row))
    }

    /// A tap still finishes its row, but a held key stops where it is.
    public mutating func stopTurning(_ d: Direction) {
        guard scrollKey?.direction == d else { return }
        scrollKey = nil
        if repeating { pending = 0; repeating = false }
    }

    /// Trackpad motion in points. Positive moves up, as in `scrollingDeltaY`,
    /// which already follows the natural scrolling setting.
    public mutating func scroll(points: Double, momentum: Bool) {
        if momentum && abs(points) < 1.5 { return } // cut the slow end of a coast
        turn(-points / Self.pointsPerPosition)
    }

    public enum ScrollPhase: Sendable { case began, moved, ended, coasting }
    public enum Swipe: Equatable, Sendable { case back, forward }

    /// Two fingers on a trackpad. The first few points decide whether the
    /// gesture turns the wheel or is a sideways swipe, and it stays that way.
    public mutating func trackpad(dx: Double, dy: Double, phase: ScrollPhase) -> Swipe? {
        if phase == .began { catchWheel(); gesture = .undecided(0, 0) }
        if phase == .coasting {
            if case .turning = gesture { scroll(points: dy, momentum: true) }
            return nil
        }
        switch gesture {
        case .undecided(let x, let y):
            let x = x + dx, y = y + dy
            gesture = .undecided(x, y)
            if abs(x) >= 12 && abs(x) > 2 * abs(y) { gesture = .sideways(x) }
            else if abs(y) >= 4 { gesture = .turning; scroll(points: y, momentum: false) }
        case .turning: scroll(points: dy, momentum: false)
        case .sideways(let x):
            gesture = .sideways(x + dx)
            if abs(x + dx) >= 60 { gesture = .done; return x + dx > 0 ? .back : .forward }
        case .done: break
        }
        return nil
    }
    private enum Gesture { case undecided(Double, Double), turning, sideways(Double), done }
    private var gesture = Gesture.undecided(0, 0)

    /// Notches of a mouse wheel. Positive moves up.
    public mutating func scroll(notches: Double) {
        guard notches != 0 else { return }
        let rows = min(4, max(1, abs(notches).rounded()))
        turn(notches > 0 ? -rows * Double(Self.row) : rows * Double(Self.row))
    }

    /// A thumb on the wheel itself. A full turn is 96 positions, clockwise when positive.
    public mutating func turn(by positions: Double) { turn(positions) }

    /// Fingers came back to the trackpad, which stops a coast at once.
    public mutating func catchWheel() { pending = 0 }

    private mutating func turn(_ positions: Double) {
        if pending * positions < 0 { pending = 0 } // a reversal takes effect now
        pending = min(Self.backlog, max(-Self.backlog, pending + positions))
    }

    private mutating func stopTurning() {
        pending = 0
        if touching { touching = false; queue.append(.lift) }
    }

    // MARK: Clock

    public mutating func advance(to now: Double) -> [Action] {
        for r in releases where now >= r.at { queue.append(.release(r.button)) }
        releases.removeAll { now >= $0.at }
        if now >= nextTick {
            nextTick = now + Self.tick
            if let k = scrollKey, now - k.since > Self.holdDelay {
                let speed = min(2.5, 0.8 + (now - k.since - Self.holdDelay) / 1500)
                repeating = true
                turn(k.direction == .down ? speed : -speed)
            }
            if abs(pending) >= 1 {
                if !touching {
                    // The first report only tells the firmware where the thumb landed.
                    touching = true
                    queue.append(.touch(position))
                } else {
                    let whole = Int(pending.rounded(.towardZero))
                    // Spread short moves out, and catch up when there is more to do.
                    let most = min(Self.fastest, max(1, abs(whole) / 5))
                    let step = whole.signum() * min(abs(whole), most)
                    pending -= Double(step)
                    position = ((position + step) % 96 + 96) % 96
                    queue.append(.touch(position))
                }
                lastMotion = now
            } else if touching, scrollKey == nil, now - lastMotion > Self.restBeforeLift {
                touching = false
                queue.append(.lift)
            }
        }
        defer { queue = [] }
        return queue
    }
}

extension ClickWheel {
    public func apply(_ action: WheelInput.Action) {
        switch action {
        case .touch(let p): touch(position: p)
        case .lift: lift()
        case .press(let b): press(b)
        case .release(let b): release(b)
        }
    }
}
