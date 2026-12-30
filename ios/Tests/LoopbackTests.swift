#if targetEnvironment(simulator)
  import SwiftUI
  import XCTest
  @testable import SendMyHealth

  final class LoopbackTests: XCTestCase {
    let folder = URL.documentsDirectory
    func testFIT() throws {
      let path = folder.appendingPathComponent("activity.fit")
      try XCTSkipUnless(
        FileManager.default.fileExists(atPath: path.path), "Requires a local FIT test activity.")
      let file = try TrackFile.load(path)
      XCTAssertFalse(file.pulses.isEmpty)
    }
    @MainActor func testPartialAcknowledgement() async throws {
      try XCTSkipUnless(
        UIDevice.current.name == "SendMyHealth-ProgressTests"
          && FileManager.default.fileExists(
            atPath: folder.appendingPathComponent("client.p12").path)
      )
      let delivery = Delivery()
      delivery.load()
      try XCTSkipUnless(delivery.history.isEmpty)
      defer { delivery.clear() }
      let draft = Destination(address: "https://localhost:41362/receive")
      try delivery.save(draft)
      let server = try XCTUnwrap(delivery.destinations.first { $0.id == draft.id })
      defer { try? delivery.save(server, remove: true) }
      let body = try Page(test: true).json()
      do {
        try await delivery.sendOnce(server, total: 9, batches: [4, 5]) { n in
          if n == 5 {
            XCTAssertEqual(delivery.jobs[server.id]?.acknowledged, 4)
            throw Issue.invalidFile
          }
          XCTAssertEqual(delivery.jobs[server.id]?.acknowledged, 0)
          return Packet(data: body, records: n)
        }
        XCTFail("An interrupted upload should fail")
      } catch {
        XCTAssertTrue(
          delivery.history.first?.detail.hasPrefix("4 of 9 records sent") == true)
        XCTAssertEqual(delivery.history.first?.failed, true)
        XCTAssertNil(delivery.jobs[server.id])
      }
      do {
        try await delivery.sendOnce(server, total: 9, batches: [4, 5]) { n in
          if n == 5 { throw CancellationError() }
          return Packet(data: body, records: n)
        }
        XCTFail("Expected cancellation")
      } catch is CancellationError {
        XCTAssertEqual(delivery.history.first?.stopped, true)
        XCTAssertEqual(delivery.history.first?.failed, false)
        XCTAssertTrue(delivery.history.first?.detail.contains("4 of 9") == true)
      }
    }

    @MainActor func testWorkoutReview() async throws {
      try await captureWorkout(.exampleRide, name: "WorkoutReview")
      var indoor = Session.exampleRide
      indoor.track = []
      try await captureWorkout(indoor, name: "WorkoutHeartRate")
    }

    @MainActor private func captureWorkout(_ session: Session, name: String) async throws {
      let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
      let window = UIWindow(windowScene: scene)
      let preferences = ExportPreferences()
      preferences.contents = .csv
      let controller = UIHostingController(
        rootView:
          NavigationStack { Review(session: session) }
          .environmentObject(Delivery()).environmentObject(preferences))
      window.rootViewController = controller
      window.makeKeyAndVisible()
      defer { window.isHidden = true }
      try await Task.sleep(for: .seconds(1))
      let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
        XCTAssertTrue(window.drawHierarchy(in: window.bounds, afterScreenUpdates: true))
      }
      let shot = XCTAttachment(image: image)
      shot.name = name
      shot.lifetime = .keepAlways
      add(shot)
    }

    @MainActor func testMapPreview() async throws {
      try XCTSkipUnless(UIDevice.current.name == "SendMyHealth-ProgressTests")
      let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
      let window = UIWindow(windowScene: scene)
      let track = [
        (-41.2902, 174.7790), (-41.2872, 174.7791), (-41.2843, 174.7787), (-41.2811, 174.7798),
        (-41.2798, 174.7802),
      ]
      let points = track.map { Fix(t: .now, lat: $0.0, lon: $0.1) }
      window.rootViewController = UIHostingController(
        rootView:
          VStack(spacing: 25) {
            RouteMap(points: points).frame(height: 220)
            RouteMap(points: points, thumbnail: true).frame(width: 124, height: 94)
            TransferProgress(progress: Transfer(total: 5000, acknowledged: 4))
          }.padding())
      window.makeKeyAndVisible()
      defer { window.isHidden = true }
      try await Task.sleep(for: .seconds(12))
      let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
        window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
      }
      let shot = XCTAttachment(image: image)
      shot.name = "MapPreview"
      shot.lifetime = .keepAlways
      add(shot)
    }
    func testMutualTLS() async throws {
      let file = folder.appendingPathComponent("client.p12")
      try XCTSkipUnless(
        FileManager.default.fileExists(atPath: file.path), "Requires disposable TLS fixtures.")
      let bytes = try Data(contentsOf: file)
      XCTAssertThrowsError(try ImportedID(data: bytes, password: "wrong"))
      let stage = try ImportedID(data: bytes, password: "fixture")
      try stage.save()
      defer { stage.info.remove() }
      var d = Destination(address: "https://localhost:41361/receive")
      let body = try Page(test: true).json()
      do {
        _ = try await d.send(body)
        XCTFail("Server requires an identity")
      } catch {}
      d.client = stage.info
      let code = try await d.send(body)
      XCTAssertEqual(code, 204)
      stage.info.remove()
      XCTAssertThrowsError(try stage.info.find())
    }
    func testTrustAndRedirects() async throws {
      try XCTSkipUnless(
        FileManager.default.fileExists(atPath: folder.appendingPathComponent("client.p12").path),
        "Requires disposable TLS fixtures.")
      var d = Destination(address: "https://localhost:41362/redirect")
      let body = try Page(test: true).json()
      do {
        _ = try await d.send(body)
        XCTFail("Followed redirect")
      } catch Issue.status(307) {}
      for endpoint in ["https://localhost:41363/receive", "https://127.0.0.1:41362/receive"] {
        d.address = endpoint
        do {
          _ = try await d.send(body)
          XCTFail("Accepted invalid server")
        } catch let e as URLError {
          XCTAssertTrue(
            [
              .serverCertificateUntrusted, .serverCertificateHasUnknownRoot,
              .secureConnectionFailed,
            ].contains(e.code), e.localizedDescription)
        }
      }
    }
  }
#endif

#if targetEnvironment(simulator)
  extension LoopbackTests {
    func testFileBackedUpload() async throws {
      try XCTSkipUnless(
        FileManager.default.fileExists(atPath: folder.appendingPathComponent("client.p12").path))
      let storage = Storage(kind: .webDAV, user: "fixture", secret: "sample", password: nil)
      let destination = Destination(
        address: "https://localhost:41362/batch/", storage: storage, format: .plain)
      let packet = Packet(data: Data(repeating: 120, count: 1_048_576), records: 1)
      let batch = try StorageBatch.stage(
        [packet], destination: destination, anchors: [:], routes: nil)
      defer { batch.remove() }
      let sent = try await Upload(destination).send(batch.objects[0], from: batch.directory)
      XCTAssertEqual(sent, Int64(packet.data.count))
    }
  }
#endif
