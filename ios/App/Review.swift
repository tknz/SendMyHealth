import HealthKit
import SwiftUI

struct Review: View {
  @State var session: Session
  var original: HKWorkout?
  var hasPreview = false
  @State private var gps = false
  @State private var heart: String?
  @State private var sensors = false
  @State private var distance: String?
  @State private var added = Set<Group>()
  @State private var error: String?
  @State private var loading = false
  @State private var first = true
  @EnvironmentObject private var preferences: ExportPreferences
  @EnvironmentObject private var delivery: Delivery
  @State private var format: Format = .json
  @State private var operation = ExportOperation()
  @State private var stopped = false
  @State private var confirm: Destination?
  @State private var share: ShareFile?
  @State private var options = ShareOptions()
  @State private var status: String?
  private var includesRoute: Bool { gps && !session.track.isEmpty }
  private var page: Page {
    session.reviewed(gps: gps, heartSource: heart, sensors: sensors, distance: distance)
  }

  private var workout: Activity { session.activity }
  private var sources: [String] { Set(session.pulses.map(\.origin)).sorted() }
  private var selected: [Reading] {
    guard let heart else { return [] }
    return session.pulses.filter { $0.origin == heart }.sorted { $0.date < $1.date }
  }
  func include(_ group: Group) {
    loading = true
    Task {
      defer { loading = false }
      do {
        let route = group == .sessions
        try await Health.shared.request([group], gps: route)
        let source = Health.shared
        let updated = try await source.inspect(
          original, importing: session, groups: [group], gps: route)
        if route, let warning = updated.warning { throw Issue.failure(warning) }
        switch group {
        case .pulse:
          guard updated.pulses.count > session.pulses.count else { throw Issue.noData }
          heart = updated.preferredHeartSource
        case .sessions:
          guard !updated.track.isEmpty else { throw Issue.noData }

        default:
          guard updated.series.count > session.series.count else { throw Issue.noData }
          sensors = true
        }
        session = updated
        added.insert(group)
      } catch { self.error = error.localizedDescription }
    }
  }
  var body: some View {
    Form {
      Section {
        VStack(alignment: .leading, spacing: 10) {
          Text(workout.source)
            .font(.subheadline).foregroundStyle(.secondary)
          Text(workout.type).font(.title2.bold())
          Text(
            workout.start.formatted(date: .abbreviated, time: .shortened) + " – "
              + workout.end.formatted(date: .omitted, time: .shortened)
          )
          .font(.subheadline)
          if !session.track.isEmpty {
            RouteMap(points: session.track).frame(height: 220).clipShape(
              RoundedRectangle(cornerRadius: 12))
          }
          HStack {
            if let distance, let m = workout.distances[distance] {
              Text(distanceLabel(m))
            }
            Spacer()
            Text(
              Duration.seconds(workout.durationMin * 60).formatted(
                .units(
                  allowed: [.hours, .minutes, .seconds], width: .abbreviated, maximumUnitCount: 2)))
          }.font(.title3.monospacedDigit().bold())
          MovementRow(points: session.track, workout: original)
        }
        if let warning = session.warning {
          Text(warning).foregroundStyle(.orange)
        }
        if !session.track.isEmpty {
          Toggle(isOn: $gps) {
            Text("Include GPS routes")
            Text("Routes can reveal where you live and exercise.").font(.caption)
          }
        }
      }
      Section {
        Picker(
          "Format",
          selection: Binding(
            get: { format },
            set: { chosen in
              format = chosen
              if chosen == .csv { preferences.contents = .csv }
              if chosen == .json { preferences.contents = .json }
            })
        ) {
          ForEach(Format.allCases.filter { $0 != .gpx || includesRoute }) {
            Text($0.rawValue).tag($0)
          }
        }.pickerStyle(.menu)
        ShareProtection(options: $options)
        DisclosureGroup("File details") {
          Text(description).font(.footnote)
          if format == .json { NavigationLink("Inspect JSON") { PayloadView(page: page) } }
        }
      }
      if workout.distances.count > 1 || (workout.distanceType == nil && !workout.distances.isEmpty)
      {
        Section("Primary distance") {
          ForEach(workout.distances.keys.sorted(), id: \.self) { key in
            Button {
              distance = distance == key ? nil : key
            } label: {
              HStack {
                Image(systemName: distance == key ? "checkmark.circle.fill" : "circle")
                Text(
                  key.replacingOccurrences(of: "HKQuantityTypeIdentifierDistance", with: "")
                    .replacingOccurrences(
                      of: "([a-z])([A-Z])", with: "$1 $2", options: .regularExpression))
                Spacer()
                Text(distanceLabel(workout.distances[key] ?? 0))
              }
            }
          }
          Text("JSON keeps all recorded distances, even without a primary distance.").font(
            .footnote)
        }
      }
      if !sources.isEmpty {
        Section("Heart rate") {
          let samples = selected
          if !samples.isEmpty {
            VStack(alignment: .leading, spacing: 5) {
              let average = samples.reduce(0.0) { $0 + $1.qty } / Double(samples.count)
              Label("\(average, specifier: "%.0f") bpm average", systemImage: "heart.fill")
                .font(.headline).foregroundStyle(.pink)
              let gaps = zip(samples, samples.dropFirst()).filter { pair in
                pair.1.date.timeIntervalSince(pair.0.date) > 30
              }.count
              Text(
                "\(samples.count) samples · "
                  + (samples.contains { $0.linked == true }
                    ? "\(samples.filter { $0.linked == true }.count) linked" : "matched by time")
              )
              .font(.subheadline.bold())
              PulseChart(values: samples, workout: workout)
              Text(gaps == 1 ? "1 gap over 30 seconds" : "\(gaps) gaps over 30 seconds").font(
                .caption
              ).foregroundStyle(.secondary)
            }
            NavigationLink("Inspect readings") { Readings(values: samples) }
          }
          Picker("Include heart rate", selection: $heart) {
            Text("Off").tag(nil as String?)
            ForEach(sources, id: \.self) { Text($0).tag(Optional($0)) }
          }.pickerStyle(.menu)
        }
      }
      Section {
        if !loading && !added.contains(.pulse) {
          Button("Find heart rate in Apple Health") { include(.pulse) }
        }
        if !loading, original != nil, session.track.isEmpty {
          Button("Show GPS route") { include(.sessions) }
        }
        if original != nil && !added.contains(.sensors)
          && [13, 37, 74].contains(Int(workout.activityCode ?? 0))
        {
          Button("Add sensor readings") { include(.sensors) }
        }
        if loading { ProgressView() }
      }.disabled(loading)
      Section {
        let other = session.series.filter { $0.name != "heart_rate" }
        if !other.isEmpty {
          Toggle("Include sensor readings", isOn: $sensors)
          DisclosureGroup("Sensor details") {
            ForEach(other, id: \.name) { item in
              LabeledContent(
                item.name.replacingOccurrences(of: "_", with: " "),
                value: "\(item.data.count) · \(item.units)")
            }
          }
        }
      }

      if !delivery.destinations.isEmpty {
        Section("Send workout") {
          ForEach(delivery.destinations) { d in
            Button {
              confirm = d
            } label: {
              Label(d.label, systemImage: d.icon)
            }
          }
        }
      }
      if let status {
        Section {
          Label(status, systemImage: stopped ? "stop.circle" : "checkmark.circle.fill")
        }
      }
      if let id = operation.destination, let progress = delivery.jobs[id] {
        TransferProgress(progress: progress)
      } else if operation.busy {
        ProgressView()
      }
    }
    .disabled(operation.busy || loading || first)
    .task {
      guard first else { return }
      format = preferences.workoutFormat
      distance = workout.distanceType
      heart = session.preferredHeartSource
      guard let original else {
        first = false
        return
      }
      loading = true
      defer { loading = false }
      do {
        try await Health.shared.request([.sessions, .pulse])
        let updated = try await Health.shared.inspect(
          original, importing: session, groups: [.pulse], gps: hasPreview)
        guard !Task.isCancelled else { return }
        session = updated
        heart = updated.preferredHeartSource
        if heart != nil { added.insert(.pulse) }
      } catch {
        guard !Task.isCancelled else { return }
        self.error = error.localizedDescription
      }
      first = false
    }
    .navigationTitle("Review workout").navigationBarTitleDisplayMode(.inline)

    .onChange(of: gps) { _, on in if !on && format == .gpx { format = preferences.workoutFormat } }
    .onDisappear {
      options = ShareOptions()
    }
    .safeAreaInset(edge: .bottom) {
      VStack(spacing: 6) {
        if operation.busy {
          Button("Cancel") { operation.task?.cancel() }
        } else {
          Text(
            "\(format.rawValue) · "
              + (includesRoute ? "\(session.track.count) GPS points" : "GPS excluded")
              + (preferences.requirePassword
                ? (options.ready ? "" : " · Enter password") : " · No password")
          )
          .font(.footnote).multilineTextAlignment(.center)
          Button {
            createZIP()
          } label: {
            Text(preferences.requirePassword ? "Export encrypted file" : "Export file")
              .fixedSize(horizontal: false, vertical: true).primaryAction()
          }.disabled(first || loading || (preferences.requirePassword && !options.ready))
        }
      }.padding(.horizontal).padding(.vertical, 8).background(.bar)
    }
    .sheet(item: $share) { file in
      ShareSheet(file: file) { ok in
        if ok { success("Shared \(format.rawValue) ZIP") }
        share = nil
      }
    }
    .alert(
      "Send this selection to \(confirm?.address ?? "")?",
      isPresented: Binding(
        get: { confirm != nil }, set: { if !$0 { confirm = nil } }),
      presenting: confirm
    ) { d in
      Button("Send \(page.count) records") { send(d) }
      Button("Cancel", role: .cancel) {}
    } message: { d in
      Text(
        "\(workout.type) · \(workout.start.formatted(date: .abbreviated, time: .shortened))\n"
          + (d.storage?.protectionLabel ?? "The receiver processes the selected records.")
          + (page.points > 0 ? " Includes \(page.points) GPS points." : " GPS excluded."))
    }
    .message($error, title: "Couldn’t finish the workout export")
  }

