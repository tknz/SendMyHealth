import CoreLocation
import HealthKit
import SwiftUI

struct Movement {
  let top: Double?
  let average: Double?
  let movingSeconds: TimeInterval?

  // Speeds are in m/s. Skip sparse samples, segment boundaries and paused intervals.
  static func calculate(_ points: [Fix], pauses: [DateInterval] = []) -> Movement? {
    var moving = 0.0
    var metres = 0.0
    var peak = 0.0
    var pause = 0
    var measured = false
    for (a, b) in zip(points, points.dropFirst()) {
      let seconds = b.t.timeIntervalSince(a.t)
      guard a.segment == b.segment, seconds > 0, seconds <= 30 else { continue }
      while pause < pauses.count && pauses[pause].end <= a.t { pause += 1 }
      if pause < pauses.count && pauses[pause].start < b.t { continue }
      let speed: Double
      if let recorded = b.speed, recorded.isFinite, recorded >= 0 {
        speed = recorded
      } else {
        guard (a.accuracy ?? 0) <= 30, (b.accuracy ?? 0) <= 30 else { continue }
        let from = CLLocation(latitude: a.lat, longitude: a.lon)
        speed = CLLocation(latitude: b.lat, longitude: b.lon).distance(from: from) / seconds
      }
      guard speed.isFinite, speed <= 70 else { continue }
      measured = true
      guard speed >= 0.5 else { continue }
      peak = max(peak, speed)
      metres += speed * seconds
      moving += seconds
    }
    guard measured else { return nil }
    return Movement(top: peak, average: moving > 0 ? metres / moving : nil, movingSeconds: moving)
  }

  static func summary(_ workout: HKWorkout) -> Movement? {
    let kind: HKQuantityTypeIdentifier
    switch workout.workoutActivityType {
    case .cycling, .handCycling: kind = .cyclingSpeed
    case .walking, .hiking: kind = .walkingSpeed
    case .running: kind = .runningSpeed
    default: return nil
    }
    let stats = workout.statistics(for: HKQuantityType(kind))
    let unit = HKUnit.meter().unitDivided(by: .second())
    let top = stats?.maximumQuantity()?.doubleValue(for: unit)
    let average = stats?.averageQuantity()?.doubleValue(for: unit)
    guard top != nil || average != nil else { return nil }
    return Movement(top: top, average: average, movingSeconds: nil)
  }
}

extension HKWorkout {
  var pauses: [DateInterval] {
    var start: Date?
    var intervals = [DateInterval]()
    for event in (workoutEvents ?? []).sorted(by: { $0.dateInterval.start < $1.dateInterval.start })
    {
      let when = event.dateInterval.start
      switch event.type {
      case .pause, .motionPaused: start = start ?? when
      case .resume, .motionResumed:
        if let start, when > start { intervals.append(DateInterval(start: start, end: when)) }
        start = nil
      default: break
      }
    }
    if let start, endDate > start { intervals.append(DateInterval(start: start, end: endDate)) }
    return intervals
  }
}

struct MovementRow: View {
  @Environment(\.dynamicTypeSize) private var size
  let points: [Fix]
  let workout: HKWorkout?
  @State private var metrics: Movement?
  var body: some View {
    VStack(spacing: 8) {
      if let metrics {
        Divider()
        let layout =
          size >= .xxLarge
          ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
          : AnyLayout(HStackLayout(spacing: 6))
        layout {
          stat("Top speed", speed(metrics.top))
          stat("Avg speed", speed(metrics.average))
          stat(
            "Moving time",
            metrics.movingSeconds.map {
              Duration.seconds($0.rounded()).formatted(
                .time(pattern: $0 >= 3600 ? .hourMinuteSecond : .minuteSecond))
            } ?? "—")
        }
      }
    }.task(id: points.count) {
      let pauses = workout?.pauses ?? []
      let result = await Task.detached(priority: .utility) {
        Movement.calculate(points, pauses: pauses)
      }.value
      if !Task.isCancelled {
        metrics = result ?? workout.flatMap(Movement.summary)
      }
    }
  }

  private func stat(_ name: String, _ value: String) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(name).font(.caption).opacity(0.8)
      Text(value).font(.subheadline.weight(.semibold).monospacedDigit()).fixedSize(
        horizontal: false, vertical: true)
    }.frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
  }
  private func speed(_ value: Double?) -> String {
    guard let value else { return "—" }
    let unit: UnitSpeed = usesMiles ? .milesPerHour : .kilometersPerHour
    let speed = Measurement(value: value, unit: UnitSpeed.metersPerSecond).converted(to: unit)
    return speed.value.formatted(.number.precision(.fractionLength(1))) + " " + unit.symbol
  }
}
