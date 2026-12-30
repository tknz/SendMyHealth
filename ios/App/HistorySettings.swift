import SwiftUI

extension Date {
  fileprivate static let historyStart = Date(timeIntervalSince1970: 0)
}

extension Destination {
  var syncDescription: String {
    groups.sorted { $0.rawValue < $1.rawValue }.map { group in
      let start = start(for: group)
      let name = group == .sessions && gps ? "Workouts including GPS" : group.rawValue
      return name
        + (start == .historyStart
          ? " · all history" : " from " + start.formatted(date: .abbreviated, time: .omitted))
    }.joined(separator: "\n")
  }
}

struct HistorySettings: View {
  @Binding var server: Destination

  @State private var confirmHistory = false
  var body: some View {
    Menu {
      Button("Last 30 days") { setStart(IntervalChoice(days: 30).start) }
      Button("All history · compressed ZIP") {
        confirmHistory = true
      }
    } label: {
      Label("Choose history range", systemImage: "calendar")
    }
    .confirmationDialog(
      "Send all available history?", isPresented: $confirmHistory, titleVisibility: .visible
    ) {
      Button("Use all history and ZIP batches") {
        setStart(.historyStart)
        server.compression = .zip
      }
    } message: {
      Text(
        "This resets category dates. Historical records imported from an Apple ZIP can be duplicated. Use a recent date if your server already has that history."
      )
    }
    if server.since == .historyStart {
      Button("All history · choose a start date") { setStart(IntervalChoice(days: 30).start) }
    } else {
      DatePicker(
        "Sync from", selection: Binding(get: { server.since }, set: setStart), in: ...Date(),
        displayedComponents: .date)
    }
    if let overrides = server.groupStarts, !overrides.isEmpty {
      Text(
        "Custom dates for " + overrides.keys.sorted().joined(separator: ", ")
          + ". Changing the shared date resets these."
      ).font(.footnote)
    }

  }

  private func setStart(_ date: Date) {
    server.since = date
    server.groupStarts = nil
  }
}

struct AdvancedHistory: View {
  @Binding var server: Destination
  var body: some View {
    DisclosureGroup("Start dates by category") {
      ForEach(Group.allCases.filter { server.groups.contains($0) }) { group in
        DatePicker(
          group.rawValue,
          selection: Binding(
            get: { server.start(for: group) },
            set: { date in
              if server.groupStarts == nil { server.groupStarts = [:] }
              server.groupStarts?[group.rawValue] = date
            }), in: ...Date(), displayedComponents: .date)
      }
      if server.groupStarts?.isEmpty == false {
        Button("Use shared date for all") { server.groupStarts = nil }
      }
    }
    if server.storage?.password == nil {
      Picker("Transfer format", selection: $server.compression) {
        Text("JSON").tag(CompressionMode.plain)
        Text("Gzip JSON").tag(CompressionMode.gzip)
        Text("ZIP batches").tag(CompressionMode.zip)
      }
    }
    Text(
      "For large histories, choose ZIP or gzip on a compatible server. Pause and resume from Destinations. Changing a start date replays that data."
    ).font(.footnote).foregroundStyle(.secondary)
  }
}
