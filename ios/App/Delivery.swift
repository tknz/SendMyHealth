import Combine
import Foundation
import HealthKit
import Security
import UIKit

struct Header: Identifiable, Codable, Equatable {
  var id = UUID()
  var name = ""
  var value = ""
}
struct Destination: Codable, Identifiable {
  var id = UUID()
  var address = ""
  var paired: Bool?
  var revision: UUID?
  var revisions: [String: UUID]?
  var strictReceipts: Bool?
  var bearer = ""
  var client: ClientID?
  var headers: [Header] = []
  var groups: Set<Group> = []
  var gps = false
  var since = Calendar.current.startOfDay(for: Date())
  var automatic = false
  var groupStarts: [String: Date]?
  var storage: Storage?
  var frequency: SyncFrequency?
  var format: CompressionMode?
  var compression: CompressionMode {
    get { format ?? .plain }
    set { format = newValue }
  }

  func start(for group: Group) -> Date { groupStarts?[group.rawValue] ?? since }

  var syncFields: [(field: Field, start: Date)] {
    groups.flatMap { group in group.fields.map { ($0, start(for: group)) } }
      .sorted { $0.field.name < $1.field.name }
  }

  var endpoint: URL? { URL(string: address, encodingInvalidCharacters: false) }
  var label: String {
    guard let storage else { return endpoint?.host() ?? address }
    return storage.kind.rawValue + " · " + (endpoint?.host() ?? "") + (endpoint?.path ?? "")
  }
  var icon: String { storage?.kind.icon ?? "server.rack" }
  func request(body: Data) throws -> URLRequest {
    guard let url = endpoint, url.scheme?.lowercased() == "https", url.host()?.isEmpty == false,
      url.user == nil, url.password == nil, url.query == nil, url.fragment == nil
    else { throw Issue.invalidServer }
    if let storage {
      guard bearer.isEmpty, headers.isEmpty, client == nil, paired != true else {
        throw Issue.invalidServer
      }
      try storage.validate(url)
    }
    var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 120)
    req.httpMethod = "POST"
    req.httpBody = body
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    req.setValue("SendMyHealth/1", forHTTPHeaderField: "User-Agent")
    var reserved = Set([
      "authorization", "content-type", "host", "content-length", "cookie", "connection",
      "content-encoding", "user-agent", "transfer-encoding", "proxy-authorization",
      "x-apple-archive", "content-range",
    ])
    func valid(_ v: String) -> Bool { !v.isEmpty && v.utf8.allSatisfy { (32...126).contains($0) } }
    if !bearer.isEmpty {
      guard valid(bearer) else { throw Issue.invalidServer }
      req.setValue("Bearer " + bearer, forHTTPHeaderField: "Authorization")
    }
    for h in headers {
      guard
        h.name.range(of: "^[A-Za-z0-9_-]+$", options: .regularExpression) != nil && valid(h.name),
        valid(h.value),
        reserved.insert(h.name.lowercased()).inserted
      else { throw Issue.invalidServer }
      req.setValue(h.value, forHTTPHeaderField: h.name)
    }
    return req
  }

  func send(_ bytes: Data, staged: ImportedID? = nil) async throws -> Int {
    try await Upload(self, staged: staged).send(bytes, probe: true).status
  }
}

final class Upload {
  private let session: URLSession
  private let base: URLRequest
  private let compression: CompressionMode
  private let storage: Storage?
  private let strict: Bool

