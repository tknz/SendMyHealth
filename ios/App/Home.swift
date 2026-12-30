import HealthKit
import StoreKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor final class Launch: NSObject, UIApplicationDelegate {
  let delivery = Delivery()
  private var purchases: Task<Void, Never>?
  func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil
  ) -> Bool {
    purchases = Task {
      for await update in StoreKit.Transaction.updates {
        guard case .verified(let tip) = update, TipsCatalog.ids.contains(tip.productID) else {
          continue
        }
        await tip.finish()
      }
    }
    delivery.load()
    return true
  }
}
@main struct SendMyHealthApp: App {
  @UIApplicationDelegateAdaptor(Launch.self) var launch
  var body: some Scene {
    WindowGroup { Shell(delivery: launch.delivery) }
  }
}

struct Shell: View {
  @ObservedObject var delivery: Delivery
  @StateObject private var preferences = ExportPreferences()
  @Environment(\.scenePhase) var phase
  @Environment(\.colorScheme) var scheme
  var body: some View {
    TabView {
      NavigationStack { RangeExport() }.tabItem {
        Label("Export", systemImage: "square.and.arrow.up")
      }
      NavigationStack { Servers() }.tabItem { Label("Destinations", systemImage: "server.rack") }
      NavigationStack { Receipts() }.tabItem { Label("History", systemImage: "clock") }
    }
    .tint(scheme == .dark ? .seafoam : .lagoon)
    .environmentObject(delivery)
    .environmentObject(preferences)
    .task {
      delivery.load()
      await delivery.resume()
    }
    .onReceive(
      NotificationCenter.default.publisher(
        for: UIApplication.protectedDataDidBecomeAvailableNotification)
    ) { _ in
      Task {
        delivery.load()
        await delivery.resume()
      }
    }
    .onChange(of: phase) { _, value in
      if value == .active {
        Task {
          delivery.load()
          await delivery.resume()
        }
      }
    }
    .message($delivery.notice, title: "Sync needs attention")
    .overlay {
      if phase != .active {
        Color.canvas.ignoresSafeArea().overlay { Image(systemName: "lock.fill").font(.title) }
      }
    }
  }
}

struct Home: View {
  @EnvironmentObject private var delivery: Delivery
  @State private var picking = false
  @State private var imported: Session?
  @State private var preview = false
  @State private var error: String?
  @State private var importing = false
  var body: some View {
    SwiftUI.Group {
      Section {
        NavigationLink {
          RangeExport(nutrition: true)
        } label: {
          LabeledContent("Nutrition", value: "Last 5 days")
        }.accessibilityIdentifier("nutrition")
        NavigationLink("Workouts") { WorkoutBrowser() }
        Button {
          picking = true
        } label: {
          LabeledContent(importing ? "Reading file…" : "Import", value: "GPX, TCX or FIT")
        }.disabled(importing)
      }
      let receivers = delivery.destinations.filter { $0.storage == nil }
      if let first = receivers.first {
        Section {
          NavigationLink("Back up an Apple Health ZIP") {
            if receivers.count == 1 {
              ArchiveUpload(server: first)
            } else {
              List(receivers) { server in
                NavigationLink(server.label) { ArchiveUpload(server: server) }
              }.navigationTitle("Choose backup server")
            }
          }
        } footer: {
          Text("Store an existing export.zip without syncing readings.")
        }
      }
      RecentWorkouts()
    }
    .fileImporter(
      isPresented: $picking,
      allowedContentTypes: ["fit", "gpx", "tcx"].compactMap { UTType(filenameExtension: $0) }
    ) { result in
      importing = true
      Task {
        defer { importing = false }
        do {
          let url = try result.get()
          imported = try await Task.detached { try TrackFile.load(url) }.value
          preview = true
        } catch { self.error = error.localizedDescription }
      }
    }
    .navigationDestination(isPresented: $preview) { if let imported { Review(session: imported) } }
    .message($error, title: "Couldn’t open workout", retry: { picking = true })
  }
}

struct WorkoutBrowser: View {
  @State private var range = IntervalChoice()
  @State private var list: [HKWorkout]?
  @State private var busy = false
  @State private var error: String?
  func find() async {
    busy = true
    defer { busy = false }
    do {
      try await Health.shared.request([.sessions, .pulse])
      list = try await Health.shared.workouts(from: range.start, until: range.until)
    } catch { self.error = error.localizedDescription }
  }
  var body: some View {
    List {
      Section {
        DisclosureGroup("Dates") {
          Dates(range: $range)
          Button("Find workouts") { Task { await find() } }
        }
      } footer: {
        Text(
          range.start.formatted(date: .abbreviated, time: .omitted) + " – "
            + range.end.formatted(date: .abbreviated, time: .omitted))
      }
      .disabled(busy)
      if busy { ProgressView() }
      if let list {
        Section("\(list.count) readable workouts") {
          if list.isEmpty {
            Text("Check your dates and Health permissions.").foregroundStyle(.secondary)
          }
          ForEach(list, id: \.uuid) { item in
            RecentWorkout(workout: item).listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
          }
        }
      }
    }
    .navigationTitle("Workouts")
    .task { if list == nil { await find() } }
    .onChange(of: range) { list = nil }
    .message($error, title: "Couldn’t load workouts", retry: { Task { await find() } })
  }
}
