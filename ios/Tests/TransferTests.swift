import XCTest
import zlib

@testable import SendMyHealth

final class TransferTests: XCTestCase {
  func testLegacyConfiguration() throws {
    let data = Data(
      #"[{"id":"00000000-0000-4000-8000-000000000001","address":"https://example.org","headers":[],"bearer":"","groups":["Sleep"],"gps":true,"since":123,"automatic":false}]"#
        .utf8)
    let state = try Configuration.decode(data)
    let item = try XCTUnwrap(state.destinations.first)
    XCTAssertTrue(item.gps)
    XCTAssertNil(item.strictReceipts)
    XCTAssertEqual(
      item.anchorKey(Group.sleep.fields[0]), item.id.uuidString + Group.sleep.fields[0].name)
    XCTAssertThrowsError(try Configuration.decode(Data("{}".utf8)))
  }

  func testCommitFailureAndAnchorRevisions() throws {
    var draft = Destination(address: "https://example.org", groups: [.sessions, .sleep], gps: true)
    let before = draft
    let session = Group.sessions.fields[0]
    let sleep = Group.sleep.fields[0]
    var config = Configuration(
      destinations: [draft], checkpoints: [draft.id: Transfer(acknowledged: 9, isPaused: true)])
    draft.gps = false
    draft.automatic = true
    XCTAssertThrowsError(
      try config.update(
        draft, remove: false, commit: { _ in throw Issue.credentials }, discard: { _ in XCTFail() })
    )
    XCTAssertFalse(config.destinations[0].automatic)
    XCTAssertEqual(config.checkpoints[draft.id]?.acknowledged, 9)
    var persisted = Data()
    try config.update(
      draft, remove: false, commit: { persisted = try JSONEncoder().encode($0) }, discard: { _ in })
    let reloaded = try JSONDecoder().decode(Configuration.self, from: persisted)
    let after = reloaded.destinations[0]
    XCTAssertNotEqual(after.anchorKey(session), before.anchorKey(session))
    XCTAssertEqual(after.anchorKey(sleep), before.anchorKey(sleep))
    XCTAssertEqual(reloaded.checkpoints[draft.id]?.acknowledged, 0)
    XCTAssertEqual(reloaded.checkpoints[draft.id]?.isPaused, true)
    XCTAssertThrowsError(
      try config.update(
        after, remove: true, commit: { _ in throw Issue.credentials }, discard: { _ in XCTFail() }))
    XCTAssertEqual(config.destinations.count, 1)
    try config.update(after, remove: true, commit: { _ in }, discard: { _ in })
    XCTAssertTrue(config.destinations.isEmpty)
    XCTAssertTrue(config.checkpoints.isEmpty)
  }

  func testReceiptsAndPassphrases() {
    for status in [200, 201, 202, 204, 207, 400] {
      XCTAssertEqual(
        Upload.accepts(status, storage: false, strict: true, probe: false),
        [202, 204].contains(status))
      XCTAssertEqual(
        Upload.accepts(status, storage: false, strict: true, probe: true), status == 204)
      XCTAssertEqual(
        Upload.accepts(status, storage: true, strict: true, probe: false),
        [200, 201, 204].contains(status))
      XCTAssertEqual(
        Upload.accepts(status, storage: false, strict: false, probe: false), status < 300)
    }
    for password in [
      String(repeating: "a", count: 129), String(repeating: "界", count: 44), "short",
    ] {
      XCTAssertNotNil(
        ShareOptions(password: password, confirmation: password).validation)
    }
    let good = String(repeating: "a", count: 128)
    XCTAssertTrue(ShareOptions(password: good, confirmation: good).ready)
    XCTAssertFalse(ShareOptions(password: good, confirmation: "").ready)
  }

  func testRouteRecheck() {
    var item = Session.exampleRide.activity
    var waiting = PendingRoutes()
    waiting.record([item], now: item.end)
    XCTAssertTrue(waiting.ids.contains(item.id))
    item.route = Session.exampleRide.track
    waiting.record([item], now: item.end)
    XCTAssertTrue(waiting.ids.isEmpty)
    item.route = nil
    waiting.record([item], now: item.end.addingTimeInterval(8 * 86400))
    XCTAssertTrue(waiting.ids.isEmpty)
  }

