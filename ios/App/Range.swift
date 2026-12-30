import HealthKit
import SwiftUI

struct IntervalChoice: Equatable {
  var start: Date
  var end: Date
  init(days: Int = 31, today: Date = .now) {
    let calendar = Calendar.current
    end = today
    start = calendar.date(byAdding: .day, value: 1 - days, to: calendar.startOfDay(for: today))!
  }
  var label: String {
    if Calendar.current.isDateInToday(end) {
      if start == Date(timeIntervalSince1970: 0) { return "All history" }
      let days = Calendar.current.dateComponents([.day], from: start, to: until).day
      if let days, days == 30 || days == 5 { return "Last \(days) days" }
    }
    return start.formatted(date: .abbreviated, time: .omitted) + " – "
      + end.formatted(date: .abbreviated, time: .omitted)
  }
  var until: Date {
    Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: end))!
  }
}
struct Dates: View {
  @Binding var range: IntervalChoice
  var body: some View {
    DatePicker("From", selection: $range.start, in: ...range.end, displayedComponents: .date)
    DatePicker(
      "Through", selection: $range.end, in: range.start...Date(), displayedComponents: .date)
  }
}
struct Choices: View {
  @Binding var groups: Set<Group>
  @Binding var gps: Bool
  var showGPS = true
  var body: some View {
    Section {
      let allSelected = groups.count == Group.allCases.count
      if !showGPS {
        Menu {
          Button("Workouts only") { groups = [.sessions] }
          Button("Training and nutrition") { groups = [.sessions, .nutrition] }
          Button("Sleep and recovery") { groups = [.sleep, .recovery] }
        } label: {
          HStack {
            Text("Presets")
            Spacer()
            Image(systemName: "chevron.up.chevron.down").font(.caption).accessibilityHidden(true)
          }.contentShape(Rectangle())
        }
        if !groups.isEmpty && !allSelected { Button("Clear selection") { groups = [] } }
      }
      Button(allSelected ? "Clear selection" : "Select all") {
        groups = allSelected ? [] : Set(Group.allCases)
      }
      ForEach(Group.allCases) { g in
        Toggle(
          g.rawValue,
          isOn: Binding(
            get: { groups.contains(g) },
            set: { on in
              if on {
                groups.insert(g)
              } else {
                groups.remove(g)
              }
            }))
        if showGPS && g == .sessions && groups.contains(.sessions) {
          Toggle(isOn: $gps) {
            Text("Include GPS routes")
            Text("Routes can reveal where you live and exercise.").font(.caption)
          }.padding(.leading)
        }
      }
    }
  }
}

final class ShareFile: Identifiable {
  let id = UUID()
  let url: URL
  var packets: [(range: Range<UInt64>, records: Int)] = []
  init(ext: String) throws {
    url = FileManager.default.temporaryDirectory.appendingPathComponent(
      "SendMyHealth-\(id.uuidString).\(ext)")
    guard
      FileManager.default.createFile(
        atPath: url.path, contents: nil, attributes: [.protectionKey: FileProtectionType.complete])
    else {
      throw Issue.failure("Unable to prepare a protected file.")
    }
  }
  deinit { try? FileManager.default.removeItem(at: url) }
}
struct ShareSheet: UIViewControllerRepresentable {
  let file: ShareFile
  var completion: (Bool) -> Void
  func makeUIViewController(context: Context) -> UIActivityViewController {
    let vc = UIActivityViewController(activityItems: [file.url], applicationActivities: nil)
    vc.completionWithItemsHandler = { _, ok, _, _ in completion(ok) }
    return vc
  }
  func updateUIViewController(_ c: UIActivityViewController, context: Context) {}
}

enum ArchiveContents: String, CaseIterable {
  case json = "JSON"
  case csv = "CSV"
  case both = "Both"
}