  static func accepts(_ status: Int, storage: Bool, strict: Bool, probe: Bool) -> Bool {
    if storage { return [200, 201, 204].contains(status) }
    if strict { return status == 204 || (!probe && status == 202) }
    return (200...299).contains(status)
  }
  init(_ destination: Destination, staged: ImportedID? = nil) throws {
    let request = try destination.request(body: Data())
    base = request
    compression = destination.compression
    storage = destination.storage
    strict = destination.strictReceipts == true
    session = try Peer.session(url: request.url!, client: destination.client, staged: staged)
  }
  deinit { session.invalidateAndCancel() }
  func send(_ bytes: Data, probe: Bool = false) async throws -> (status: Int, sentBytes: Int64) {
    var request = base
    if let storage {
      request = try storage.prepare(bytes, base: base, compression: compression)
    } else {
      try compression.apply(bytes, to: &request)
    }
    for attempt in 0...2 {
      do {
        let http = try await session.receipt(request)
        let status = http.statusCode
        if Self.accepts(status, storage: storage != nil, strict: strict, probe: probe) {
          return (status, Int64(request.httpBody?.count ?? 0))
        }
        guard attempt < 2 && [408, 429, 500, 502, 503, 504].contains(status) else {
          throw Issue.status(status)
        }
        let seconds =
          http.value(forHTTPHeaderField: "Retry-After").flatMap(Int.init) ?? (2 << attempt)
        guard seconds <= 60 else { throw Issue.status(status) }
        try await Task.sleep(for: .seconds(max(1, seconds)))
      } catch let err as URLError
        where attempt < 2 && [.networkConnectionLost, .timedOut].contains(err.code)
      {
        try await Task.sleep(for: .seconds(2 << attempt))
      }
    }
    throw Issue.invalidServer
  }
}
enum Vault {
  private static func key(_ name: String) -> [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: "nz.kapo.sendmyhealth.v1",
      kSecAttrAccount as String: name,
    ]
  }
  static func read<T: Decodable>(_ name: String, as type: T.Type) throws -> T? {
    try data(name).map { try JSONDecoder().decode(type, from: $0) }
  }
  static func data(_ name: String) throws -> Data? {
    var query = key(name)
    query[kSecReturnData as String] = true
    var item: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &item)
    if status == errSecItemNotFound { return nil }
    guard status == errSecSuccess, let data = item as? Data else { throw Issue.credentials }
    return data
  }
  static func put<T: Encodable>(_ value: T, _ name: String) throws {
    let data = try JSONEncoder().encode(value)
    let attrs: [String: Any] = [
      kSecValueData as String: data,
      kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
    ]
    let key = key(name)
    var result = SecItemUpdate(key as CFDictionary, attrs as CFDictionary)
    if result == errSecItemNotFound {
      result = SecItemAdd(key.merging(attrs) { _, value in value } as CFDictionary, nil)
    }
    guard result == errSecSuccess else { throw Issue.credentials }
  }
  static func remove(_ name: String) { SecItemDelete(key(name) as CFDictionary) }
}

struct Transfer: Codable {
  var total: Int?
  var acknowledged = 0
  var stage = "Reading Health data"
  var canPause = false
  var sentBytes: Int64 = 0
  var isPaused = false

  var summary: String {
    if let total {
      return "\(acknowledged.formatted()) of \(total.formatted()) records acknowledged"
    }
    return "\(acknowledged.formatted()) records acknowledged"
  }
}

struct Receipt: Codable, Identifiable {
  var id = UUID()
  var date = Date()
  var title: String
  var detail: String
  var stopped: Bool?
  var failed = false
  var serverID: UUID?

}

@MainActor final class Delivery: ObservableObject {
  @Published private var state = Configuration()
  var destinations: [Destination] { state.destinations }
  var checkpoints: [UUID: Transfer] { state.checkpoints }
  @Published private(set) var history: [Receipt] = []
  @Published var notice: String?
  @Published var jobs: [UUID: Transfer] = [:]
  var paused: Set<UUID> { Set(checkpoints.filter { $0.value.isPaused }.keys) }
  private var observers: [HKObserverQuery] = []
  private var observed = Set<HKSampleType>()
  private var pendingChanges = Set<UUID>()
  private var loaded = false
  private let health = Health.shared

  func load() {
    guard !loaded else { return }
    do {
      var next = try Configuration.load()
      history = try Vault.read("receipts", as: [Receipt].self) ?? []
      for item in next.destinations where !item.automatic {
        next.checkpoints[item.id]?.isPaused = true
      }
      state = next
      loaded = true
      watch()
    } catch { notice = error.localizedDescription }
  }

  func save(_ item: Destination, remove: Bool = false) throws {
    guard loaded else { throw Issue.credentials }
    guard jobs[item.id] == nil else { throw Issue.failure("Wait for this sync to finish.") }
    let old = destinations.first { $0.id == item.id }
    if !remove { _ = try item.request(body: Data()) }
    var next = state
    try next.update(
      item, remove: remove, commit: { try Vault.put($0, "destinations") },
      discard: Vault.remove)
    state = next
    Vault.remove("transfers")
    Vault.remove("lastSync")
    if let previous = old?.client,
      !destinations.contains(where: { $0.client?.fingerprint == previous.fingerprint })
    {
      previous.remove()
    }
    watch()
  }

  func finishJob(_ id: UUID) {
    jobs[id] = nil
    if pendingChanges.remove(id) != nil, let item = destinations.first(where: { $0.id == id }) {
      Task { await sync(item) }
    }
  }