  func testArchivePreflight() throws {
    for name in ["apple_health_export/export.xml", "unrelated.xml"] {
      let file = try Storage.archive(Data("<HealthData/>".utf8), name: name, password: nil)
      try withExtendedLifetime(file) {
        let input = try FileHandle(forReadingFrom: file.url)
        defer { try? input.close() }
        let length = Int64(try input.seekToEnd())
        if name.hasPrefix("apple_") {
          try AppleArchive.checkDirectory(input, size: length)
        } else {
          XCTAssertThrowsError(try AppleArchive.checkDirectory(input, size: length))
        }
      }
    }
  }

  func testDeletionOnlyPageDoesNotEndExport() async throws {
    var counts = [Int]()
    try await ExportFiles.collect(from: 0) { cursor in
      let batch = cursor == 1 ? Page(workouts: [Session.exampleRide.activity]) : Page()
      return (batch, cursor + 1, cursor < 2)
    } consume: {
      counts.append($0.count)
    }
    XCTAssertEqual(counts, [1])
  }

  func testWorkoutBatching() throws {
    for large in [false, true] {
      let files = try ExportFiles(.json)
      var item = Session.exampleRide.activity
      if large { item.route = Array(repeating: Session.exampleRide.track[0], count: 12001) }
      let n = large ? 1 : 100
      for _ in 0..<n {
        item.id = UUID()
        try files.append(Page(workouts: [item]))
      }
      try files.finish()
      let json = try XCTUnwrap(files.json)
      XCTAssertEqual(json.packets.count, 1)
      XCTAssertEqual(json.packets.first?.records, n)
      let payload = try XCTUnwrap(
        JSONSerialization.jsonObject(with: Data(contentsOf: json.url)) as? [[String: Any]])
      XCTAssertEqual((payload[0]["workouts"] as? [Any])?.count, n)
    }
  }

