import CryptoKit
import XCTest

@testable import SendMyHealth

final class StorageTests: XCTestCase {
  let data = Data("abc".utf8)
  let folder = "https://s3.example.org:9000/bucket/prefix/"
  let date = Date(timeIntervalSince1970: 1_767_225_600)
  let id = UUID(uuidString: "00000000-0000-4000-8000-000000000001")!
  let password = "synthetic example passphrase"
  let key = Data(0..<32)

  func request(_ s: Storage, _ mode: CompressionMode = .plain) throws -> URLRequest {
    let base = try Destination(address: folder, storage: s).request(body: Data())
    return try s.prepare(data, base: base, compression: mode, date: date, id: id)
  }

  func testS3AgainstBotocore() throws {
    let s = Storage(kind: .s3, user: "EXAMPLE", secret: "sampleSecret", password: nil)
    let r = try request(s)
    XCTAssertEqual(r.httpMethod, "PUT")
    XCTAssertEqual(r.httpBody, data)
    XCTAssertEqual(
      r.value(forHTTPHeaderField: "Authorization"),
      "AWS4-HMAC-SHA256 Credential=EXAMPLE/20260101/us-east-1/s3/aws4_request, SignedHeaders=host;x-amz-content-sha256;x-amz-date, Signature=da02f0c5c3e518ff7df540d54bc6e004a29f25b9411c7259ec8b61c8c0e221da"
    )
    XCTAssertFalse(r.allowsCellularAccess)
  }

  func testWebDAVFormats() throws {
    let s = Storage(kind: .webDAV, user: "user", secret: "secret", password: nil)
    let r = try request(s, .gzip)
    XCTAssertEqual(r.httpMethod, "PUT")
    XCTAssertEqual(r.value(forHTTPHeaderField: "Authorization"), "Basic dXNlcjpzZWNyZXQ=")
    XCTAssertNil(r.value(forHTTPHeaderField: "Content-Encoding"))
    XCTAssertTrue(r.url!.path.hasSuffix(".json.gz"))
    XCTAssertEqual(r.httpBody?.prefix(2), Data([31, 139]))
  }

  func testProtectedFormats() throws {
    var s = Storage(kind: .webDAV, user: "user", secret: "test", password: password)
    let zip = try request(s)
    XCTAssertEqual(zip.url?.pathExtension, "zip")
    XCTAssertEqual(zip.httpBody?.prefix(4), Data([80, 75, 3, 4]))
    s.recoveryKey = key.base64EncodedString()
    let both = try request(s)
    let sealed = try XCTUnwrap(both.httpBody)
    XCTAssertTrue(both.url!.path.hasSuffix(".zip.smh"))
    XCTAssertNotEqual(sealed, try request(s).httpBody)
    let box = try AES.GCM.SealedBox(combined: sealed.dropFirst(4))
    let clear = try AES.GCM.open(box, using: SymmetricKey(data: key), authenticating: Storage.magic)
    XCTAssertEqual(clear.prefix(4), Data([80, 75, 3, 4]))
    XCTAssertThrowsError(
      try AES.GCM.open(box, using: SymmetricKey(size: .bits256), authenticating: Storage.magic))
    s.password = nil
    let file = try request(s)
    XCTAssertTrue(file.url!.path.hasSuffix(".json.smh"))
    XCTAssertEqual(
      try AES.GCM.open(
        AES.GCM.SealedBox(combined: file.httpBody!.dropFirst(4)), using: SymmetricKey(data: key),
        authenticating: Storage.magic), data)
    #if targetEnvironment(simulator)
      if ProcessInfo.processInfo.environment["SMH_INTEROP"] == "1" {
        try sealed.write(to: URL.documentsDirectory.appendingPathComponent("synthetic.zip.smh"))
      }
    #endif
  }

  func testInvalidSettingsFailClosed() {
    var s = Storage(kind: .s3, user: "EXAMPLE", secret: "test", password: "short")
    XCTAssertThrowsError(try request(s))
    s.password = nil
    s.recoveryKey = "broken"
    XCTAssertThrowsError(try request(s))
    s.recoveryKey = nil
    for path in [
      "http://bucket.test", "https://bucket.test/path?token=x", "https://user:pass@bucket.test",
      "https://bucket.test/../",
    ] {
      XCTAssertThrowsError(try Destination(address: path, storage: s).request(body: Data()))
    }
  }