// Write both views of the same HealthKit page without a second query.
final class ExportFiles {
  let json, csv: ShareFile?
  private let jsonOut, csvOut: FileHandle?
  init(_ contents: ArchiveContents) throws {
    json = contents == .csv ? nil : try ShareFile(ext: "json")
    csv = contents == .json ? nil : try ShareFile(ext: "csv")
    jsonOut = try json.map { try FileHandle(forWritingTo: $0.url) }
    csvOut = try csv.map { try FileHandle(forWritingTo: $0.url) }
    try jsonOut?.write(contentsOf: Data("[".utf8))
    try csvOut?.write(contentsOf: Data(Page.columns.utf8))
  }

  // Dated exports omit tombstones. Only an empty raw query ends pagination.
  static func collect<Cursor>(
    from initial: Cursor,
    read: (Cursor) async throws -> (Page, Cursor, Bool),
    consume: (Page) async throws -> Void
  ) async throws {
    var cursor = initial
    while true {
      try Task.checkCancellation()
      let (batch, next, changed) = try await read(cursor)
      guard changed else { return }
      cursor = next
      if batch.count > 0 { try await consume(batch) }
    }
  }

  private var pending = Page()
  func append(_ batch: Page) throws {
    if !batch.workouts.isEmpty && batch.count == batch.workouts.count {
      if pending.points + batch.points > 12000 { try flush() }
      pending.workouts += batch.workouts
      if pending.count >= 100 || pending.points >= 12000 { try flush() }
    } else {
      try flush()
      try write(batch)
    }
  }

  private func flush() throws {
    guard !pending.workouts.isEmpty else { return }
    try write(pending)
    pending = Page()
  }

  private func write(_ batch: Page) throws {
    if let json, let jsonOut {
      for packet in try batch.packets() {
        if !json.packets.isEmpty { try jsonOut.write(contentsOf: Data(",".utf8)) }
        let start = try jsonOut.offset()
        try jsonOut.write(contentsOf: packet.data)
        json.packets.append((start..<(start + UInt64(packet.data.count)), packet.records))
      }
    }
    try csvOut?.write(contentsOf: Data(batch.csv(header: false).utf8))
  }

  func finish() throws {
    try flush()
    try jsonOut?.write(contentsOf: Data("]".utf8))
    try jsonOut?.close()
    try csvOut?.close()
  }
}

struct ExportOperation {
  var task: Task<Void, Never>?
  var destination: UUID?
  var busy: Bool { task != nil }
}

