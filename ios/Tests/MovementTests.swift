import XCTest

@testable import SendMyHealth

final class MovementTests: XCTestCase {
  let t = Date(timeIntervalSince1970: 0)
  func point(_ seconds: Double, _ speed: Double?, segment: Int = 0, lon: Double = 0) -> Fix {
    Fix(t: t.addingTimeInterval(seconds), lat: 0, lon: lon, segment: segment, speed: speed)
  }

  func testWeightedSpeedAndMovingTime() throws {
    let points = [point(0, 0), point(10, 2), point(15, 0), point(20, 0.2), point(25, 8)]
    let result = try XCTUnwrap(Movement.calculate(points))
    XCTAssertEqual(result.top, 8)
    XCTAssertEqual(result.average, 4)
    XCTAssertEqual(result.movingSeconds, 15)
    let json = try JSONEncoder().encode(points)
    XCTAssertFalse(String(decoding: json, as: UTF8.self).contains("speed"))
  }
  func testPausesAndGaps() throws {
    let track = [
      point(0, 0), point(10, 4), point(12, 25), point(100, 22), point(110, 7, segment: 1),
      point(111, 125, segment: 1),
    ]
    let result = try XCTUnwrap(
      Movement.calculate(
        track, pauses: [DateInterval(start: t.addingTimeInterval(10), duration: 2)]))
    XCTAssertEqual(result.top, 4)
    XCTAssertEqual(result.average, 4)
    XCTAssertEqual(result.movingSeconds, 10)
    XCTAssertNil(Movement.calculate([point(0, 1), point(0, 2)]))
    XCTAssertNil(Movement.calculate([]))
  }
  func testDistanceFallback() throws {
    let result = try XCTUnwrap(Movement.calculate([point(0, nil), point(10, nil, lon: 0.001)]))
    XCTAssertEqual(try XCTUnwrap(result.average), 11.13, accuracy: 0.05)
    XCTAssertEqual(result.movingSeconds, 10)
    let stopped = try XCTUnwrap(Movement.calculate([point(0, nil), point(10, nil)]))
    XCTAssertEqual(stopped.movingSeconds, 0)
    XCTAssertNil(stopped.average)
  }
}
