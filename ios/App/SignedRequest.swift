import CryptoKit
import Foundation

// A signature authorises suggestions for one exact URL and invitation, never consent.
struct SignedRequest {
  let groups: Set<Group>
  let expires: Int

  static let categories: [String: Group] = [
    "workouts": .sessions, "heart_rate": .pulse, "recovery": .recovery,
    "sensors": .sensors, "activity": .movement, "weight": .weight,
    "sleep": .sleep, "nutrition": .nutrition, "basal_energy": .resting,
    "composition": .composition, "vitals": .vitals, "distances": .distances,
    "mobility": .mobility, "effort": .effort, "environment": .environment,
  ]
  static let issuers: [String: String] = {
    guard let url = Bundle.main.url(forResource: "PairingKeys", withExtension: "plist"),
      let bytes = try? Data(contentsOf: url),
      let keys = try? PropertyListDecoder().decode([String: String].self, from: bytes)
    else { return [:] }
    return keys
  }()

  private struct Claims: Decodable {
    let aud, url, codeHash: String
    let iat, exp: Int
    let groups: [String]
  }

  init(_ proof: String, address: String, code: String, keys: [String: String], now: Int) throws {
    let parts = proof.components(separatedBy: ".")
    func decode(_ part: String) throws -> Data {
      var encoded = part.replacingOccurrences(of: "-", with: "+").replacingOccurrences(
        of: "_", with: "/")
      encoded += String(repeating: "=", count: (4 - encoded.count % 4) % 4)
      guard let data = Data(base64Encoded: encoded), data.url64 == part else {
        throw ServerInvite.invalid
      }
      return data
    }
    guard parts.count == 3,
      let header = try JSONSerialization.jsonObject(with: decode(parts[0])) as? [String: String],
      header.count == 3, header["alg"] == "ES256", header["typ"] == "smh-pair+jwt",
      let kid = header["kid"], let pinned = keys[kid], let der = Data(base64Encoded: pinned),
      let key = try? P256.Signing.PublicKey(derRepresentation: der),
      let signature = try? P256.Signing.ECDSASignature(rawRepresentation: decode(parts[2])),
      key.isValidSignature(signature, for: Data((parts[0] + "." + parts[1]).utf8))
    else { throw ServerInvite.invalid }
    let claims = try JSONDecoder().decode(Claims.self, from: decode(parts[1]))
    let list = claims.groups.compactMap { Self.categories[$0] }
    guard claims.aud == "nz.kapo.sendmyhealth", claims.url == address,
      claims.codeHash == Data(SHA256.hash(data: Data(code.utf8))).url64,
      claims.iat >= now - 300, claims.iat <= now + 30, claims.exp > now,
      claims.exp > claims.iat, claims.exp <= claims.iat + 300,
      Set(list).count == claims.groups.count
    else { throw ServerInvite.invalid }
    groups = Set(list)
    expires = claims.exp
  }
}

extension Data {
  var url64: String {
    base64EncodedString().replacingOccurrences(of: "+", with: "-")
      .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
  }
}
