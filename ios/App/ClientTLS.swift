import CryptoKit
import Foundation
import Security

struct ClientID: Codable {
  let name: String
  let fingerprint: Data
  let intermediates: [Data]

  init(_ identity: SecIdentity, chain: [SecCertificate]) throws {
    var leaf: SecCertificate?
    guard SecIdentityCopyCertificate(identity, &leaf) == errSecSuccess, let leaf else {
      throw Issue.credentials
    }
    name = SecCertificateCopySubjectSummary(leaf) as String? ?? "Client certificate"
    let bytes = SecCertificateCopyData(leaf) as Data
    fingerprint = Data(SHA256.hash(data: bytes))
    intermediates = chain.compactMap { cert in
      let raw = SecCertificateCopyData(cert) as Data
      return raw == bytes ? nil : raw
    }
  }
  func find() throws -> SecIdentity {
    let q: [String: Any] = [
      kSecClass as String: kSecClassIdentity, kSecReturnRef as String: true,
      kSecMatchLimit as String: kSecMatchLimitAll,
    ]
    var items: CFTypeRef?
    guard SecItemCopyMatching(q as CFDictionary, &items) == errSecSuccess,
      let identities = items as? [SecIdentity],
      let id = identities.first(where: { (try? ClientID($0, chain: []).fingerprint) == fingerprint }
      )
    else {
      throw Issue.failure(
        "Client certificate is missing or locked. Unlock your device or import it again.")
    }
    return id
  }

  func remove() {
    if let identity = try? find() {
      SecItemDelete([kSecValueRef: identity] as CFDictionary)
    }
  }
}

struct ImportedID {
  let identity: SecIdentity
  let info: ClientID
  init(data: Data, password: String) throws {
    guard !password.isEmpty, data.count < 1_048_576 else {
      throw Issue.failure("Choose a password-protected identity under 1 MB.")
    }
    var output: CFArray?
    let status = SecPKCS12Import(
      data as CFData, [kSecImportExportPassphrase: password] as CFDictionary, &output)
    guard status == errSecSuccess, let items = output as? [[String: Any]], items.count == 1,
      let raw = items[0][kSecImportItemIdentity as String],
      CFGetTypeID(raw as CFTypeRef) == SecIdentityGetTypeID()
    else {
      throw Issue.failure(
        "Check the password and choose a PKCS #12 file containing one identity and its private key."
      )
    }
    identity = raw as! SecIdentity
    info = try ClientID(
      identity, chain: items[0][kSecImportItemCertChain as String] as? [SecCertificate] ?? [])
  }
  func save() throws {
    let attrs: [String: Any] = [
      kSecValueRef as String: identity,
      kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
    ]
    let status = SecItemAdd(attrs as CFDictionary, nil)
    guard status == errSecSuccess || status == errSecDuplicateItem else { throw Issue.credentials }
    _ = try info.find()
  }
}

final class Peer: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
  static func session(
    url: URL, client: ClientID? = nil, staged: ImportedID? = nil, pairing: Bool = false
  ) throws
    -> URLSession
  {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.tlsMinimumSupportedProtocolVersion = .TLSv12
    configuration.httpShouldSetCookies = false
    configuration.urlCredentialStorage = nil
    return URLSession(
      configuration: configuration,
      delegate: try Peer(url: url, client: client, staged: staged, pairing: pairing),
      delegateQueue: nil)
  }
  private let host: String
  private let port: Int
  private let credential: URLCredential?
  private let pairing: Bool
  init(url: URL, client: ClientID?, staged: ImportedID? = nil, pairing: Bool = false) throws {
    self.pairing = pairing
    host = url.host()?.lowercased() ?? ""
    port = url.port ?? 443
    if let client {
      let id = try staged?.identity ?? client.find()
      guard try ClientID(id, chain: []).fingerprint == client.fingerprint else {
        throw Issue.credentials
      }
      let chain = client.intermediates.compactMap {
        SecCertificateCreateWithData(nil, $0 as CFData)
      }
      credential = URLCredential(identity: id, certificates: chain, persistence: .none)
    } else {
      credential = nil
    }
  }

  func urlSession(
    _ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
  ) {
    urlSession(session, didReceive: challenge, completionHandler: completionHandler)
  }

  func urlSession(
    _ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
  ) {
    let peer = challenge.protectionSpace
    guard peer.authenticationMethod == NSURLAuthenticationMethodClientCertificate else {
      completionHandler(.performDefaultHandling, nil)
      return
    }
    // Pairing may offer optional client authentication before an identity exists.
    // The ephemeral session has no credential store.
    guard let credential else {
      completionHandler(pairing ? .performDefaultHandling : .cancelAuthenticationChallenge, nil)
      return
    }
    guard !peer.isProxy(), peer.host.lowercased() == host, peer.port == port,
      peer.protocol?.lowercased() == "https", challenge.previousFailureCount == 0
    else {
      completionHandler(.cancelAuthenticationChallenge, nil)
      return
    }
    completionHandler(.useCredential, credential)
  }
  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
  ) {
    completionHandler(nil)
  }
}

extension URLSession {
  // Keep the same authentication and redirect policy for streaming requests.
  func receipt(_ request: URLRequest) async throws -> HTTPURLResponse {
    guard let peer = delegate as? Peer else { throw Issue.invalidServer }
    let (stream, response) = try await bytes(for: request, delegate: peer)
    defer { stream.task.cancel() }
    guard let http = response as? HTTPURLResponse else { throw Issue.invalidServer }
    return http
  }
}