struct RangeExport: View {
  @EnvironmentObject private var preferences: ExportPreferences
  @EnvironmentObject var delivery: Delivery
  @State private var range: IntervalChoice
  let nutrition: Bool
  @State private var groups: Set<Group>
  @State private var expanded = false
  init(nutrition: Bool = false) {
    self.nutrition = nutrition
    _range = State(initialValue: IntervalChoice(days: nutrition ? 5 : 30))
    _groups = State(initialValue: nutrition ? [.nutrition] : [.sessions])
  }
  @State private var gps = false
  @State private var customDates = false
  @State private var options = ShareOptions()
  @State private var sharing: ShareFile?
  @State private var count = 0
  @State private var summary = [String: Int]()
  @State private var server: Destination?
  @State private var operation = ExportOperation()
  @State private var receipt: String?
  @State private var stopped = false
  @State private var error: String?
  @State private var stage = ""
  @State private var sending = false
  private var all: Bool { groups.count == Group.allCases.count }
  private var categories: String {
    if groups == [.sessions, .nutrition] { return "Training and nutrition" }
    if groups == [.sleep, .recovery] { return "Sleep and recovery" }
    if groups.count == 1, let group = groups.first { return group.rawValue }
    return all ? "All \(groups.count)" : "\(groups.count) of \(Group.allCases.count)"
  }
  private var sendCategories: String {
    if all { return "All \(groups.count) categories" }
    return Group.allCases.filter { groups.contains($0) }.map(\.rawValue).joined(separator: ", ")
  }
  private var createButton: some View {
    Button {
      prepare()
    } label: {
      Text(preferences.requirePassword ? "Export encrypted file" : "Export file")
        .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        .primaryAction()
    }.buttonStyle(.plain).disabled(
      groups.isEmpty || (preferences.requirePassword && !options.ready))
  }
  var body: some View {
    Form {
      Section {
        Menu {
          Button("Last 5 days") {
            range = IntervalChoice(days: 5)
            customDates = false
          }
          Button("Last 30 days") {
            range = IntervalChoice(days: 30)
            customDates = false
          }
          Button("All history") {
            range = IntervalChoice()
            range.start = Date(timeIntervalSince1970: 0)
            customDates = false
          }
          Button("Custom dates") { customDates = true }
        } label: {
          LabeledContent {
            HStack(spacing: 5) {
              Text(range.label)
              Image(systemName: "chevron.up.chevron.down").font(.caption).accessibilityHidden(true)
            }.foregroundStyle(.tint)
          } label: {
            Text("Dates").foregroundStyle(Color.primary)
          }
        }.accessibilityIdentifier("dates")
        if customDates { Dates(range: $range) }
        if !nutrition {
          DisclosureGroup(isExpanded: $expanded) {
            Choices(groups: $groups, gps: $gps, showGPS: false)
          } label: {
            LabeledContent(
              "Categories",
              value: categories)
          }.accessibilityIdentifier("categories")
          if groups.contains(.sessions) { Toggle("Include GPS routes", isOn: $gps) }
        }
        if groups.contains(.sessions) && gps {
          Text("Routes can reveal where you live and exercise.").font(.footnote)
        }
        if range.start < IntervalChoice(days: 30, today: range.end).start {
          Text("Large ZIPs need free space and the app open. Use Destinations for resumable sync.")
            .font(.footnote)
        }
        Picker("Format", selection: $preferences.contents) {
          ForEach(ArchiveContents.allCases, id: \.self) { type in
            Text(type == .both ? "JSON and CSV" : type.rawValue).tag(type)
          }
        }.pickerStyle(.menu).accessibilityIdentifier("format")
        ShareProtection(options: $options)
        if !expanded { createButton }
      }
      if !delivery.destinations.isEmpty {
        Section {
          if delivery.destinations.count == 1, let only = delivery.destinations.first {
            Button("Send to \(only.label)") { server = only }
          } else {
            Menu("Send to…") {
              ForEach(delivery.destinations) { target in
                Button {
                  server = target
                } label: {
                  Label(target.label, systemImage: target.icon)
                }
              }
            }
          }
        }.disabled(groups.isEmpty)
      }
      if let receipt {
        Section {
          Label(receipt, systemImage: stopped ? "stop.circle" : "checkmark.circle")
          if summary.values.contains(0) {
            Text(
              "No records for "
                + summary.filter { $0.value == 0 }.keys.sorted().joined(separator: ", ")
                + ". Check the dates and read access in Apple Health."
            ).font(.footnote)
          }
          DisclosureGroup("Records by category") {
            ForEach(summary.keys.sorted(), id: \.self) { key in
              LabeledContent(key, value: String(summary[key] ?? 0))
            }
          }
        }
      }
      if !nutrition { Home() }
    }
    .onChange(of: groups) { _, selected in
      if !selected.contains(.sessions) { gps = false }
    }
    .disabled(operation.task != nil)
    .safeAreaInset(edge: .bottom) {
      if operation.task != nil {
        HStack {
          if let id = operation.destination, let progress = delivery.jobs[id] {
            TransferProgress(progress: progress)
          } else {
            ProgressView("\(stage) · \(count.formatted()) records")
          }
          Spacer()
          Button("Cancel") { operation.task?.cancel() }
        }.padding().background(.regularMaterial)
      } else if expanded {
        VStack(spacing: 4) {
          Text(
            groups.isEmpty
              ? "Select at least one category."
              : "\(categories) · \(preferences.contents == .both ? "JSON and CSV" : preferences.contents.rawValue)"
                + (groups.contains(.sessions) && gps ? " · GPS included" : "")
          ).font(.footnote)
          createButton
        }.padding(.horizontal).padding(.vertical, 8).background(.bar)
      }
    }
    .alert(
      "Send the selected records to \(server?.address ?? "")?",
      isPresented: Binding(get: { server != nil }, set: { if !$0 { server = nil } }),
      presenting: server
    ) { target in
      Button("Send once") { prepare(target) }
      Button("Cancel", role: .cancel) {}
    } message: { target in
      Text(
        "\(range.label) · \(sendCategories)\n"
          + (groups.contains(.sessions) && gps ? "GPS included. " : "GPS excluded. ")
          + (target.storage?.protectionLabel ?? "The receiver processes the records.")
          + " ZIP settings don’t apply.")
    }
    .onDisappear {
      options = ShareOptions()
    }
    .navigationTitle(nutrition ? "Nutrition" : "Export")
    .navigationBarTitleDisplayMode(nutrition ? .inline : .large)
    .toolbar {
      if !nutrition {
        ToolbarItem(placement: .topBarTrailing) {
          NavigationLink {
            About()
          } label: {
            Label("About", systemImage: "info.circle")
          }
        }
      }
    }
    .sheet(item: $sharing) { file in
      ShareSheet(file: file) { ok in
        if ok {
          receipt = "Shared \(count.formatted()) records"
          delivery.record(Receipt(title: "Shared ZIP", detail: "\(count) records"))
        }
        sharing = nil
      }
    }.message(
      $error, title: sending ? "Couldn’t send records" : "Couldn’t export file",
      retry: sending ? nil : { prepare() })
  }

