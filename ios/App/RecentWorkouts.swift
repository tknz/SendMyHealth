import HealthKit
import MapKit
import SwiftUI

struct WorkoutPulse: View {
  let workout: HKWorkout

  var body: some View {
    if let average = workout.statistics(for: HKQuantityType(.heartRate))?.averageQuantity() {
      let bpm = average.doubleValue(for: HKUnit.count().unitDivided(by: .minute()))
      Label("\(bpm, specifier: "%.0f") bpm average", systemImage: "heart.fill")
        .font(.caption.monospacedDigit()).foregroundStyle(.pink)
    }
  }
}

struct RecentWorkouts: View {
  @Environment(\.scenePhase) private var phase
  @State private var workouts: [HKWorkout] = []

  var body: some View {
    SwiftUI.Group {
      if !workouts.isEmpty {
        Section("Recent workouts") {
          ForEach(workouts, id: \.uuid) { RecentWorkout(workout: $0) }
        }
      }
    }
    .task(id: phase) {
      guard phase == .active else { return }
      let recent = try? await Health.shared.workouts(limit: 3)
      if !Task.isCancelled { workouts = recent ?? [] }
    }
  }
}

struct RecentWorkout: View {
  @Environment(\.dynamicTypeSize) private var size
  let workout: HKWorkout
  @State private var track: [Fix] = []

  var body: some View {
    let activity = workout.activity
    NavigationLink {
      Review(session: Session(activity: activity), original: workout, hasPreview: !track.isEmpty)
    } label: {
      VStack(spacing: 10) {
        let layout =
          size >= .xxLarge
          ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
          : AnyLayout(HStackLayout(spacing: 12))
        layout {
          VStack(alignment: .leading, spacing: 5) {
            Text(activity.type).font(.headline)
            Text(activity.start.formatted(date: .abbreviated, time: .shortened))
              .font(.caption).foregroundStyle(.secondary)
            let duration = Duration.seconds(activity.durationMin * 60).formatted(
              .units(
                allowed: [.hours, .minutes, .seconds], width: .abbreviated, maximumUnitCount: 2))
            Text(
              [activity.distanceKm.map { distanceLabel($0 * 1000) }, duration]
                .compactMap { $0 }.joined(separator: " · ")
            ).font(.subheadline.monospacedDigit())
            WorkoutPulse(workout: workout)
          }
          if size < .xxLarge { Spacer(minLength: 0) }
          if !track.isEmpty {
            RouteMap(points: track, thumbnail: true).frame(
              width: size >= .xxLarge ? nil : 124, height: 94
            )
            .clipShape(RoundedRectangle(cornerRadius: 12))
          }

        }
        MovementRow(points: [], workout: workout)
      }.multilineTextAlignment(.leading).padding(.vertical, 6)
    }
    .buttonStyle(.plain)
    .task(id: workout.uuid) {
      let points = try? await Health.shared.route(workout, preview: true)
      if !Task.isCancelled { track = points ?? [] }
    }
  }
}

struct RouteMap: View {
  let points: [Fix]
  var thumbnail = false

  static func segments(_ points: [Fix]) -> [[CLLocationCoordinate2D]] {
    var lines = [[CLLocationCoordinate2D]]()
    var last: Fix?
    for p in points {
      if let last, last.segment == p.segment, p.t.timeIntervalSince(last.t) <= 120 {
        lines[lines.count - 1].append(CLLocationCoordinate2D(latitude: p.lat, longitude: p.lon))
      } else {
        lines.append([CLLocationCoordinate2D(latitude: p.lat, longitude: p.lon)])
      }
      last = p
    }
    return lines
  }

  var body: some View {
    let lines = Self.segments(points)
    let bounds = lines.joined().reduce(MKMapRect.null) { box, coordinate in
      box.union(MKMapRect(origin: MKMapPoint(coordinate), size: MKMapSize(width: 1, height: 1)))
    }
    let region = bounds.insetBy(
      dx: -max(bounds.width * 0.18, 200), dy: -max(bounds.height * 0.18, 200))
    Map(initialPosition: .rect(region), interactionModes: thumbnail ? [] : [.pan, .zoom]) {
      ForEach(lines.indices, id: \.self) { i in
        if lines[i].count > 1 {
          MapPolyline(coordinates: lines[i]).stroke(.white, lineWidth: thumbnail ? 4 : 7)
          MapPolyline(coordinates: lines[i]).stroke(Color.lagoon, lineWidth: thumbnail ? 2 : 4)
        }
      }
      if let start = lines.first?.first {
        Annotation("Start", coordinate: start) {
          Circle().fill(Color.lagoon).frame(width: 10, height: 10)
            .overlay(Circle().stroke(.white, lineWidth: 2))
        }.annotationTitles(.hidden)
      }
    }
    .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll))
    .allowsHitTesting(!thumbnail)
    .accessibilityHidden(thumbnail)
  }
}
