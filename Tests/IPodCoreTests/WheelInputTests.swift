import XCTest
@testable import IPodCore

final class WheelInputTests: XCTestCase {
    /// Runs the clock from `start` for `length` milliseconds and collects every action.
    private func play(_ input: inout WheelInput, from start: Double, for length: Double) -> [WheelInput.Action] {
        stride(from: start, to: start + length, by: 2).flatMap { input.advance(to: $0) }
    }

    /// Net wheel movement, counting each report as the shorter way around.
    private func distance(_ actions: [WheelInput.Action]) -> Int {
        var last: Int?, total = 0
        for a in actions {
            switch a {
            case .touch(let p):
                XCTAssertTrue((0..<96).contains(p))
                if let l = last { total += ((p - l + 48) % 96 + 96) % 96 - 48 }
                last = p
            case .lift: last = nil
            default: break
            }
        }
        return total
    }

    func testArrowTapMovesOneRowAndLifts() {
        for (d, expected) in [(WheelInput.Direction.down, WheelInput.row), (.up, -WheelInput.row)] {
            var input = WheelInput()
            input.startTurning(d, at: 0)
            input.stopTurning(d)
            let actions = play(&input, from: 0, for: 500)
            XCTAssertEqual(actions.first, .touch(0), "the first report only lands the thumb")
            XCTAssertEqual(distance(actions), expected)
            XCTAssertEqual(actions.last, .lift)
        }
    }

    func testHeldArrowKeepsTurningAndStopsOnRelease() {
        var input = WheelInput()
        input.startTurning(.down, at: 0)
        input.startTurning(.down, at: 30) // a system key repeat changes nothing
        XCTAssertGreaterThan(distance(play(&input, from: 0, for: 1500)), WheelInput.row * 8)
        input.stopTurning(.down)
        let after = play(&input, from: 1500, for: 500)
        XCTAssertLessThanOrEqual(abs(distance(after)), 2)
        XCTAssertEqual(after.last, .lift)
    }

    func testTrackpadFollowsTheSystemScrollDirection() {
        var input = WheelInput()
        input.scroll(points: -24, momentum: false) // content moves up, so the selection moves down
        XCTAssertEqual(distance(play(&input, from: 0, for: 500)), 8)
        input.scroll(points: 24, momentum: false)
        XCTAssertEqual(distance(play(&input, from: 500, for: 500)), -8)
    }

    func testCoastEndsPromptly() {
        var input = WheelInput()
        for _ in 0..<50 { input.scroll(points: -200, momentum: true) }
        let moving = play(&input, from: 0, for: 250)
        XCTAssertGreaterThan(distance(moving), 0)
        XCTAssertEqual(distance(play(&input, from: 250, for: 500)), 0, "nothing is left once events stop")
        input.scroll(points: -1, momentum: true)
        XCTAssertTrue(play(&input, from: 1000, for: 200).isEmpty, "the tail of a coast is ignored")
        input.scroll(points: -200, momentum: true)
        input.catchWheel()
        XCTAssertEqual(distance(play(&input, from: 1300, for: 200)), 0)
    }

    func testSidewaysSwipeNeverTurnsTheWheel() {
        var input = WheelInput()
        var swipes = [input.trackpad(dx: 1, dy: 0, phase: .began)]
        for _ in 0..<30 { swipes.append(input.trackpad(dx: 10, dy: 1, phase: .moved)) }
        XCTAssertEqual(swipes.compactMap { $0 }, [.back], "one swipe acts once")
        XCTAssertNil(input.trackpad(dx: 5, dy: 40, phase: .coasting))
        XCTAssertTrue(play(&input, from: 0, for: 300).isEmpty)

        _ = input.trackpad(dx: 0, dy: -1, phase: .began)
        for _ in 0..<8 { XCTAssertNil(input.trackpad(dx: 12, dy: -6, phase: .moved)) }
        XCTAssertGreaterThan(distance(play(&input, from: 400, for: 600)), 0, "a gesture that starts vertical keeps turning")
    }

    func testMouseNotchMovesOneRow() {
        var input = WheelInput()
        input.scroll(notches: 0.1) // slow notches arrive as fractions
        XCTAssertEqual(distance(play(&input, from: 0, for: 500)), -WheelInput.row)
        input.scroll(notches: -1)
        XCTAssertEqual(distance(play(&input, from: 500, for: 500)), WheelInput.row)
    }

    func testPressCancelsMotionFirst() {
        var input = WheelInput()
        input.scroll(points: -90, momentum: false)
        _ = play(&input, from: 0, for: 20)
        input.press(.select, at: 20)
        XCTAssertEqual(input.advance(to: 20).prefix(2), [.lift, .press(.select)])
        XCTAssertTrue(play(&input, from: 22, for: 300).isEmpty)
    }

    func testShortTapIsStretchedAndHoldLasts() {
        var input = WheelInput()
        input.press(.menu, at: 0)
        input.release(.menu, at: 1)
        XCTAssertEqual(input.advance(to: 2), [.press(.menu)])
        XCTAssertTrue(input.advance(to: 40).isEmpty)
        XCTAssertEqual(input.advance(to: 50), [.release(.menu)])
        input.press(.next, at: 100)
        XCTAssertEqual(play(&input, from: 100, for: 3000), [.press(.next)])
        input.release(.next, at: 3100)
        XCTAssertEqual(input.advance(to: 3100), [.release(.next)])
    }

    func testReleaseAllLetsGoOfEverything() {
        var input = WheelInput()
        input.press(.menu, at: 0)
        input.press(.select, at: 0)
        input.startTurning(.down, at: 0)
        _ = play(&input, from: 0, for: 600)
        input.releaseAll()
        let actions = input.advance(to: 600)
        XCTAssertEqual(actions, [.lift, .release(.menu), .release(.select)])
        XCTAssertEqual(input.pressed, [])
        XCTAssertTrue(play(&input, from: 602, for: 1000).isEmpty)
    }
}
