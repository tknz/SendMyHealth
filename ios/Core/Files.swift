import Foundation

enum Format: String, CaseIterable, Identifiable {
  case json = "JSON"
  case csv = "CSV"
  case tcx = "TCX"
  case gpx = "GPX"
  var id: Self { self }
  func encode(_ page: Page) throws -> Data {
    if self == .json { return try page.json() }
    let text: String
    if self == .csv {
      text = page.csv()
    } else {
      guard let w = page.workouts.first, page.workouts.count == 1 else { throw Issue.noData }
      if self == .gpx {
        guard let points = w.route, !points.isEmpty else { throw Issue.noData }
        text = Self.gpx(points)
      } else {
        text = Self.tcx(w, page.metrics)
      }
    }
    return Data(text.utf8)
  }
  private static let prolog = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
  private static func gpx(_ track: [Fix]) -> String {
    var xml =
      prolog
      + #"<gpx version="1.1" creator="SendMyHealth" xmlns="http://www.topografix.com/GPX/1/1"><trk><trkseg>"#
    var prior: Fix?
    for p in track {
      if let prior, p.segment != prior.segment || p.t.timeIntervalSince(prior.t) > 120 {
        xml += "</trkseg><trkseg>"
      }
      xml += "<trkpt lat=\"\(p.lat)\" lon=\"\(p.lon)\">"
      if let z = p.alt { xml += "<ele>\(z)</ele>" }
      xml += "<time>\(p.t.stamp)</time></trkpt>\n"
      prior = p
    }
    return xml + "</trkseg></trk></gpx>"
  }

  private static func tcx(_ w: Activity, _ series: [Series]) -> String {
    let sport = w.type == "Cycling" ? "Biking" : w.type == "Running" ? "Running" : "Other"
    let ns = "http://www.garmin.com/xmlschemas/"
    var xml =
      prolog + """
        <TrainingCenterDatabase xmlns="\(ns)TrainingCenterDatabase/v2" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">
        <Activities><Activity Sport="\(sport)"><Id>\(w.start.stamp)</Id><Lap StartTime="\(w.start.stamp)">
        <TotalTimeSeconds>\(w.durationMin * 60)</TotalTimeSeconds><DistanceMeters>\((w.distanceKm ?? 0) * 1000)</DistanceMeters>
        <Calories>0</Calories><Intensity>Active</Intensity><TriggerMethod>Manual</TriggerMethod>
        """
    let gps = Dictionary((w.route ?? []).map { ($0.t, $0) }, uniquingKeysWith: { a, _ in a })
    let hr = Dictionary(
      series.filter { $0.name == "heart_rate" }.flatMap(\.data).filter {
        (1...255).contains($0.qty)
      }.map { ($0.date, $0) },
      uniquingKeysWith: { a, b in
        if (a.linked == true) != (b.linked == true) { return a.linked == true ? a : b }
        if a.source != b.source { return a.source < b.source ? a : b }
        return a.id.uuidString < b.id.uuidString ? a : b
      })
    var previous: Date?
    var segment: Int?
    for time in Set(gps.keys).union(hr.keys).sorted() {
      let fix = gps[time]
      if let previous {
        if time.timeIntervalSince(previous) > 120
          || (segment != nil && fix != nil && segment != fix?.segment)
        {
          xml += "</Track><Track>"
        }
      } else {
        xml += "<Track>"
      }
      xml += "<Trackpoint><Time>\(time.stamp)</Time>"
      if let fix {
        xml +=
          "<Position><LatitudeDegrees>\(fix.lat)</LatitudeDegrees><LongitudeDegrees>\(fix.lon)</LongitudeDegrees></Position>"
        if let z = fix.alt { xml += "<AltitudeMeters>\(z)</AltitudeMeters>" }
        segment = fix.segment
      }
      if let value = hr[time]?.qty {
        xml +=
          "<HeartRateBpm xsi:type=\"HeartRateInBeatsPerMinute_t\"><Value>\(Int(value.rounded()))</Value></HeartRateBpm>"
      }
      xml += "</Trackpoint>\n"
      previous = time
    }
    if previous != nil { xml += "</Track>" }
    return xml + "</Lap></Activity></Activities></TrainingCenterDatabase>"
  }
}

extension Page {
  static let columns =
    "type,id,start,end,source,device,time_zone,value,unit,latitude,longitude,altitude_m,identifier,linked,segment_v2\r\n"

  func csv(header: Bool = true) -> String {
    var output = header ? Self.columns : ""
    func escaped(_ raw: String) -> String {
      let safe =
        raw.first.map { "=+-@\t\r\n".contains($0) && Double(raw) == nil } == true ? "'" + raw : raw
      return "\"" + safe.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
    func row(_ columns: String?...) {
      let fields = columns.count == 14 ? columns + [nil] : columns
      output += fields.map { escaped($0 ?? "") }.joined(separator: ",") + "\r\n"
    }
    for a in workouts {
      row(
        a.type, a.id.uuidString, a.start.stamp, a.end.stamp, a.source, a.device, a.timeZone,
        a.distanceKm.map { String($0) }, "km", nil, nil, nil, a.distanceType, nil)
      for p in a.route ?? [] {
        row(
          "route", a.id.uuidString, p.t.stamp, nil, a.source, nil, a.timeZone, nil, nil,
          String(p.lat), String(p.lon), p.alt.map { String($0) }, nil, nil,
          p.segment.map { String($0) })
      }
    }
    for m in metrics {
      for r in m.data {
        row(
          m.name, r.id.uuidString, r.date.stamp, r.end?.stamp, r.source, r.device, r.timeZone,
          String(r.qty), m.units, nil, nil, nil, m.identifier, r.linked.map { String($0) })
      }
    }
    for s in sleep {
      row(
        "sleep", s.id.uuidString, s.start.stamp, s.end.stamp, s.source, nil, s.timeZone, s.stage,
        nil, nil, nil, nil, nil, nil)
    }
    return output
  }
}