  func prepare(_ target: Destination? = nil) {
    guard operation.task == nil, !groups.isEmpty else { return }
    count = 0
    sending = target != nil
    summary = Dictionary(uniqueKeysWithValues: groups.map { ($0.rawValue, 0) })
    receipt = nil
    stopped = false
    stage = "Reading Health"
    let contents = preferences.contents
    let requiresPassword = preferences.requirePassword
    operation.task = Task {
      defer {
        operation = ExportOperation()
      }
      do {
        let password = try target == nil ? options.password(ifRequired: requiresPassword) : nil
        try await Health.shared.request(groups, gps: gps)
        let files = try ExportFiles(target == nil ? contents : .json)
        for group in Group.allCases where groups.contains(group) {
          for field in group.fields {
            try await ExportFiles.collect(from: nil as HKQueryAnchor?) { anchor in
              try await Health.shared.page(
                field, from: range.start, until: range.until, gps: gps, anchor: anchor)
            } consume: { batch in
              try await Task.detached { try files.append(batch) }.value
              summary[group.rawValue, default: 0] += batch.count
              count += batch.count
            }
          }
        }
        try await Task.detached { try files.finish() }.value
        guard count > 0 else { throw Issue.noData }
        try Task.checkCancellation()
        if let target, let json = files.json {
          let mapped = try Data(contentsOf: json.url, options: .alwaysMapped)
          operation.destination = target.id
          try await delivery.sendOnce(target, total: count, batches: json.packets) { batch in
            let start = Int(batch.range.lowerBound)
            let end = Int(batch.range.upperBound)
            guard end <= mapped.count else { throw Issue.invalidFile }
            return Packet(data: mapped[start..<end], records: batch.records)
          }
          receipt = "Sent \(count) records to \(target.label)"
        } else {
          stage = "Compressing"
          let result = try await Task.detached {
            try Storage.archive([files.json, files.csv].compactMap { $0 }, password: password)
          }.value
          try Task.checkCancellation()
          options = ShareOptions()
          receipt = "Prepared \(count.formatted()) records"
          sharing = result
        }
      } catch is CancellationError {
        if operation.destination != nil {
          stopped = true
          receipt = "Stopped. Check History for delivery details."
        }
      } catch { self.error = error.localizedDescription }
    }
  }
}
