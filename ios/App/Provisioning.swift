import Foundation

struct ServerInvite {
  static let schema = "sendmyhealth/pair/v1"
  static let invalid = Issue.failure("Invalid SendMyHealth setup code.")
  static let invalidReply = Issue.failure("Invalid pairing response. Request a new code.")

  struct Setup {
    let server: Destination
    let identity: Data?
  }

  private let setup: Setup
  private let code: String?
  private let verified: SignedRequest?
  var signed: Bool { verified != nil }
  var suggested: Set<Group> { verified?.groups ?? [] }
  var address: String { setup.server.address }
  var host: String { setup.server.label }
  var requiresExchange: Bool { code != nil }

  init(_ text: String, keys: [String: String] = SignedRequest.issuers) throws {
    let bytes = Data(text.utf8)
    guard bytes.count <= 2000 else { throw Self.invalid }
    try self.init(bytes, expected: nil, keys: keys)
  }

  private init(_ data: Data, expected: String?, keys: [String: String] = [:]) throws {
    guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      object["schema"] as? String == Self.schema, let address = object["url"] as? String,
      address.utf8.count <= 512, address.hasPrefix("https://"),
      address.utf8.allSatisfy({ (33...126).contains($0) }),
      !address.contains("%"), !address.contains("\\"), !address.contains("@"),
      let endpoint = URL(string: address, encodingInvalidCharacters: false),
      endpoint.absoluteString == address, let host = endpoint.host(), !host.isEmpty,
      (1...65535).contains(endpoint.port ?? 443),
      !endpoint.pathComponents.contains(where: { $0 == "." || $0 == ".." })
    else { throw Self.invalid }
    if let expected, expected != address { throw Self.invalidReply }

    var server = Destination(address: address, paired: true, gps: false)
    var identity: Data?
    var verified: SignedRequest?
    var allowed = Set(["schema", "url"])
    if let token = object["code"] {
      guard expected == nil, let token = token as? String, token.utf8.count == 43,
        token.range(of: "^[A-Za-z0-9_-]{43}$", options: .regularExpression) != nil
      else { throw Self.invalid }
      allowed.insert("code")
      code = token
      if let proof = object["proof"] as? String {
        allowed.insert("proof")
        verified = try SignedRequest(
          proof, address: address, code: token, keys: keys, now: Int(Date().timeIntervalSince1970))
      }
    } else {
      code = nil
      allowed.formUnion(["bearer", "headers"])
      if let raw = object["bearer"] {
        guard let bearer = raw as? String, !bearer.isEmpty, !bearer.contains(" ") else {
          throw Self.invalid
        }
        server.bearer = bearer
      }
      if let raw = object["headers"] {
        guard let headers = raw as? [String: String], headers.count <= 16 else {
          throw Self.invalid
        }
        server.headers = headers.sorted { $0.key < $1.key }.map {
          Header(name: $0.key, value: $0.value)
        }
      }
      if expected != nil, let raw = object["pkcs12"] {
        allowed.insert("pkcs12")
        guard let value = raw as? String, let bytes = Data(base64Encoded: value),
          !bytes.isEmpty, bytes.count < 1_048_576
        else { throw Self.invalidReply }
        identity = bytes
      }
    }
    guard Set(object.keys).isSubset(of: allowed) else { throw Self.invalid }
    _ = try server.request(body: Data())
    self.verified = verified
    setup = Setup(server: server, identity: identity)
  }

  // Only called from the confirmation action. Never forward existing upload credentials.
  func accept() async throws -> Setup {
    guard let code else { return setup }
    if let verified, verified.expires <= Int(Date().timeIntervalSince1970) { throw Self.invalid }
    guard let origin = setup.server.endpoint,
      let url = URL(string: "/v1/sendmyhealth/pair", relativeTo: origin)?.absoluteURL
    else { throw Self.invalid }
    let body = try JSONSerialization.data(withJSONObject: ["schema": Self.schema, "url": address])
    let request = try Destination(address: url.absoluteString, bearer: code).request(body: body)
    let session = try Peer.session(url: url, pairing: true)
    defer { session.invalidateAndCancel() }
    let (bytes, response) = try await session.bytes(for: request)
    guard let http = response as? HTTPURLResponse, http.statusCode == 200,
      http.url == url, http.mimeType == "application/json", http.expectedContentLength <= 1_500_000
    else { throw Self.invalidReply }
    var data = Data()
    for try await byte in bytes {
      guard data.count < 1_500_000 else { throw Self.invalidReply }
      data.append(byte)
    }
    let paired = try ServerInvite(data, expected: address).setup
    var server = paired.server
    server.groups = suggested
    return Setup(server: server, identity: paired.identity)
  }
}
