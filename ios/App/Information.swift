import StoreKit
import SwiftUI

struct Receipts: View {
  @EnvironmentObject var delivery: Delivery
  @State private var clear = false
  var body: some View {
    List {
      ForEach(delivery.history) { item in
        VStack(alignment: .leading, spacing: 5) {
          Label(
            item.title,
            systemImage: item.stopped == true
              ? "stop.circle" : item.failed ? "exclamationmark.triangle" : "checkmark.circle"
          ).font(.headline)
          Text(item.detail)
          Text(item.date.formatted()).foregroundStyle(.secondary).font(.footnote)
        }
      }
      if !delivery.history.isEmpty {
        Text(
          "Server receipts confirm delivery only."
        ).font(.footnote)
        Button("Clear history", role: .destructive) { clear = true }
      }
    }
    .overlay {
      if delivery.history.isEmpty { ContentUnavailableView("No exports yet", systemImage: "clock") }
    }
    .navigationTitle("History")
    .confirmationDialog("Clear local history?", isPresented: $clear) {
      Button("Clear", role: .destructive) { delivery.clear() }
    }
  }
}

enum TipsCatalog {
  static let ids = ["small", "medium", "large"].map { "nz.kapo.sendmyhealth.tip." + $0 }
}

struct About: View {
  @State private var tips: [Product] = []

  var body: some View {
    List {
      Section {
        HStack(spacing: 14) {
          Mark().stroke(.tint, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
            .frame(width: 46, height: 46)
          VStack(alignment: .leading, spacing: 3) {
            Text("SendMyHealth").font(.title2.bold())
            let info = Bundle.main.infoDictionary
            if let version = info?["CFBundleShortVersionString"] as? String,
              let build = info?["CFBundleVersion"] as? String
            {
              Text("Version \(version) (\(build))").font(.subheadline).foregroundStyle(.secondary)
            }
          }
        }
        Text(
          "Export workout, nutrition and other Apple Health records from different apps for your own analysis."
        )
      }
      Section("Privacy") {
        Label(
          "SendMyHealth only reads from Apple Health. You can change access in the Health app.",
          systemImage: "heart.text.square")
        Label(
          "Workout routes can reveal private locations. Turn off GPS before sharing to leave them out.",
          systemImage: "location.slash")
      }
      NavigationLink("Privacy policy") { PrivacyPolicy() }
      Section {
        Text(
          "I believe you should always have free access to your own health data, whatever app recorded it. You should be able to use it any way you like, including setting up a secure automation that sends it to a destination you choose."
        )
        Text("Inspired by Elijah Murray’s Actually Free Health Data.")
      }
      if !tips.isEmpty {
        NavigationLink("Leave a tip") { Tips(items: tips) }
      }
    }.navigationTitle("About")
      .task {
        tips =
          (try? await Product.products(
            for: TipsCatalog.ids
          ))?.sorted { $0.price < $1.price } ?? []
      }
  }
}

private struct PrivacyPolicy: View {
  private let paragraphs =
    (Bundle.main.url(forResource: "PRIVACY", withExtension: "md")
    .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "")
    .components(separatedBy: "\n\n").dropFirst()

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        ForEach(Array(paragraphs), id: \.self) { paragraph in
          if paragraph.hasPrefix("## ") {
            Text(String(paragraph.dropFirst(3))).font(.headline).accessibilityAddTraits(.isHeader)
          } else {
            Text(verbatim: paragraph)
          }
        }
      }.padding().textSelection(.enabled)
    }.navigationTitle("Privacy policy").navigationBarTitleDisplayMode(.inline)
  }
}

private struct Tips: View {
  let items: [Product]
  @State private var status = ""
  @State private var busy = false
  var body: some View {
    List {
      Text("Tips help cover the Apple developer fee.")
      ForEach(items) { item in
        Button("\(item.displayName) · \(item.displayPrice)") {
          busy = true
          Task {
            defer { busy = false }
            do {
              switch try await item.purchase() {
              case .success(.verified(let transaction)):
                await transaction.finish()
                status = "Thank you for your support."
              case .success(.unverified): status = "Purchase could not be verified."
              case .pending: status = "Waiting for approval."
              default: break
              }
            } catch { status = error.localizedDescription }
          }
        }
      }
      if busy { ProgressView() }
      if !status.isEmpty { Text(status) }
    }
    .disabled(busy)
    .navigationTitle("Leave a tip").navigationBarTitleDisplayMode(.inline)
  }
}