  func testPacketFormats() throws {
    let data = try Page(test: true).json()
    var request = try Destination(address: "https://example.org").request(body: data)
    for mode in [CompressionMode.gzip, .zip, .plain] {
      try mode.apply(data, to: &request)
      XCTAssertEqual(
        request.value(forHTTPHeaderField: "Content-Type"),
        mode == .zip ? "application/zip" : "application/json")
      XCTAssertEqual(
        request.value(forHTTPHeaderField: "Content-Encoding"), mode == .gzip ? "gzip" : nil)
      var body = try XCTUnwrap(request.httpBody)
      if mode == .plain {
        XCTAssertEqual(body, data)
        continue
      }
      if mode == .zip {
        func number(_ i: Int) -> UInt32 {
          body.withUnsafeBytes {
            UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: i, as: UInt32.self))
          }
        }
        XCTAssertEqual(number(0), 0x0403_4b50)
        XCTAssertEqual(number(body.count - 22), 0x0605_4b50)
        let central = Int(number(body.count - 6))
        XCTAssertEqual(central, 41 + Int(number(18)))
        XCTAssertEqual(number(central), 0x0201_4b50)
        XCTAssertEqual(
          String(decoding: body[central + 46..<central + 57], as: UTF8.self), "health.json")
        XCTAssertEqual(number(22), UInt32(data.count))
        let digest = data.withUnsafeBytes {
          crc32(0, $0.bindMemory(to: Bytef.self).baseAddress, uInt(data.count))
        }
        XCTAssertEqual(number(14), UInt32(digest))
        body = body.subdata(in: 41..<central)
      }
      var stream = z_stream()
      let status = inflateInit2_(
        &stream, mode == .gzip ? 31 : -15, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
      XCTAssertEqual(status, Z_OK)
      defer { inflateEnd(&stream) }
      var decoded = Data(count: data.count)
      body.withUnsafeMutableBytes { (input: UnsafeMutableRawBufferPointer) in
        decoded.withUnsafeMutableBytes { (output: UnsafeMutableRawBufferPointer) in
          stream.next_in = input.bindMemory(to: Bytef.self).baseAddress
          stream.avail_in = uInt(input.count)
          stream.next_out = output.bindMemory(to: Bytef.self).baseAddress
          stream.avail_out = uInt(output.count)
          XCTAssertEqual(inflate(&stream, Z_FINISH), Z_STREAM_END)
        }
      }
      XCTAssertEqual(decoded, data)
    }
  }

  func testExistingServerAndGroupOverrides() throws {
    var server = Destination(
      address: "https://example.org", groups: [.nutrition, .movement], gps: false)
    let encoded = try JSONEncoder().encode(server)
    server = try JSONDecoder().decode(Destination.self, from: encoded)
    XCTAssertEqual(server.compression, .plain)
    XCTAssertFalse(server.gps)
    let recent = server.since.addingTimeInterval(3600)
    server.groupStarts = [Group.nutrition.rawValue: recent]
    server.compression = .zip
    server = try JSONDecoder().decode(Destination.self, from: JSONEncoder().encode(server))
    XCTAssertEqual(server.compression, .zip)
    XCTAssertTrue(server.start(for: .nutrition) == recent)
    XCTAssertTrue(server.start(for: .movement) == server.since)
    for name in ["Content-Encoding", "X-Apple-Archive", "Content-Range"] {
      server.headers = [Header(name: name, value: "unexpected")]
      XCTAssertThrowsError(try server.request(body: Data()))
    }
  }

  func testCheckpointRoundTrip() throws {
    let id = UUID()
    let previous = Transfer(acknowledged: 4000, canPause: true, sentBytes: 67543, isPaused: true)
    let data = try JSONEncoder().encode([id: previous])
    let saved = try JSONDecoder().decode([UUID: Transfer].self, from: data)
    XCTAssertEqual(saved[id]?.acknowledged, 4000)
    XCTAssertEqual(saved[id]?.sentBytes, 67543)
    XCTAssertEqual(saved[id]?.isPaused, true)
    XCTAssertNil(saved[id]?.total)
  }

  func testArchiveResumePositions() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    let chunk = Int64(AppleArchive.chunk)
    let size = chunk * 2 + 27
    try Data(count: Int(size)).write(to: url)
    let file = try AppleArchive(url: url)
    XCTAssertEqual(try file.confirmedOffset("0", after: nil), 0)
    XCTAssertEqual(try file.confirmedOffset(String(chunk), after: nil), chunk)
    XCTAssertEqual(try file.confirmedOffset(String(size), after: 2 * chunk), size)
    XCTAssertEqual(try file.confirmedOffset(String(size), after: nil), size)
    XCTAssertThrowsError(try file.confirmedOffset(nil, after: nil))
    XCTAssertThrowsError(try file.confirmedOffset("1", after: nil))
    XCTAssertThrowsError(try file.confirmedOffset("0", after: chunk))
    XCTAssertThrowsError(try file.confirmedOffset(String(size), after: 0))
  }
}

extension TransferTests {
  @MainActor func testObserverAcknowledgementOnlyOnce() {
    let pending = ObserverCompletions()
    var calls = 0
    for _ in 0..<50 { pending.append { calls += 1 } }
    pending.finish()
    pending.finish()
    XCTAssertEqual(calls, 50)
  }

  func testFilteredObserverQueries() {
    var server = Destination(groups: [.sessions, .pulse, .nutrition])
    let changed: Set<String> = [Group.pulse.fields[0].type.identifier]
    XCTAssertEqual(server.fieldsToRead(changed).map { $0.field.name }, ["heart_rate"])
    server.frequency = .daily
    XCTAssertEqual(server.fieldsToRead(changed).count, server.syncFields.count)
    XCTAssertTrue(server.fieldsToRead(["other"]).isEmpty)
  }

  func testLargeRouteRoundTrip() throws {
    let points = Array(repeating: Session.exampleRide.track[0], count: 24_003)
    var item = Session.exampleRide.activity
    item.route = points
    let page = Page(workouts: [item, Session.exampleRide.activity])
    let bytes = try page.json()
    let json = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
    let workouts = try XCTUnwrap(json["workouts"] as? [[String: Any]])
    XCTAssertEqual(workouts.count, 2)
    XCTAssertEqual((workouts[0]["route"] as? [Any])?.count, points.count)
    XCTAssertNil(workouts[1]["route"])
    XCTAssertLessThanOrEqual(points.count / Health.previewStride(points.count) + 1, 512)
    for mode in [CompressionMode.zip, .gzip] {
      var request = URLRequest(url: URL(string: "https://example.org")!)
      try mode.apply(bytes, to: &request)
      XCTAssertLessThan(try XCTUnwrap(request.httpBody).count, bytes.count)
    }
  }
}
