import XCTest

final class ClickCounterTests: XCTestCase {
    func testOnlyQuickClicksInPlaceCount() {
        var c = ClickCounter(interval: 0.25)
        c.press(.left, at: .zero, time: 0); XCTAssertEqual(c.current, 1)
        c.press(.left, at: .zero, time: 0.2); XCTAssertEqual(c.current, 2)
        c.press(.left, at: .zero, time: 0.5); XCTAssertEqual(c.current, 1)
        c.press(.left, at: CGPoint(x: 20, y: 0), time: 0.6); XCTAssertEqual(c.current, 1)
        c.press(.right, at: CGPoint(x: 20, y: 0), time: 0.7); XCTAssertEqual(c.current, 1)
    }
}
