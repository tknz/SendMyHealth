import CryptoKit
import SwiftUI
import UniformTypeIdentifiers

struct ArchiveUpload: View {
  let server: Destination
  @EnvironmentObject private var delivery: Delivery
  @State private var picking = false
  @State private var archive: AppleArchive?
  @State private var offset: Int64 = 0
  @State private var status = ""
  @State private var task: Task<Void, Never>?

  var body: some View {
    Form {
      Section("Before you start") {
        Text(
          "In Apple’s Health app, tap your profile, choose Export All Health Data and save export.zip to Files. Use that original ZIP here."
        )
      }
      Section("Backup destination") {
        Text(verbatim: server.address)
        Text(
          "This sends the entire Apple Health ZIP, including any routes and private records, regardless of your sync settings. The server stores it separately. It won’t add readings to your dashboard."
        )
      }
      Section {
        Button("Choose Apple Health ZIP") { picking = true }.disabled(task != nil)
        if let archive {
          Text(archive.url.lastPathComponent).privacySensitive()
          ProgressView(value: Double(offset), total: Double(archive.size))
          Text("\(format(offset)) of \(format(archive.size))").monospacedDigit()
          if let task {
            Button("Pause") { task.cancel() }
          } else if offset < archive.size {
            Button(offset == 0 ? "Upload entire ZIP" : "Resume upload") { start(archive) }
              .disabled(delivery.jobs[server.id] != nil)
          }
        }
        if !status.isEmpty { Text(status).font(.callout) }
      } footer: {
        Text(
          "One backup per sender, up to 1 GiB. If interrupted, choose the same ZIP to resume. Previously received chunks are skipped."
        )
      }
    }.navigationTitle("Back up an existing ZIP").navigationBarTitleDisplayMode(.inline)
      .fileImporter(isPresented: $picking, allowedContentTypes: [.zip]) { result in
        archive = nil
        offset = 0
        do {
          archive = try AppleArchive(url: result.get())
          status = ""
        } catch { status = error.localizedDescription }
      }
      .onDisappear { task?.cancel() }
  }

  private func format(_ count: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: count, countStyle: .file)
  }

  @MainActor private func start(_ file: AppleArchive) {
    guard delivery.jobs[server.id] == nil, task == nil else { return }
    guard
      delivery.destinations.contains(where: { $0.id == server.id && $0.revision == server.revision }
      )
    else {
      status = "Destination changed. Choose the backup server again."
      return
    }
    delivery.jobs[server.id] = Transfer(stage: "Uploading Apple Health ZIP")
    status = "Checking file and resume position…"
    task = Task {
      defer {
        delivery.finishJob(server.id)
        task = nil
      }
      do {
        try await file.send(to: server) { position in
          offset = position
          status = "Uploading…"
        }
        status = "Backup received and verified."
        delivery.record(
          Receipt(
            title: server.label, detail: "Apple Health ZIP stored · " + format(file.size),
            serverID: server.id))
      } catch {
        status = Task.isCancelled ? "Paused" : error.localizedDescription
      }
    }
  }
}

struct AppleArchive {
  let url: URL
  let size: Int64
  static let chunk = 8 << 20

  init(url: URL) throws {
    self.url = url
    let access = url.startAccessingSecurityScopedResource()
    defer { if access { url.stopAccessingSecurityScopedResource() } }
    let info = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
    guard info.isRegularFile == true, let length = info.fileSize, length > 0, length <= 1 << 30
    else {
      throw Issue.failure("Choose a ZIP file up to 1 GiB.")
    }
    size = Int64(length)
  }

  func confirmedOffset(_ header: String?, after start: Int64?) throws -> Int64 {
    guard let header, let next = Int64(header), (0...size).contains(next),
      next == size || next % Int64(Self.chunk) == 0,
      start.map({ min($0 + Int64(Self.chunk), size) == next }) ?? true
    else { throw Issue.failure("The server didn’t confirm the upload position.") }
    return next
  }

  static let invalid = Issue.failure("Choose the original Apple Health export.zip again.")

