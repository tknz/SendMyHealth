import Foundation

struct Reading: Codable, Identifiable {
  var id = UUID()
  let date: Date
  var end: Date?
  let qty: Double
  let source: String
  var device: String?
  var bundle: String?
  var timeZone: String?
  var linked: Bool?
}
struct Series: Codable {
  let name: String
  let units: String
  var data: [Reading]
  var identifier: String?
}
struct Fix: Codable {
  let t: Date
  let lat, lon: Double
  var alt: Double?
  var segment: Int?
  // These help compute the on-device summary only. Keep the v1 payload unchanged.
  var speed: Double?
  var accuracy: Double?
  enum CodingKeys: String, CodingKey { case t, lat, lon, alt, segment }
}
struct Stage: Codable, Identifiable {
  let id: UUID
  let start, end: Date
  let stage, source: String
  var timeZone: String?
  var bundle: String?
}
struct Removal: Codable {
  let id: UUID
  let type: String
}
struct Activity: Codable, Identifiable {
  var id = UUID()
  let type: String
  let start, end: Date
  let source: String
  var bundle: String?
  var device: String?
  var timeZone: String?
  var activityCode: UInt?
  var durationMin: Double
  var distances: [String: Double] = [:]  // metres, keyed by original identifier
  var distanceType: String?
  var distanceKm: Double?
  var route: [Fix]?

  mutating func select(_ name: String?) {
    distanceType = name
    distanceKm = name.flatMap { distances[$0] }.map { $0 / 1000 }
  }

  mutating func prefer(_ identifier: String?) {
    if let identifier, let metres = distances[identifier], metres > 0 {
      select(identifier)
    } else if identifier == nil, distances.count == 1 {
      select(distances.keys.first)
    } else {
      // Never substitute incidental walking distance for missing sport data.
      select(nil)
    }
  }
}
struct Packet {
  let data: Data
  let records: Int
}

struct Page: Codable {
  var schema = "open-health-export/v1"
  var exportedAt = Date()
  var test: Bool?
  var workouts: [Activity] = []
  var metrics: [Series] = []
  var sleep: [Stage] = []
  var deleted: [Removal] = []

  var count: Int {
    workouts.count + metrics.reduce(0) { $0 + $1.data.count } + sleep.count + deleted.count
  }
  var points: Int { workouts.reduce(0) { $0 + ($1.route?.count ?? 0) } }

  private static func encoder() -> JSONEncoder {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    encoder.dateEncodingStrategy = .custom { value, encoder in
      var field = encoder.singleValueContainer()
      try field.encode(value.stamp)
    }
    return encoder
  }

  func json() throws -> Data {
    let encoder = Self.encoder()
    guard points > 12_000 else { return try encoder.encode(self) }
    // Encode long tracks in slices. Map the completed file privately so the kernel
    // can evict clean pages rather than keeping a second large heap allocation.
    let file = try ShareFile(ext: "json")
    defer { withExtendedLifetime(file) {} }
    let out = try FileHandle(forWritingTo: file.url)
    defer { try? out.close() }
    var envelope = self
    envelope.workouts = []
    let header = try encoder.encode(envelope)
    let suffix = Data("\"workouts\":[]}".utf8)
    guard header.suffix(suffix.count) == suffix else { throw Issue.invalidFile }
    try out.write(contentsOf: header.dropLast(2))
    for (index, item) in workouts.enumerated() {
      if index > 0 { try out.write(contentsOf: Data(",".utf8)) }
      var details = item
      details.route = nil
      let fields = try encoder.encode(details)
      guard let route = item.route else {
        try out.write(contentsOf: fields)
        continue
      }
      try out.write(contentsOf: fields.dropLast())
      try out.write(contentsOf: Data(",\"route\":[".utf8))
      for start in stride(from: 0, to: route.count, by: 1024) {
        try Task.checkCancellation()
        if start > 0 { try out.write(contentsOf: Data(",".utf8)) }
        let chunk = try encoder.encode(Array(route[start..<min(start + 1024, route.count)]))
        try out.write(contentsOf: chunk.dropFirst().dropLast())
      }
      try out.write(contentsOf: Data("]}".utf8))
    }
    try out.write(contentsOf: Data("]}".utf8))
    return try Data(contentsOf: file.url, options: .alwaysMapped)
  }

