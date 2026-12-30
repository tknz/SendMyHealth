import CoreImage
import CryptoKit
import XCTest

@testable import SendMyHealth

final class ProvisioningTests: XCTestCase {
  private let key = P256.Signing.PrivateKey()
  private var keys: [String: String] {
    ["local": key.publicKey.derRepresentation.base64EncodedString()]
  }
  private let target = "https://localhost:41364/mtls"
  private let code = Data(SHA256.hash(data: Data(UUID().uuidString.utf8))).url64
  private var basic: [String: Any] { ["schema": ServerInvite.schema, "url": target] }
  private func json(_ value: [String: Any]) throws -> String {
    String(decoding: try JSONSerialization.data(withJSONObject: value), as: UTF8.self)
  }
  private func sign(_ changes: [String: Any] = [:]) throws -> [String: Any] {
    let now = Int(Date().timeIntervalSince1970)
    let header = Data(#"{"alg":"ES256","typ":"smh-pair+jwt","kid":"local"}"#.utf8).url64
    var claims: [String: Any] = [
      "aud": "nz.kapo.sendmyhealth", "url": target, "groups": ["nutrition", "sleep"],
      "codeHash": Data(SHA256.hash(data: Data(code.utf8))).url64, "iat": now, "exp": now + 180,
    ]
    claims.merge(changes) { _, value in value }
    let input = header + "." + (try JSONSerialization.data(withJSONObject: claims)).url64
    var qr = basic
    qr["code"] = code
    qr["proof"] = input + "." + (try key.signature(for: Data(input.utf8))).rawRepresentation.url64
    return qr
  }

  func testDirect() async throws {
    var qr = basic
    qr["bearer"] = "sample"
    qr["headers"] = ["CF-Access-Client-Id": "example", "CF-Access-Client-Secret": "example"]
    let invite = try ServerInvite(json(qr))
    XCTAssertFalse(invite.requiresExchange)
    XCTAssertFalse(invite.signed)
    let item = try await invite.accept().server
    XCTAssertTrue(item.groups.isEmpty)
    XCTAssertFalse(item.automatic || item.gps)
    let request = try item.request(body: Data())
    XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer sample")
    XCTAssertEqual(request.value(forHTTPHeaderField: "CF-Access-Client-Id"), "example")
  }
  func testUnsafeQR() throws {
    let invalid: [[String: Any]] = [
      ["groups": ["weight"]], ["automatic": true], ["gps": true], ["pkcs12": "AA=="],
      ["headers": ["X-A": "a", "x-a": "b"]], ["headers": ["Host": "alt"]], ["bearer": "abc\r\nx:y"],
      ["code": code, "headers": ["X-Test": "a"]], ["proof": "bad"], ["code": "a"], ["schema": "v9"],
    ]
    for extra in invalid {
      XCTAssertThrowsError(try ServerInvite(json(basic.merging(extra) { _, v in v })))
    }
    for url in [
      "http://example.org", "https://good.org@evil.org", "https://a/?b", "https://a/#b",
      "https://example.org/\u{202E}evil", "https://a/../test", "https://a/%20",
    ] {
      XCTAssertThrowsError(try ServerInvite(json(["url": url, "schema": ServerInvite.schema])))
    }
  }
  func testSignature() throws {
    var qr = try sign()
    XCTAssertThrowsError(try ServerInvite(json(qr), keys: [:]))
    let invite = try ServerInvite(json(qr), keys: keys)
    XCTAssertTrue(invite.signed)
    XCTAssertEqual(invite.suggested, [.nutrition, .sleep])
    qr["url"] = target + "/another"
    XCTAssertThrowsError(try ServerInvite(json(qr), keys: keys))
    qr["url"] = target
    qr["code"] = String(repeating: "B", count: 43)
    XCTAssertThrowsError(try ServerInvite(json(qr), keys: keys))
    qr["code"] = code
    qr["proof"] = String((qr["proof"] as! String).dropLast(3)) + "xyz"
    XCTAssertThrowsError(try ServerInvite(json(qr), keys: keys))
    for change: [String: Any] in [
      ["aud": "other"], ["exp": 0], ["exp": Int(Date().timeIntervalSince1970) + 900],
      ["groups": ["gps"]], ["groups": ["weight", "weight"]],
    ] {
      XCTAssertThrowsError(try ServerInvite(json(sign(change)), keys: keys))
    }
  }
  func testImage() throws {
    let qr = try XCTUnwrap(CIFilter(name: "CIQRCodeGenerator"))
    qr.setValue(Data(try json(basic).utf8), forKey: "inputMessage")
    let image = try XCTUnwrap(qr.outputImage)
    let quiet = CIImage(color: .white).cropped(to: image.extent.insetBy(dx: -4, dy: -4))
    let scaled = image.composited(over: quiet).transformed(by: CGAffineTransform(scaleX: 8, y: 8))
    let data = try XCTUnwrap(
      CIContext().pngRepresentation(
        of: scaled, format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB()))
    let item = try ServerInvite(PairServer.decode(data))
    XCTAssertEqual(item.address, target)
    XCTAssertFalse(item.signed)
  }
  #if targetEnvironment(simulator)
    func testExchangeAndClientIdentity() async throws {
      try XCTSkipUnless(
        FileManager.default.fileExists(
          atPath: URL.documentsDirectory.appendingPathComponent("setup.png").path))
      let invite = try ServerInvite(json(sign()), keys: keys)
      let setup = try await invite.accept()
      XCTAssertEqual(setup.server.groups, [.nutrition, .sleep])
      XCTAssertFalse(setup.server.automatic || setup.server.gps)
      XCTAssertEqual(setup.server.address, target)
      let id = try ImportedID(data: XCTUnwrap(setup.identity), password: "fixture")
      var server = setup.server
      server.client = id.info
      let status = try await server.send(Page(test: true).json(), staged: id)
      XCTAssertEqual(status, 204)
      do {
        _ = try await invite.accept()
        XCTFail("Reused code")
      } catch {}
    }
    func testRefuseServerOverrides() async throws {
      try XCTSkipUnless(
        FileManager.default.fileExists(
          atPath: URL.documentsDirectory.appendingPathComponent("setup.png").path))
      for path in ["redirect", "switch", "inject"] {
        var qr = basic
        qr["url"] = "https://localhost:41362/" + path
        qr["code"] = Data(SHA256.hash(data: Data(UUID().uuidString.utf8))).url64
        let invite = try ServerInvite(json(qr))
        do {
          _ = try await invite.accept()
          XCTFail("Unexpected exchange success")
        } catch {}
      }
    }
  #endif
}
