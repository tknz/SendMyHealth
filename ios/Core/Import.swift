import CryptoKit
import FITSwiftSDK
import Foundation

struct TrackFile {
  var type = "Workout"
  let source: String
  var fixes = [Fix]()
  var values = [String: Series]()
  var metres = 0.0

  mutating func add(
    _ date: Date, lat: Double?, lon: Double?, height: Double?, hr: Double?,
    rpm: Double?, watts: Double?, segment: Int = 0, speed: Double? = nil
  ) throws {
    guard date.timeIntervalSince1970.isFinite else { throw Issue.invalidFile }
    if lat != nil || lon != nil {
      guard let lat, let lon, (-90...90).contains(lat), (-180...180).contains(lon) else {
        throw Issue.invalidFile
      }
      fixes.append(
        Fix(
          t: date, lat: lat, lon: lon, alt: height?.isFinite == true ? height : nil,
          segment: segment, speed: speed))
    }
    for (name, unit, n) in [
      ("heart_rate", "count/min", hr), ("cadence", "count/min", rpm), ("power", "W", watts),
    ] {
      guard let n, n.isFinite, n >= 0, name != "heart_rate" || (1...255).contains(n) else {
        continue
      }
      values[name, default: Series(name: name, units: unit, data: [])].data.append(
        Reading(date: date, qty: n, source: source))
    }
  }
  func session(file: Data) throws -> Session {
    // v1 deduplicates by UUID. A renamed copy must retain every sample's ID.
    let digest = Data(SHA256.hash(data: file))
    func id(_ label: String) -> UUID {
      var bytes = Array(SHA256.hash(data: digest + Data(label.utf8)).prefix(16))
      bytes[6] = (bytes[6] & 0x0f) | 0x80
      bytes[8] = (bytes[8] & 0x3f) | 0x80
      return bytes.withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
    }
    var start = Date.distantFuture
    var end = Date.distantPast
    func include(_ date: Date) {
      start = min(start, date)
      end = max(end, date)
    }
    for fix in fixes { include(fix.t) }
    for series in values.values { for sample in series.data { include(sample.date) } }
    guard end > start,
      end.timeIntervalSince(start) <= 7 * 86400
    else { throw Issue.invalidFile }
    var item = Activity(
      id: id("activity"), type: type, start: start, end: end, source: source,
      durationMin: end.timeIntervalSince(start) / 60)
    if metres.isFinite && metres > 0 {
      item.distances = [source: metres]
      item.select(source)
    }
    return Session(
      activity: item, track: fixes.sorted { $0.t < $1.t },
      series: values.keys.sorted().compactMap { key -> Series? in
        guard var series = values[key] else { return nil }
        for index in series.data.indices { series.data[index].id = id("\(key)/\(index)") }
        return series
      })
  }

  static func load(_ url: URL) throws -> Session {
    let opened = url.startAccessingSecurityScopedResource()
    defer { if opened { url.stopAccessingSecurityScopedResource() } }
    guard let bytes = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, bytes <= 24_000_000
    else { throw Issue.failure("Choose a workout file up to 24 MB.") }
    let data = try Data(contentsOf: url, options: [.mappedIfSafe])
    if url.pathExtension.lowercased() == "fit" { return try fit(data) }
    return try TrackXML.read(data)
  }

  static func fit(_ data: Data) throws -> Session {
    let decoder = FITSwiftSDK.Decoder(stream: FITSwiftSDK.InputStream(data: data))
    guard try decoder.checkIntegrity() else { throw Issue.invalidFile }
    let listener = FitListener()
    decoder.addMesgListener(listener)
    try decoder.read()
    var file = TrackFile(source: "FIT file")
    let sessions = listener.fitMessages.sessionMesgs
    guard sessions.count <= 1 else {
      throw Issue.failure("Choose a FIT file with a single workout.")
    }
    if let session = sessions.first {
      file.metres = session.getTotalDistance() ?? 0
      if let sport = session.getSport() { file.type = String(describing: sport).capitalized }
    }
    let degrees = 180.0 / 2147483648.0
    for p in listener.fitMessages.recordMesgs {
      guard let date = p.getTimestamp()?.date else { continue }
      try file.add(
        date, lat: p.getPositionLat().map { Double($0) * degrees },
        lon: p.getPositionLong().map { Double($0) * degrees },
        height: p.getEnhancedAltitude() ?? p.getAltitude(), hr: p.getHeartRate().map(Double.init),
        rpm: p.getCadence().map(Double.init), watts: p.getPower().map(Double.init),
        speed: p.getEnhancedSpeed() ?? p.getSpeed())
    }
    return try file.session(file: data)
  }
}

final class TrackXML: NSObject, XMLParserDelegate {
  private var file = TrackFile(source: "GPX file")
  private var point = [String: String]()
  private var path = [String]()
  private var text = ""
  private var segment = 0
  private var activities = 0
  private let iso = ISO8601DateFormatter()
  private let fractional: ISO8601DateFormatter = {
    let f = ISO8601DateFormatter()
    f.formatOptions.insert(.withFractionalSeconds)
    return f
  }()

  static func read(_ data: Data) throws -> Session {
    let parser = XMLParser(data: data)
    let target = TrackXML()
    parser.shouldProcessNamespaces = true
    parser.shouldResolveExternalEntities = false
    parser.delegate = target
    guard parser.parse() else { throw Issue.invalidFile }
    return try target.file.session(file: data)
  }
  func parser(
    _ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
    qualifiedName: String?,
    attributes attrs: [String: String]
  ) {
    text = ""
    path.append(name)
    if path.count > 40 {
      parser.abortParsing()
      return
    }
    if name == "Activity" || name == "trk" {
      activities += 1
      if activities > 1 {
        parser.abortParsing()
        return
      }
    }
    if name == "Activity" {
      file = TrackFile(source: "TCX file")
      file.type = ["Biking": "Cycling", "Running": "Running"][attrs["Sport"] ?? ""] ?? "Workout"
    }
    if name == "trkseg" || name == "Track" { segment += 1 }
    if name == "trkpt" || name == "Trackpoint" { point = attrs }
  }
  func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }
  func parser(
    _ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?
  ) {
    _ = path.popLast()
    let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if name == "DistanceMeters", path.last == "Lap" { file.metres += Double(value) ?? 0 }
    if name == "Value", path.last == "HeartRateBpm" { point["hr"] = value }
    if !value.isEmpty { point[name] = value }
    if name == "trkpt" || name == "Trackpoint" {
      let time = point["time"] ?? point["Time"] ?? ""
      guard let date = fractional.date(from: time) ?? iso.date(from: time) else {
        parser.abortParsing()
        return
      }
      func number(_ key: String, _ alt: String) -> Double? {
        (point[key] ?? point[alt]).flatMap(Double.init)
      }
      do {
        try file.add(
          date, lat: number("lat", "LatitudeDegrees"), lon: number("lon", "LongitudeDegrees"),
          height: number("ele", "AltitudeMeters"), hr: number("hr", "HeartRate"),
          rpm: number("cad", "Cadence"), watts: number("power", "Watts"), segment: segment,
          speed: number("speed", "Speed"))
      } catch { parser.abortParsing() }
    }
    text = ""
  }
}
