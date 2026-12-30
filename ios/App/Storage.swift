import CryptoKit
import Foundation
import ZipArchive

enum StorageKind: String, Codable {
  case s3 = "S3-compatible"
  case webDAV = "WebDAV"
  var icon: String { self == .s3 ? "externaldrive.badge.icloud" : "folder.badge.gearshape" }
}

struct Storage: Codable {
  let kind: StorageKind
  var user = ""
  var secret = ""
  var region = "us-east-1"
  var password: String? = ""
  var recoveryKey: String?
  var wifiOnly = true

  var protectionLabel: String {
    switch (password != nil, recoveryKey != nil) {
    case (false, false): return "No file encryption"
    case (true, false): return "AES-256 ZIP"
    case (false, true): return "AES-GCM file encryption"
    case (true, true): return "AES-256 ZIP + AES-GCM"
    }
  }

  func validate(_ url: URL) throws {
    guard !user.isEmpty, !secret.isEmpty, !user.contains(":"),
      !user.contains(where: \.isNewline), !secret.contains(where: \.isNewline)
    else { throw Issue.failure("Enter your storage credentials.") }
    if kind == .s3 {
      let path = url.path(percentEncoded: true)
      guard user.range(of: "^[A-Za-z0-9_-]+$", options: .regularExpression) != nil,
        region.range(of: "^[a-z0-9-]+$", options: .regularExpression) != nil,
        path.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "-._~/".contains($0)) }),
        !path.contains("//"),
        !path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." })
      else {
        throw Issue.failure(
          "Check your region and access key. Use a bucket URL with a simple folder path.")
      }
    }
    if let password {
      guard password != secret else {
        throw Issue.failure("Choose a different password for the ZIP.")
      }
      try Self.validatePassword(password)
    }
    if let recoveryKey, Data(base64Encoded: recoveryKey)?.count != 32 {
      throw Issue.failure("Save a 256-bit recovery key before enabling file encryption.")
    }
  }

  static func validatePassword(_ password: String) throws {
    guard password.trimmingCharacters(in: .whitespacesAndNewlines).count >= 16,
      password.utf8.count <= 128, !password.utf8.contains(0)
    else {
      throw Issue.failure(
        "Use a unique ZIP passphrase of at least 16 characters, up to 128 UTF-8 bytes.")
    }
  }

  static func archive(_ data: Data, name: String, password: String?) throws -> ShareFile {
    try archive(password: password) { $0.write(data, filename: name, withPassword: password) }
  }

  static func archive(_ files: [ShareFile], password: String?) throws -> ShareFile {
    try archive(password: password) { zip in
      files.allSatisfy {
        zip.writeFile(
          atPath: $0.url.path, withFileName: "health." + $0.url.pathExtension,
          withPassword: password)
      }
    }
  }

  private static func archive(password: String?, write: (SSZipArchive) -> Bool) throws -> ShareFile
  {
    if let password { try validatePassword(password) }
    let file = try ShareFile(ext: "zip")
    let zip = SSZipArchive(path: file.url.path)
    let failure = Issue.failure("Couldn’t create the ZIP. No data was sent.")
    guard zip.open() else { throw failure }
    let written = write(zip)
    guard zip.close(), written else { throw failure }
    let header = try FileHandle(forReadingFrom: file.url)
    defer { try? header.close() }
    guard let prefix = try header.read(upToCount: 10), prefix.count == 10,
      prefix.starts(with: [80, 75, 3, 4]),
      password == nil || (prefix[6] & 1 == 1 && prefix[8] == 99 && prefix[9] == 0)
    else { throw failure }
    return file
  }

  static let magic = Data("SMH1".utf8)
  func prepare(
    _ data: Data, base: URLRequest, compression: CompressionMode,
    date: Date = .now, id: UUID = UUID()
  ) throws -> URLRequest {
    guard let folder = base.url else { throw Issue.invalidServer }
    try validate(folder)
    var request = base
    var ext: String
    var body: Data
    if let password {
      let file = try Self.archive(data, name: "health.json", password: password)
      body = try withExtendedLifetime(file) {
        try Data(contentsOf: file.url, options: .alwaysMapped)
      }
      ext = "zip"
    } else {
      try compression.apply(data, to: &request)
      guard let bytes = request.httpBody else { throw Issue.invalidFile }
      body = bytes
      switch compression {
      case .plain: ext = "json"
      case .gzip: ext = "json.gz"
      case .zip: ext = "zip"
      }
    }
    if let recoveryKey {
      guard let key = Data(base64Encoded: recoveryKey), key.count == 32,
        let sealed = try AES.GCM.seal(
          body, using: SymmetricKey(data: key), authenticating: Self.magic
        ).combined
      else { throw Issue.credentials }
      body = Self.magic + sealed
      ext += ".smh"
    }
    let stamp = Self.stamp(date)
    let name = "\(stamp)-\(id.uuidString.lowercased()).\(ext)"
    return try uploadRequest(base: base, name: name, body: body, date: date)
  }

  // A replay uses the original object path but a fresh SigV4 timestamp.
  func uploadRequest(base: URLRequest, name: String, body: Data, date: Date = .now) throws
    -> URLRequest
  {
    guard let folder = base.url, !name.contains("/"), !name.contains("..") else {
      throw Issue.invalidServer
    }
    var request = base
    let stamp = Self.stamp(date)
    let url = folder.appendingPathComponent(name)
    request.url = url
    request.httpMethod = "PUT"
    request.httpBody = body
    request.allowsCellularAccess = !wifiOnly
    request.setValue(nil, forHTTPHeaderField: "Content-Encoding")
    request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
    switch kind {
    case .webDAV:
      let token = Data("\(user):\(secret)".utf8).base64EncodedString()
      request.setValue("Basic " + token, forHTTPHeaderField: "Authorization")
    case .s3:
      try sign(&request, stamp: stamp, body: body)
    }
    return request
  }

  private static func stamp(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = .gmt
    formatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
    return formatter.string(from: date)
  }

  private func sign(_ request: inout URLRequest, stamp: String, body: Data) throws {
    guard let url = request.url, var host = url.host()?.lowercased() else {
      throw Issue.invalidServer
    }
    if let port = url.port, port != 443 { host += ":\(port)" }
    let day = String(stamp.prefix(8))
    let hash = SHA256.hash(data: body).hexString
    let fields = "host;x-amz-content-sha256;x-amz-date"
    let headers = "host:\(host)\nx-amz-content-sha256:\(hash)\nx-amz-date:\(stamp)\n"
    let canonical = ["PUT", url.path(percentEncoded: true), "", headers, fields, hash].joined(
      separator: "\n")
    let scope = "\(day)/\(region)/s3/aws4_request"
    let algorithm = "AWS4-HMAC-SHA256"
    let input = [algorithm, stamp, scope, SHA256.hash(data: Data(canonical.utf8)).hexString].joined(
      separator: "\n")
    let signature = [day, region, "s3", "aws4_request", input].reduce(Data(("AWS4" + secret).utf8))
    { key, value in
      Data(HMAC<SHA256>.authenticationCode(for: Data(value.utf8), using: SymmetricKey(data: key)))
    }
    request.setValue(stamp, forHTTPHeaderField: "x-amz-date")
    request.setValue(hash, forHTTPHeaderField: "x-amz-content-sha256")
    request.setValue(
      "\(algorithm) Credential=\(user)/\(scope), SignedHeaders=\(fields), Signature=\(signature.hexString)",
      forHTTPHeaderField: "Authorization")
  }
}

extension Sequence where Element == UInt8 {
  fileprivate var hexString: String { map { String(format: "%02x", $0) }.joined() }
}