  private func createZIP() {
    guard !operation.busy else { return }
    let output = format
    let snapshot = page
    let requiresPassword = preferences.requirePassword
    stopped = false
    status = nil
    operation.task = Task {
      defer { operation = ExportOperation() }
      do {
        let password = try options.password(ifRequired: requiresPassword)
        let result = try await Task.detached {
          try Storage.archive(
            output.encode(snapshot), name: "health." + output.rawValue.lowercased(),
            password: password)
        }.value
        guard !Task.isCancelled else { return }
        options = ShareOptions()
        share = result
      } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
    }
  }
  var description: String {
    switch format {
    case .json: "Recorded distances, identifiers, source, times and selected samples."
    case .csv: "Workout, selected distance and individual readings in rows."
    case .gpx: "GPS track, elevation and timestamps only."
    case .tcx:
      "Missing distance and calories appear as zero. Power and cadence are omitted."
    }
  }
  func success(_ text: String) {
    status = text
    delivery.record(Receipt(title: text, detail: "Manual export"))
  }
  func send(_ d: Destination) {
    stopped = false
    let snapshot = page
    operation.destination = d.id
    status = nil
    operation.task = Task {
      defer { operation = ExportOperation() }
      do {
        let packets = try await Task.detached { try snapshot.packets() }.value
        try await delivery.sendOnce(d, total: snapshot.count, batches: packets) { $0 }
        status = "Sent \(snapshot.count) records to \(d.label)"
      } catch is CancellationError {
        stopped = true
        status = "Stopped. See History for delivery details."
      } catch {
        self.error = error.localizedDescription
      }
    }
  }
}

struct Readings: View {
  let values: [Reading]
  var body: some View {
    List(values) { r in
      HStack {
        VStack(alignment: .leading) {
          Text(r.date.formatted(date: .omitted, time: .standard))
          Text(r.source + (r.linked == true ? " · Linked" : " · Time match")).font(.caption)
        }
        Spacer()
        Text("\(r.qty,specifier:"%.1f") bpm").monospacedDigit()
      }
    }.navigationTitle("Heart rate")
  }
}

struct PayloadView: View {
  var page: Page
  @State var text = "Preparing…"
  var body: some View {
    ScrollView { Text(text).font(.caption.monospaced()).textSelection(.enabled).padding() }
      .navigationTitle("JSON preview")
      .task {
        text = await Task.detached {
          guard let data = try? page.json() else { return "Could not encode selection." }
          let limit = 32_000
          return String(decoding: data.prefix(limit), as: UTF8.self)
            + (data.count > limit ? "\n… first 32 KB of \(data.count) bytes" : "")
        }.value
      }
  }
}