  // Split by bytes without splitting one workout's track across conflicting UUIDs.
  func packets(limit: Int = 90_000_000) throws -> [Packet] {
    let body = try json()
    if body.count <= limit && (body.count <= 6_000_000 || count == 1) {
      return [Packet(data: body, records: count)]
    }
    guard count > 1 else { throw Issue.tooLarge }
    var left = Page(exportedAt: exportedAt)
    var right = left
    var remaining = count / 2
    func take<T>(_ all: [T]) -> ([T], [T]) {
      let n = min(remaining, all.count)
      remaining -= n
      return (Array(all.prefix(n)), Array(all.dropFirst(n)))
    }
    (left.workouts, right.workouts) = take(workouts)
    (left.sleep, right.sleep) = take(sleep)
    (left.deleted, right.deleted) = take(deleted)
    for item in metrics {
      var a = item
      var b = item
      (a.data, b.data) = take(item.data)
      if !a.data.isEmpty { left.metrics.append(a) }
      if !b.data.isEmpty { right.metrics.append(b) }
    }
    return try left.packets(limit: limit) + right.packets(limit: limit)
  }
}

struct Session {
  let activity: Activity
  var track: [Fix] = []
  var series: [Series] = []
  var warning: String?

  var pulses: [Reading] {
    series.first { $0.name == "heart_rate" }?.data.filter {
      $0.date >= activity.start && $0.date <= activity.end
    } ?? []
  }

  // Prefer HealthKit links, then the most complete stream. Never mix devices.
  var preferredHeartSource: String? {
    let groups = Dictionary(grouping: pulses, by: \.origin)
    return groups.map { origin, samples in
      (samples.filter { $0.linked == true }.count, samples.count, origin)
    }.max(by: { $0 < $1 })?.2
  }

  func reviewed(gps: Bool, heartSource: String?, sensors: Bool, distance: String?) -> Page {
    var workout = activity
    workout.route = gps && !track.isEmpty ? track : nil
    workout.select(distance)
    let metrics = series.compactMap { item -> Series? in
      var selection = item
      if item.name == "heart_rate" {
        guard let heartSource else { return nil }
        selection.data = item.data.filter { $0.origin == heartSource }
      } else if !sensors {
        return nil
      }
      selection.data = selection.data.filter { $0.date >= workout.start && $0.date <= workout.end }
      return selection.data.isEmpty ? nil : selection
    }
    return Page(workouts: [workout], metrics: metrics)
  }
}

extension Reading {
  var origin: String { [source, device, bundle].compactMap { $0 }.joined(separator: " · ") }
}

extension Date {
  var stamp: String {
    formatted(
      .iso8601.year().month().day().time(includingFractionalSeconds: true).timeZone(
        separator: .colon))
  }
}
enum Issue: LocalizedError {
  case tooLarge, invalidFile, noData, invalidServer, credentials, unavailable, incomplete
  case status(Int)
  case failure(String)
  var errorDescription: String? {
    switch self {
    case .tooLarge: "One record is too large. Exclude the route or export CSV only."
    case .invalidFile: "Choose a timestamped GPX, TCX or FIT activity with valid samples."
    case .noData: "No readable samples in that interval. Check the dates and Health permissions."
    case .invalidServer:
      "Use an HTTPS address without credentials, query or fragment. Check the headers."
    case .credentials: "Unable to access Keychain. Unlock your phone and try again."
    case .unavailable: "Health data is unavailable on this device."
    case .incomplete: "The route could not be read completely. Retry before including GPS."
    case .status(let code):
      "Server returned HTTP \(code). Check the address, credentials and upload size."
    case .failure(let message): message
    }
  }
}