  func testSessionProtection() throws {
    let preferences = ExportPreferences()
    XCTAssertFalse(preferences.requirePassword)
    preferences.contents = .csv
    preferences.requirePassword = true
    let entered = ShareOptions(password: password, confirmation: password)
    XCTAssertEqual(try entered.password(ifRequired: preferences.requirePassword), password)
    let shortcut = ShareOptions()
    XCTAssertEqual(preferences.workoutFormat, .csv)
    XCTAssertThrowsError(try shortcut.password(ifRequired: preferences.requirePassword))
    preferences.contents = .both
    XCTAssertEqual(preferences.workoutFormat, .json)
    XCTAssertNil(try entered.password(ifRequired: false))
  }

  func testManualZIP() throws {
    var options = ShareOptions(password: password)
    XCTAssertFalse(options.ready)
    options.confirmation = password
    XCTAssertTrue(options.ready)
    let source = try ShareFile(ext: "csv")
    try data.write(to: source.url)
    let protected = try Storage.archive([source], password: password)
    let bytes = try withExtendedLifetime(protected) { try Data(contentsOf: protected.url) }
    XCTAssertEqual(bytes.prefix(4), Data([80, 75, 3, 4]))
    #if targetEnvironment(simulator)
      if ProcessInfo.processInfo.environment["SMH_INTEROP"] == "1" {
        try bytes.write(to: URL.documentsDirectory.appendingPathComponent("synthetic-manual.zip"))
      }
    #endif
  }

  func testCombinedExport() throws {
    let files = try ExportFiles(.both)
    for name in ["heart_rate", "dietary_energy"] {
      try files.append(
        Page(metrics: [
          Series(name: name, units: "count", data: [Reading(date: date, qty: 1, source: "Example")])
        ]))
    }
    try files.finish()
    XCTAssertEqual(files.json?.packets.count, 2)
    let members = [try XCTUnwrap(files.json), try XCTUnwrap(files.csv)]
    let rows = try JSONSerialization.jsonObject(with: Data(contentsOf: members[0].url)) as? [Any]
    XCTAssertEqual(rows?.count, 2)
    for pass in [nil, password] {
      let zip = try Storage.archive(members, password: pass)
      let bytes = try withExtendedLifetime(zip) { try Data(contentsOf: zip.url) }
      XCTAssertEqual(bytes[6] & 1, pass == nil ? 0 : 1)
      #if targetEnvironment(simulator)
        if ProcessInfo.processInfo.environment["SMH_INTEROP"] == "1" {
          try bytes.write(
            to: URL.documentsDirectory.appendingPathComponent(
              pass == nil ? "synthetic-both.zip" : "synthetic-both-aes.zip"))
        }
      #endif
    }
  }

  func testIntervals() {
    XCTAssertTrue(SyncFrequency.daily.due(after: nil, now: date))
    XCTAssertFalse(SyncFrequency.daily.due(after: date, now: date.addingTimeInterval(86399)))
    XCTAssertTrue(SyncFrequency.daily.due(after: date, now: date.addingTimeInterval(86400)))
    XCTAssertTrue(SyncFrequency.changes.due(after: date, now: date))
    XCTAssertFalse(SyncFrequency.weekly.due(after: date, now: date))
  }
}

extension StorageTests {
  func testPendingStorageSurvivesRestart() throws {
    for kind in [StorageKind.s3, .webDAV] {
      let storage = Storage(kind: kind, user: "sample", secret: "secret", password: password)
      let destination = Destination(address: folder, storage: storage)
      let packets = [Packet(data: data, records: 3), Packet(data: data, records: 4)]
      var batch = try StorageBatch.stage(
        packets, destination: destination, anchors: ["a": data], routes: nil)
      defer { batch.remove() }
      XCTAssertNotEqual(batch.objects[0].name, batch.objects[1].name)
      batch.next = 1
      let original = Transfer(acknowledged: 3, batch: batch)
      let loaded = try JSONDecoder().decode(Transfer.self, from: JSONEncoder().encode(original))
      let restored = try XCTUnwrap(loaded.batch)
      XCTAssertEqual(restored.next, 1)
      XCTAssertEqual(restored.anchors["a"], data)
      let object = restored.objects[restored.next]
      let bytes = try Data(contentsOf: restored.directory.appending(path: object.name))
      let base = try destination.request(body: Data())
      let first = try storage.uploadRequest(base: base, name: object.name, body: bytes, date: date)
      let second = try storage.uploadRequest(
        base: base, name: object.name, body: bytes, date: date.addingTimeInterval(90000))
      XCTAssertEqual(first.url, second.url)
      XCTAssertEqual(first.httpBody, second.httpBody)
      if kind == .s3 {
        XCTAssertNotEqual(
          first.value(forHTTPHeaderField: "Authorization"),
          second.value(forHTTPHeaderField: "Authorization"))
      }
    }
  }
}