  func record(_ receipt: Receipt) {
    history = [receipt] + history.prefix(23)
    do { try Vault.put(history, "receipts") } catch { notice = error.localizedDescription }
  }
  func clear() {
    history = []
    Vault.remove("receipts")
  }

  private func checkpoint(_ id: UUID, _ transfer: Transfer?) throws {
    var next = state
    next.checkpoints[id] = transfer
    try Vault.put(next, "destinations")
    state = next
  }

  func pause(_ id: UUID) {
    guard jobs[id]?.canPause == true else { return }
    var saved = checkpoints[id] ?? Transfer()
    saved.isPaused = true
    do {
      try checkpoint(id, saved)
      jobs[id]?.stage = "Pausing after this batch"
    } catch { notice = error.localizedDescription }
  }

  func resume(_ destination: Destination) async {
    let id = destination.id
    guard jobs[id] == nil, var saved = checkpoints[id], saved.isPaused,
      UIApplication.shared.isProtectedDataAvailable
    else { return }
    saved.isPaused = false
    do { try checkpoint(id, saved) } catch {
      notice = error.localizedDescription
      return
    }
    await sync(destination, manual: true)
  }

  private func checkRunning(_ id: UUID) throws {
    try Task.checkCancellation()
    if checkpoints[id]?.isPaused == true { throw CancellationError() }
  }

  func resume() async {
    guard UIApplication.shared.isProtectedDataAvailable else { return }
    for item in destinations where item.automatic { await sync(item) }
  }

  func sendOnce<Batches: Sequence>(
    _ destination: Destination, total: Int, batches: Batches,
    load: (Batches.Element) throws -> Packet
  ) async throws {
    let id = destination.id
    guard jobs[id] == nil else { throw Issue.failure("Wait for this sync to finish.") }
    guard destinations.contains(where: { $0.id == id && $0.revision == destination.revision })
    else {
      throw Issue.failure("The destination changed. Select it again.")
    }
    var progress = Transfer(total: total, stage: "Sending")
    jobs[id] = progress
    defer { finishJob(id) }
    do {
      let channel = try Upload(destination)
      for batch in batches {
        try Task.checkCancellation()
        let packet = try load(batch)
        progress.sentBytes += try await channel.send(packet.data).sentBytes
        progress.acknowledged += packet.records
        jobs[id] = progress
      }
      record(Receipt(title: destination.label, detail: progress.summary, serverID: id))
    } catch {
      if Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled
      {
        record(
          Receipt(
            title: destination.label, detail: "Stopped. " + progress.summary,
            stopped: true, serverID: id))
        throw CancellationError()
      }
      let message = progress.summary + ". " + error.localizedDescription
      record(Receipt(title: destination.label, detail: message, failed: true, serverID: id))
      throw Issue.failure(message)
    }
  }

  private func savedAnchor(_ key: String) throws -> HKQueryAnchor? {
    guard let data = try Vault.read(key, as: Data.self) else { return nil }
    return try NSKeyedUnarchiver.unarchivedObject(ofClass: HKQueryAnchor.self, from: data)
  }

