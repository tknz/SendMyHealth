import HealthKit
import XCTest

@testable import SendMyHealth

final class ExportTests: XCTestCase {
  let demo = Session.exampleRide
  func testFiveLocalDates() {
    let range = IntervalChoice(days: 5)
    let calendar = Calendar.current
    XCTAssertEqual(calendar.dateComponents([.day], from: range.start, to: range.until).day, 5)
    XCTAssertEqual(calendar.startOfDay(for: range.end), calendar.startOfDay(for: .now))
  }

  func testMapSplitsAtPausesAndSegments() {
    let t = Date()
    let fixes = [0, 5, 180, 185, 190].map { seconds in
      Fix(
        t: t.addingTimeInterval(Double(seconds)), lat: 40, lon: Double(seconds) / 100,
        segment: seconds < 190 ? 0 : 1)
    }
    let lines = RouteMap.segments(fixes)
    XCTAssertEqual(lines.map(\.count), [2, 2, 1])
    XCTAssertEqual(lines[1].first?.longitude, 1.8)
  }

  func testPrivacy() throws {
    let p = demo.reviewed(gps: false, heartSource: nil, sensors: false, distance: nil)
    XCTAssertTrue(p.metrics.isEmpty)
    XCTAssertEqual(p.points, 0)
    let body = String(decoding: try p.json(), as: UTF8.self)
    for key in [
      "\"route\"", "heart_rate", "avgHr", "maxHr", "latitude", "Apple Watch", "distanceKm",
    ] {
      XCTAssertFalse(body.contains(key))
    }
    XCTAssertThrowsError(try Format.gpx.encode(p))
    XCTAssertFalse(p.csv().contains(#""route","#))
    XCTAssertFalse(p.csv().contains(#""heart_rate","#))
    for type in [Format.tcx, .csv] {
      let text = String(decoding: try type.encode(p), as: UTF8.self)
      XCTAssertFalse(text.contains("HeartRateBpm"))
      XCTAssertFalse(text.contains("LatitudeDegrees"))
    }
  }
  func testCSVSegmentsAndTCXPreference() throws {
    var page = demo.reviewed(gps: true, heartSource: "Apple Watch", sensors: false, distance: nil)
    page.workouts[0].route?[0].segment = 3
    let csv = page.csv()
    let lines = csv.components(separatedBy: "\r\n")
    XCTAssertTrue(lines[0].hasSuffix(",segment_v2"))
    XCTAssertTrue(lines[2].hasPrefix(#""route","#))
    XCTAssertTrue(lines[2].hasSuffix(#","3""#))
    XCTAssertTrue(lines[2].contains(String(demo.track[0].lat)))
    XCTAssertTrue(csv.contains(#""heart_rate","#))
    let t = demo.activity.start
    page.metrics[0].data = [
      Reading(date: t, qty: 111, source: "A"),
      Reading(date: t, qty: 122, source: "B", linked: true),
    ]
    for _ in 0..<2 {
      XCTAssertTrue(
        String(decoding: try Format.tcx.encode(page), as: UTF8.self).contains("<Value>122</Value>"))
      page.metrics[0].data.reverse()
    }
  }

  func testConflictingDistances() {
    for sport in [
      HKWorkoutActivityType.downhillSkiing, .cycling, .skatingSports, .rowing, .paddleSports,
      .crossCountrySkiing,
    ] {
      guard let key = Sport.distance(sport)?.rawValue else { continue }
      var w = demo.activity
      w.distances = [HKQuantityTypeIdentifier.distanceWalkingRunning.rawValue: 674]
      w.prefer(key)
      XCTAssertNil(w.distanceKm)
      w.distances[key] = 10950
      w.prefer(key)
      XCTAssertEqual(w.distanceKm, 10.95)
      XCTAssertEqual(w.distances.count, 2)
    }
  }
  func testAllUnits() throws {
    XCTAssertEqual(Set(Group.nutrition.fields.map(\.name)).count, 39)
    for field in Group.allCases.flatMap(\.fields) {
      if let type = field.type as? HKQuantityType {
        XCTAssertTrue(type.is(compatibleWith: field.unit), field.name)
      }
    }
  }
  func testMatchedHeartRatePrefersLinkedSourceWithinWorkout() {
    var session = demo
    XCTAssertEqual(session.preferredHeartSource, "Apple Watch")
    var linked = Reading(date: demo.activity.start, qty: 110, source: "Strap", linked: true)
    session.series[0].data.append(linked)
    XCTAssertEqual(session.preferredHeartSource, "Strap")
    linked = Reading(
      date: demo.activity.end.addingTimeInterval(1), qty: 99, source: "Other", linked: true)
    session.series[0].data = [linked]
    XCTAssertNil(session.preferredHeartSource)
    XCTAssertTrue(session.pulses.isEmpty)
  }

  func testSourceAndTime() throws {
    var session = demo
    session.series[0].data.append(Reading(date: demo.activity.start, qty: 123, source: "Other"))
    session.series[0].data.append(
      Reading(date: demo.activity.end.addingTimeInterval(1), qty: 234, source: "Apple Watch"))
    let p = session.reviewed(
      gps: true, heartSource: "Apple Watch", sensors: false, distance: session.activity.distanceType
    )
    XCTAssertEqual(p.metrics[0].data.count, demo.pulses.count)
    XCTAssertEqual(p.workouts.first?.distanceKm, 24.8)
    let roundTrip = try TrackXML.read(Format.tcx.encode(p))
    XCTAssertEqual(roundTrip.track.count, demo.track.count)
    XCTAssertEqual(roundTrip.pulses.count, demo.pulses.count)
    XCTAssertEqual(roundTrip.track.first?.t, demo.track.first?.t)
    XCTAssertEqual(roundTrip.activity.distanceKm, 24.8)
    let gpx = try TrackXML.read(Format.gpx.encode(p))
    XCTAssertTrue(gpx.pulses.isEmpty)
    XCTAssertEqual(gpx.track.count, demo.track.count)
    XCTAssertThrowsError(try TrackXML.read(Data("<gpx><trkpt lat='1' lon='2'/></gpx>".utf8)))
  }
  func testRepeatedFileImport() throws {
    let p = demo.reviewed(
      gps: true, heartSource: "Apple Watch", sensors: false, distance: demo.activity.distanceType)
    let data = try Format.tcx.encode(p)
    let first = try TrackXML.read(data)
    let second = try TrackXML.read(data)
    XCTAssertEqual(first.activity.id, second.activity.id)
    XCTAssertEqual(first.pulses.map(\.id), second.pulses.map(\.id))
    XCTAssertEqual(Set(first.pulses.map(\.id)).count, first.pulses.count)
  }

  func testPacketLimit() throws {
    let p = demo.reviewed(gps: false, heartSource: "Apple Watch", sensors: false, distance: nil)
    let packets = try p.packets(limit: 10000)
    var n = 0
    XCTAssertGreaterThan(packets.count, 1)
    XCTAssertEqual(packets.reduce(0) { $0 + $1.records }, p.count)
    for packet in packets {
      let data = packet.data
      XCTAssertLessThanOrEqual(data.count, 10000)
      let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
      let metrics = try XCTUnwrap(root["metrics"] as? [[String: Any]])
      let readings = metrics.reduce(0) { $0 + (($1["data"] as? [Any])?.count ?? 0) }
      XCTAssertEqual(packet.records, readings + ((root["workouts"] as? [Any])?.count ?? 0))
      n += readings
    }
    XCTAssertEqual(n, demo.pulses.count)
    XCTAssertThrowsError(try Page(workouts: [demo.activity]).packets(limit: 50))
  }
  func testHTTPS() throws {
    var item = Destination()
    for url in [
      "http://localhost", "http://example.org", "https://user:pw@example.org",
      "https://example.org?token=x", "ftp://example.org", "https://",
    ] {
      item.address = url
      XCTAssertThrowsError(try item.request(body: Data()))
    }
    item.address = "https://example.org/v1/apple-health"
    item.bearer = "fake"
    item.headers = [Header(name: "CF-Access-Client-Id", value: "example")]
    let r = try item.request(body: Data())
    XCTAssertEqual(r.value(forHTTPHeaderField: "Authorization"), "Bearer fake")
    for header in [
      Header(name: "Host", value: "x"), Header(name: "X-Token", value: "foo\r\nbar"),
      Header(name: "Authorization", value: "x"),
    ] {
      item.headers = [header]
      XCTAssertThrowsError(try item.request(body: Data()))
    }
  }
}

extension Session {
  static let exampleRide: Session = {
    let start = Date(timeIntervalSince1970: 1_774_695_600)
    let duration = 4020.0
    var bike = Activity(
      type: "Cycling", start: start, end: start.addingTimeInterval(duration),
      source: "Bike computer", durationMin: 67,
      distances: ["HKQuantityTypeIdentifierDistanceCycling": 24800])
    bike.select(bike.distances.keys.first)
    var hr = [Reading]()
    var track = [Fix]()
    for i in 0...804 {
      let t = Double(i) / 804 * 2 * Double.pi
      let date = start.addingTimeInterval(Double(i) * 5)
      let radius = 1 + sin(3 * t) * 0.21 + cos(7 * t) * 0.09 + sin(t * 19) * 0.027
      track.append(
        Fix(
          t: date, lat: -42 + 0.021 * radius * sin(t) + 0.012 * cos(t),
          lon: 171 + 0.044 * radius * cos(t), alt: 200 + 60 * sin(t * 3)))
      if !(350...385).contains(i) {
        let pulse = 137 + 13 * sin(t * 4.5) + 6 * cos(11 * t) + 4 * sin(53 * t) - 42 * exp(-t * 3)
        hr.append(Reading(date: date, qty: pulse.rounded(), source: "Apple Watch", linked: false))
      }
    }
    return Session(
      activity: bike, track: track,
      series: [Series(name: "heart_rate", units: "count/min", data: hr)])
  }()
}
