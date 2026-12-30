import Foundation
import zlib

enum CompressionMode: String, CaseIterable, Codable {
  case plain, gzip, zip

  func apply(_ data: Data, to request: inout URLRequest) throws {
    request.setValue(
      self == .zip ? "application/zip" : "application/json", forHTTPHeaderField: "Content-Type")
    request.setValue(self == .gzip ? "gzip" : nil, forHTTPHeaderField: "Content-Encoding")
    guard self != .plain else {
      request.httpBody = data
      return
    }

    // The packet limit is below both ZIP32 and zlib's 32-bit size limits.
    guard data.count <= 90_000_000 else { throw Issue.tooLarge }
    if data.count > 512 * 1024 {
      let result: ShareFile
      if self == .zip {
        result = try Storage.archive(data, name: "health.json", password: nil)
      } else {
        result = try ShareFile(ext: "gz")
        guard let stream = gzopen(result.url.path, "wb") else { throw Issue.invalidFile }
        let written = data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
          gzwrite(stream, bytes.baseAddress, UInt32(bytes.count))
        }
        let closed = gzclose(stream)
        guard written == data.count, closed == Z_OK else { throw Issue.invalidFile }
      }
      let body = try withExtendedLifetime(result) {
        try Data(contentsOf: result.url, options: .alwaysMapped)
      }
      guard body.count <= 90_000_000 else { throw Issue.tooLarge }
      request.httpBody = body
      return
    }
    let failure = Issue.failure("Could not compress this batch.")
    var stream = z_stream()
    // Positive window bits + 16 selects gzip. ZIP members use raw DEFLATE.
    guard
      deflateInit2_(
        &stream, Z_DEFAULT_COMPRESSION, Z_DEFLATED, self == .gzip ? 31 : -15,
        8, Z_DEFAULT_STRATEGY, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK
    else { throw failure }
    defer { deflateEnd(&stream) }
    var body = Data(count: Int(deflateBound(&stream, uLong(data.count))))
    try data.withUnsafeBytes { (input: UnsafeRawBufferPointer) in
      try body.withUnsafeMutableBytes { (output: UnsafeMutableRawBufferPointer) in
        stream.next_in = UnsafeMutablePointer(
          mutating: input.bindMemory(to: Bytef.self).baseAddress)
        stream.avail_in = uInt(input.count)
        stream.next_out = output.bindMemory(to: Bytef.self).baseAddress
        stream.avail_out = uInt(output.count)
        guard deflate(&stream, Z_FINISH) == Z_STREAM_END else { throw failure }
      }
    }
    body.count = Int(stream.total_out)
    let packet = self == .zip ? archive(body, original: data) : body
    guard packet.count <= 90_000_000 else { throw Issue.tooLarge }
    request.httpBody = packet
  }

  // One fixed filename, no paths, extensions, comments or data descriptor.
  private func archive(_ compressed: Data, original: Data) -> Data {
    let name = Data("health.json".utf8)
    let checksum = original.withUnsafeBytes { bytes in
      crc32(0, bytes.bindMemory(to: Bytef.self).baseAddress, uInt(bytes.count))
    }
    var fields = Data()
    fields.le16(20)  // version needed
    fields.le16(0)
    fields.le16(8)  // DEFLATE
    fields.le16(0)
    fields.le16(33)  // DOS date 1980-01-01
    fields.le32(UInt32(checksum))
    fields.le32(UInt32(compressed.count))
    fields.le32(UInt32(original.count))
    fields.le16(UInt16(name.count))
    fields.le16(0)

    var zip = Data()
    zip.le32(0x0403_4b50)
    zip += fields
    zip += name
    zip += compressed
    let offset = zip.count
    zip.le32(0x0201_4b50)
    zip.le16(20)
    zip += fields
    zip.append(Data(count: 14))
    zip += name
    let length = zip.count - offset
    zip.le32(0x0605_4b50)
    zip.le32(0)
    zip.le16(1)
    zip.le16(1)
    zip.le32(UInt32(length))
    zip.le32(UInt32(offset))
    zip.le16(0)
    return zip
  }
}

extension Data {
  fileprivate mutating func le16(_ value: UInt16) {
    Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
  }
  fileprivate mutating func le32(_ value: UInt32) {
    Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
  }
}
