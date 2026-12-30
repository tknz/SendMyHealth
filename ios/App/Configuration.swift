import Foundation

// One Keychain item activates the destination list and its progress together.
// Legacy anchors use the destination ID until a group gets a new revision.
struct Configuration: Codable {
  var version = 1
  var destinations: [Destination] = []
  var checkpoints: [UUID: Transfer] = [:]
  var lastSync: [UUID: Date] = [:]

  static func load() throws -> Configuration {
    guard let data = try Vault.data("destinations") else { return Configuration() }
    return try decode(data)
  }

  static func decode(_ data: Data) throws -> Configuration {
    let decoder = JSONDecoder()
    if data.first == Character("[").asciiValue {
      return Configuration(
        destinations: try decoder.decode([Destination].self, from: data),
        checkpoints: try Vault.read("transfers", as: [UUID: Transfer].self) ?? [:],
        lastSync: try Vault.read("lastSync", as: [UUID: Date].self) ?? [:])
    }
    let state = try decoder.decode(Self.self, from: data)
    guard state.version == 1 else { throw Issue.credentials }
    return state
  }

  mutating func update(
    _ draft: Destination, remove: Bool, commit: (Self) throws -> Void,
    discard: (String) -> Void
  ) throws {
    let id = draft.id
    let old = destinations.first { $0.id == id }
    var next = self
    next.destinations.removeAll { $0.id == id }
    next.lastSync[id] = nil
    var item = draft
    item.revisions = old?.revisions ?? [:]
    item.revision = UUID()
    let identityChanged =
      old?.address != item.address || old?.bearer != item.bearer
      || old?.headers != item.headers || old?.client?.fingerprint != item.client?.fingerprint
      || old?.storage?.user != item.storage?.user || old?.storage?.kind != item.storage?.kind
    var obsolete = [String]()
    for group in (old?.groups ?? []).union(item.groups) {
      if remove || identityChanged || old?.groups.contains(group) != true
        || !item.groups.contains(group) || old?.start(for: group) != item.start(for: group)
        || (group == .sessions && old?.gps != item.gps)
      {
        if let old, old.groups.contains(group) {
          obsolete += group.fields.map { old.anchorKey($0) }
          if group == .sessions { obsolete.append(old.routeKey) }
        }
        item.revisions?[group.rawValue] = UUID()
      }
    }
    if !remove { next.destinations.append(item) }
    if remove || !obsolete.isEmpty || old?.groups != item.groups {
      let paused = !remove && !item.groups.isEmpty && checkpoints[id]?.isPaused == true
      next.checkpoints[id] = paused ? Transfer(isPaused: true) : nil
    }
    try commit(next)
    self = next
    obsolete.forEach(discard)
  }
}

extension Destination {
  func anchorKey(_ field: Field) -> String {
    let group = groups.first { $0.fields.contains { $0.name == field.name } }
    let revision = group.flatMap { revisions?[$0.rawValue] }
    return (revision ?? id).uuidString + field.name
  }
  var routeKey: String { (revisions?[Group.sessions.rawValue] ?? id).uuidString + "pendingRoutes" }
}

struct PendingRoutes: Codable {
  private var waiting: [UUID: Date] = [:]
  static func cutoff(_ now: Date = .now) -> Date { now.addingTimeInterval(-7 * 86400) }
  var ids: Set<UUID> { Set(waiting.keys) }

  mutating func record(_ workouts: [Activity], now: Date = .now) {
    for workout in workouts {
      waiting[workout.id] = workout.route?.isEmpty != false ? workout.start : nil
    }
    waiting = Dictionary(
      uniqueKeysWithValues: waiting.filter { $0.value >= Self.cutoff(now) }
        .sorted { $0.value > $1.value }.prefix(32).map { ($0.key, $0.value) })
  }
}