  func sync(_ item: Destination, manual: Bool = false) async {
    guard UIApplication.shared.isProtectedDataAvailable else { return }
    let id = item.id
    guard jobs[id] == nil, checkpoints[id]?.isPaused != true,
      let destination = destinations.first(where: { $0.id == id }),
      manual || destination.automatic, !destination.groups.isEmpty
    else { return }
    guard
      manual || checkpoints[id] != nil
        || (destination.frequency ?? .changes).due(after: state.lastSync[id])
    else { return }
    var progress = checkpoints[id] ?? Transfer()
    progress.total = nil
    progress.canPause = true
    jobs[id] = progress
    defer { finishJob(id) }
    do {
      let channel = try Upload(destination)
      if manual && checkpoints[id] == nil { try checkpoint(id, progress) }
      let wantsRoutes = destination.groups.contains(.sessions) && destination.gps
      var routes =
        wantsRoutes
        ? try Vault.read(destination.routeKey, as: PendingRoutes.self) ?? PendingRoutes()
        : PendingRoutes()
      var pending = Page()
      var anchors = [String: HKQueryAnchor]()
      func flush() async throws {
        guard pending.count > 0 else { return }
        let snapshot = pending
        progress.stage = "Sending"
        jobs[id] = progress
        let packets = try await Task.detached { try snapshot.packets() }.value
        try checkRunning(id)
        // Finish all fragments of this page before advancing its HealthKit anchors.
        for packet in packets {
          try Task.checkCancellation()
          progress.sentBytes += try await channel.send(packet.data).sentBytes
          progress.acknowledged += packet.records
          jobs[id] = progress
        }
        if wantsRoutes && !snapshot.workouts.isEmpty {
          routes.record(snapshot.workouts)
          try Vault.put(routes, destination.routeKey)
        }
        for (key, next) in anchors {
          try Vault.put(
            NSKeyedArchiver.archivedData(withRootObject: next, requiringSecureCoding: true), key)
        }
        pending = Page()
        anchors.removeAll()
        progress.isPaused = checkpoints[id]?.isPaused == true
        if progress.isPaused || progress.total != progress.acknowledged {
          try checkpoint(id, progress)
        }
        try checkRunning(id)
      }
      let missingRoutes = routes.ids
      if !missingRoutes.isEmpty {
        let recent = try await health.workouts(
          from: max(destination.start(for: .sessions), PendingRoutes.cutoff()), limit: 32)
        for workout in recent where missingRoutes.contains(workout.uuid) {
          try checkRunning(id)
          let points = try await health.route(workout)
          guard !points.isEmpty else { continue }
          var item = workout.activity
          item.route = points
          pending.workouts.append(item)
          if pending.points >= 12000 { try await flush() }
        }
      }
      for (field, start) in destination.syncFields {
        let key = destination.anchorKey(field)
        var anchor = try savedAnchor(key)
        progress.stage = "Reading " + field.name.replacingOccurrences(of: "_", with: " ")
        jobs[id] = progress
        while true {
          try checkRunning(id)
          let (page, next, changed) = try await health.page(
            field, from: start, until: nil,
            gps: destination.gps, anchor: anchor)
          guard changed else { break }
          anchors[key] = next
          pending.workouts += page.workouts
          pending.metrics += page.metrics
          pending.sleep += page.sleep
          pending.deleted += page.deleted
          anchor = next
          if pending.count >= 2000 || pending.points >= 12000 {
            try await flush()
          }
        }
      }
      progress.total = progress.acknowledged + pending.count
      try await flush()
      try checkRunning(id)
      if checkpoints[id] != nil { try checkpoint(id, nil) }
      if destination.automatic && destination.frequency != nil && destination.frequency != .changes
      {
        var next = state
        next.lastSync[id] = Date()
        try Vault.put(next, "destinations")
        state = next
      }
      if progress.acknowledged > 0 || manual {
        record(
          Receipt(
            title: destination.label,
            detail: progress.acknowledged == 0 ? "No new records" : progress.summary, serverID: id))
      }
    } catch {
      if checkpoints[id]?.isPaused == true { return }
      if manual && !destination.automatic { pause(id) }
      if error is CancellationError || (error as? HKError)?.code == .errorDatabaseInaccessible {
        return
      }
      record(
        Receipt(
          title: destination.label, detail: progress.summary + ". " + error.localizedDescription,
          failed: true, serverID: id))
    }
  }

  private func watch() {
    let store = health.store
    let prior = observed
    observers.forEach { store.stop($0) }
    observers = []
    let active = destinations.filter(\.automatic)
    var types = Set(active.flatMap { $0.groups.flatMap(\.fields).map(\.type) })
    let routeType = HKSeriesType.workoutRoute()
    if active.contains(where: { $0.gps && $0.groups.contains(.sessions) }) {
      types.insert(routeType)
    }
    observed = types
    for type in prior.subtracting(types) { store.disableBackgroundDelivery(for: type) { _, _ in } }
    for type in types {
      let query = HKObserverQuery(sampleType: type, predicate: nil) { [weak self] _, done, error in
        Task { @MainActor in
          defer { done() }
          guard let self, error == nil else { return }
          for target in self.destinations
          where target.automatic
            && ((type == routeType && target.gps && target.groups.contains(.sessions))
              || target.groups.flatMap(\.fields).contains(where: { $0.type == type }))
          {
            if self.jobs[target.id] != nil {
              self.pendingChanges.insert(target.id)
            } else {
              await self.sync(target)
            }
          }
        }
      }
      observers.append(query)
      store.execute(query)
      store.enableBackgroundDelivery(for: type, frequency: .hourly) { [weak self] ok, _ in
        if !ok {
          Task { @MainActor in
            self?.notice = "Background delivery is unavailable for some data. Use Sync now."
          }
        }
      }
    }
  }
}