  // Inspect only the central directory. Never extract files or trust member paths.
  static func checkDirectory(_ file: FileHandle, size: Int64) throws {
    let length = min(Int(size), 65535 + 22)
    try file.seek(toOffset: UInt64(size) - UInt64(length))
    guard let tail = try file.read(upToCount: length), tail.count == length else { throw invalid }
    func number(_ data: Data, _ offset: Int, _ bytes: Int = 2) -> Int {
      (0..<bytes).reduce(0) { $0 | Int(data[offset + $1]) << (8 * $1) }
    }
    guard
      let end = stride(from: length - 22, through: 0, by: -1).first(where: {
        number(tail, $0, 4) == 0x0605_4b50 && $0 + 22 + number(tail, $0 + 20) == length
      })
    else { throw invalid }
    let count = number(tail, end + 10)
    let bytes = number(tail, end + 12, 4)
    let start = number(tail, end + 16, 4)
    guard count > 0, bytes > 0, bytes <= 4 << 20, start + bytes <= Int(size) - length + end else {
      throw invalid
    }
    try file.seek(toOffset: UInt64(start))
    guard let index = try file.read(upToCount: bytes), index.count == bytes else { throw invalid }
    var offset = 0
    for _ in 0..<count {
      guard offset + 46 <= bytes, number(index, offset, 4) == 0x0201_4b50 else { throw invalid }
      let name = offset + 46
      let stop = name + number(index, offset + 28)
      let next = stop + number(index, offset + 30) + number(index, offset + 32)
      guard next <= bytes else { throw invalid }
      if index[name..<stop].elementsEqual("apple_health_export/export.xml".utf8),
        number(index, offset + 8) & 1 == 0, number(index, offset + 24, 4) > 0
      {
        return
      }
      offset = next
    }
    throw invalid
  }

  func send(to destination: Destination, progress: @MainActor (Int64) -> Void) async throws {
    let access = url.startAccessingSecurityScopedResource()
    defer { if access { url.stopAccessingSecurityScopedResource() } }
    let file = try FileHandle(forReadingFrom: url)
    defer { try? file.close() }
    guard try file.seekToEnd() == UInt64(size) else { throw Self.invalid }
    try Self.checkDirectory(file, size: size)
    try file.seek(toOffset: 0)
    var hash = SHA256()
    var count: Int64 = 0
    while count < size {
      try Task.checkCancellation()
      guard let bytes = try file.read(upToCount: Self.chunk), !bytes.isEmpty else {
        throw Self.invalid
      }
      if count == 0 && !bytes.starts(with: [80, 75, 3, 4]) { throw Self.invalid }
      hash.update(data: bytes)
      count += Int64(bytes.count)
    }
    var request = try destination.request(body: Data())
    request.setValue("application/zip", forHTTPHeaderField: "Content-Type")
    request.setValue(
      hash.finalize().map { String(format: "%02x", $0) }.joined(),
      forHTTPHeaderField: "X-Apple-Archive")
    let session = try Peer.session(url: request.url!, client: destination.client)
    defer { session.invalidateAndCancel() }
    var position: Int64?
    repeat {
      try Task.checkCancellation()
      var range = "*"
      if let start = position {
        try file.seek(toOffset: UInt64(start))
        let length = min(Int(size - start), Self.chunk)
        guard let bytes = try file.read(upToCount: length), bytes.count == length else {
          throw Self.invalid
        }
        range = "\(start)-\(start + Int64(length) - 1)"
        request.httpBody = bytes
      }
      request.setValue("bytes \(range)/\(size)", forHTTPHeaderField: "Content-Range")
      let http = try await session.receipt(request)
      if http.statusCode == 409 {
        throw Issue.failure(
          "Check that you selected the same ZIP. The server keeps one backup per sender.")
      }
      guard [202, 204].contains(http.statusCode) else { throw Issue.status(http.statusCode) }
      let next = try confirmedOffset(
        http.value(forHTTPHeaderField: "Upload-Offset"), after: position)
      await progress(next)
      position = next
    } while position != size
  }
}
