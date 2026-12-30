import Foundation

// Only the wire body goes on disk. The Keychain checkpoint binds each object
// to its destination and the exact anchors to commit after the last receipt.
struct StorageBatch: Codable {
  struct Object: Codable {
    let name: String
    let records: Int
    let size: Int
  }
  let id: UUID
  let objects: [Object]
  let anchors: [String: Data]
  let routes: PendingRoutes?
  var next = 0

  static var root: URL { URL.applicationSupportDirectory.appending(path: "PendingUploads") }
  var directory: URL { Self.root.appending(path: id.uuidString) }

  static func stage(
    _ packets: [Packet], destination: Destination, anchors: [String: Data], routes: PendingRoutes?
  ) throws -> Self {
    guard let storage = destination.storage else { throw Issue.invalidServer }
    let base = try destination.request(body: Data())
    let id = UUID()
    var folder = root.appending(path: id.uuidString)
    try FileManager.default.createDirectory(
      at: folder, withIntermediateDirectories: true,
      attributes: [.protectionKey: FileProtectionType.complete])
    do {
      var values = URLResourceValues()
      values.isExcludedFromBackup = true
      try folder.setResourceValues(values)
      let objects = try packets.map { packet -> Object in
        try Task.checkCancellation()
        let request = try storage.prepare(
          packet.data, base: base, compression: destination.compression)
        guard let name = request.url?.lastPathComponent, let body = request.httpBody else {
          throw Issue.invalidFile
        }
        try body.write(to: folder.appending(path: name), options: .completeFileProtection)
        return Object(name: name, records: packet.records, size: body.count)
      }
      try Task.checkCancellation()
      return Self(id: id, objects: objects, anchors: anchors, routes: routes)
    } catch {
      try? FileManager.default.removeItem(at: folder)
      throw error
    }
  }

  func remove() { try? FileManager.default.removeItem(at: directory) }

  static func prune(keeping ids: Set<UUID>) {
    let manager = FileManager.default
    guard let folders = try? manager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
    else { return }
    for folder in folders {
      if let id = UUID(uuidString: folder.lastPathComponent), !ids.contains(id) {
        try? manager.removeItem(at: folder)
      }
    }
  }
}
