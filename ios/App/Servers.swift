import SwiftUI
import UniformTypeIdentifiers

struct TransferProgress: View {
  let progress: Transfer
  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      if let total = progress.total, total > 0 {
        ProgressView(value: Double(progress.acknowledged), total: Double(total))
        Text(progress.summary)
      } else {
        ProgressView(progress.stage)
        if progress.acknowledged > 0 { Text(progress.summary) }
      }
      if progress.sentBytes > 0 {
        Text(
          ByteCountFormatter.string(fromByteCount: progress.sentBytes, countStyle: .file) + " sent")
      }
    }.font(.footnote.monospacedDigit())
  }
}

struct Servers: View {
  @EnvironmentObject var delivery: Delivery
  @State private var draft: Destination?
  @State private var manual = false
  @State private var pairing = false
  var body: some View {
    List {
      ForEach(delivery.destinations) { item in
        Section {
          let progress = delivery.jobs[item.id]
          let paused = delivery.paused.contains(item.id)
          Button {
            draft = item
          } label: {
            VStack(alignment: .leading, spacing: 8) {
              HStack {
                Label(item.label, systemImage: item.icon)
                  .font(.headline)
                Spacer()
                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
              }
              Text(item.automatic ? "Automatic" : "Manual").font(.footnote).foregroundStyle(
                .secondary)
              if let storage = item.storage {
                Text(storage.protectionLabel).font(.caption)
              }
              if let progress {
                TransferProgress(progress: progress)
              } else if paused, let saved = delivery.checkpoints[item.id] {
                Text("Paused · " + saved.summary).font(.footnote)
              } else if let last = delivery.history.first(where: { $0.serverID == item.id }) {
                Text(last.detail).font(.footnote).foregroundStyle(
                  last.failed ? Color.red : .secondary
                )
                Text(last.date, style: .relative).font(.caption).foregroundStyle(.secondary)
              }
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading).padding().contentShape(Rectangle())
          }.buttonStyle(.plain)
            .accessibilityIdentifier("server-settings")
            .listRowInsets(EdgeInsets())
          if progress?.canPause == true {
            Button(paused ? "Pausing after this batch…" : "Pause") { delivery.pause(item.id) }
              .disabled(paused)
          } else if progress == nil && !item.groups.isEmpty {
            Button(paused ? "Resume" : "Sync now") {
              Task {
                if paused {
                  await delivery.resume(item)
                } else {
                  await delivery.sync(item, manual: true)
                }
              }
            }
          }
        }
      }
      if delivery.destinations.isEmpty {
        Section {
          scanButton
          DisclosureGroup("Set up manually", isExpanded: $manual) { manualOptions }
        } header: {
          Text("Connect a destination")
        } footer: {
          Text("Send records once or sync automatically with a server or storage folder.")
        }
      }
    }.navigationTitle("Destinations")
      .toolbar {
        if !delivery.destinations.isEmpty {
          ToolbarItem(placement: .topBarTrailing) {
            Menu {
              scanButton
              Menu("Set up manually") { manualOptions }
            } label: {
              Label("Add destination", systemImage: "plus")
            }
          }
        }
      }
      .sheet(isPresented: $pairing) { PairServer() }
      .sheet(item: $draft) { item in NavigationStack { EditServer(draft: item) } }
  }
  private var scanButton: some View {
    Button {
      pairing = true
    } label: {
      Label("Scan QR code", systemImage: "qrcode.viewfinder")
    }
  }
  @ViewBuilder private var manualOptions: some View {
    Button("Add server") {
      manual = false
      draft = Destination()
    }
    ForEach([StorageKind.s3, .webDAV], id: \.self) { kind in
      Button {
        manual = false
        draft = Destination(storage: Storage(kind: kind), format: .gzip)
      } label: {
        Label(kind.rawValue, systemImage: kind.icon)
      }
    }
  }

}
struct EditServer: View {
  @EnvironmentObject var delivery: Delivery
  @Environment(\.dismiss) private var dismiss
  @State var draft: Destination
  @State private var editingSecrets: Bool
  @State private var expanded: Bool
  @State private var syncExpanded: Bool
  init(draft: Destination, identity: Data? = nil) {
    _draft = State(initialValue: draft)
    _passwordCheck = State(initialValue: draft.storage?.password ?? "")
    _keySaved = State(initialValue: draft.storage?.recoveryKey != nil)
    _bytes = State(initialValue: identity)
    _expanded = State(initialValue: identity != nil)
    _syncExpanded = State(initialValue: draft.paired == true && !draft.groups.isEmpty)
    _editingSecrets = State(initialValue: draft.headers.isEmpty && draft.bearer.isEmpty)
  }
  @State private var pick = false
  @State private var bytes: Data?
  @State private var password = ""
  @State private var passwordCheck: String
  @State private var keySaved: Bool
  private var protectionReady: Bool {
    guard let storage = draft.storage else { return true }
    return
      (storage.password == nil
      || ((try? Storage.validatePassword(passwordCheck)) != nil && storage.password == passwordCheck
        && passwordCheck != storage.secret))
      && (storage.recoveryKey == nil || keySaved)
  }
  @State private var staged: ImportedID?
  @State private var error: String?
  @State private var busy = false
  @State private var confirm = false
  @State private var remove = false
  var pairing: Bool { draft.paired == true && !existing }
  var review: Bool { pairing && !draft.groups.isEmpty }
  var existing: Bool { delivery.destinations.contains { $0.id == draft.id } }
  var body: some View {
    Form {
      if let progress = delivery.jobs[draft.id] { TransferProgress(progress: progress) }
      if let storage = Binding($draft.storage) {
        StorageSettings(
          storage: storage, address: $draft.address, passwordCheck: $passwordCheck,
          keySaved: $keySaved, existing: existing)
        if !protectionReady {
          Text("Confirm a separate ZIP passphrase and save any recovery key to continue.").font(
            .footnote
          ).foregroundStyle(.secondary)
        }
      } else {
        webhook
      }
      Button(draft.storage == nil ? "Test connection" : "Upload empty test file") { test() }
        .disabled(bytes != nil || !protectionReady)
      DisclosureGroup(
        draft.groups.isEmpty ? "Set up sync" : "Sync data", isExpanded: $syncExpanded
      ) {
        Choices(groups: $draft.groups, gps: $draft.gps)
        if !draft.groups.isEmpty {
          Section {
            HistorySettings(server: $draft)
            if !pairing { Toggle("Automatic sync", isOn: $draft.automatic) }
            if draft.automatic || pairing {
              Picker(
                "Frequency",
                selection: Binding(
                  get: { draft.frequency ?? .changes }, set: { draft.frequency = $0 })
              ) {
                ForEach(SyncFrequency.allCases, id: \.self) { interval in
                  Text(interval.rawValue).tag(interval)
                }
              }
              Text(
                "Uploads run when iOS allows or when you open the app. Sync now bypasses the interval."
              ).font(.footnote)
            }
          }
        }
      }
      if draft.storage == nil || !draft.groups.isEmpty {
        DisclosureGroup("Advanced", isExpanded: $expanded) {
          if draft.storage == nil { advancedWebhook }
          if !draft.groups.isEmpty { AdvancedHistory(server: $draft) }
        }
      }
      if existing { Button("Delete destination", role: .destructive) { remove = true } }
    }
    .disabled(delivery.jobs[draft.id] != nil)
    .textInputAutocapitalization(.never).autocorrectionDisabled()
    .navigationTitle(draft.storage?.kind.rawValue ?? (existing ? "Edit server" : "Add server"))
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
      ToolbarItem(placement: .confirmationAction) {
        Button(review ? "Review" : "Save") {
          if draft.groups.isEmpty { draft.automatic = false }
          if review || draft.automatic { confirm = true } else { save() }
        }.disabled(
          !protectionReady || bytes != nil || draft.address.isEmpty
            || delivery.jobs[draft.id] != nil)
      }
    }
    .disabled(busy)
    .interactiveDismissDisabled(busy)
    .fileImporter(
      isPresented: $pick, allowedContentTypes: [.pkcs12, UTType(filenameExtension: "pfx") ?? .data]
    ) { result in
      do {
        let url = try result.get()
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard (try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max) < 1_048_576
        else { throw Issue.failure("Choose a password-protected .p12 or .pfx file under 1 MB.") }
        bytes = try Data(contentsOf: url)
      } catch { self.error = error.localizedDescription }
    }
    .confirmationDialog(
      "Enable automatic uploads to \(draft.address)?", isPresented: $confirm,
      titleVisibility: .visible
    ) {
      Button("Enable and start sync") {
        draft.automatic = true
        save()
      }
      if review {
        Button("Save for manual sync") {
          draft.automatic = false
          save()
        }
      }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text((draft.storage.map { $0.protectionLabel + "\n" } ?? "") + draft.syncDescription)
    }
    .confirmationDialog(
      "Delete this destination and its saved credentials? Keep keys for previous exports.",
      isPresented: $remove,
      titleVisibility: .visible
    ) {
      Button("Delete destination", role: .destructive) {
        do {
          try delivery.save(draft, remove: true)
          dismiss()
        } catch { self.error = error.localizedDescription }
      }
    }.message($error, title: "Check the destination")
  }
  @ViewBuilder private var webhook: some View {
    Section("Server address") {
      if draft.paired == true || existing {
        Text(verbatim: draft.address).font(.callout.monospaced()).fixedSize(
          horizontal: false, vertical: true)
      } else {
        TextField("https://example.org/v1/apple-health", text: $draft.address).keyboardType(.URL)
          .disabled(staged != nil)
      }
      if existing {
        LabeledContent(
          "Receipts", value: draft.strictReceipts == true ? "SendMyHealth" : "Standard")
      }
      if !draft.bearer.isEmpty || !draft.headers.isEmpty {
        Label("Credentials configured", systemImage: "lock.fill")
      }
    }
  }
  @ViewBuilder private var advancedWebhook: some View {
    Toggle(
      "Require SendMyHealth receipts",
      isOn: Binding(
        get: { draft.strictReceipts == true }, set: { draft.strictReceipts = $0 }))
    if draft.strictReceipts == true {
      Text("Tests require HTTP 204. Uploads require 202 or 204.").font(.footnote)
    }

    if !editingSecrets {
      Button("Replace credentials") {
        draft.bearer = ""
        draft.headers = []
        editingSecrets = true
      }
    } else {
      SecureField("Bearer token (optional)", text: $draft.bearer).privacySensitive()
      ForEach($draft.headers) { $header in
        SecureField("Header name", text: $header.name).privacySensitive()
        SecureField(
          header.name == "CF-Access-Client-Id"
            ? "Client ID"
            : header.name == "CF-Access-Client-Secret" ? "Client secret" : "Value",
          text: $header.value
        ).privacySensitive()
      }.onDelete { draft.headers.remove(atOffsets: $0) }
      Button("Add header") { draft.headers.append(Header()) }
      if !draft.headers.contains(where: { $0.name.lowercased().hasPrefix("cf-access-") }) {
        Button("Add Cloudflare Access") {
          draft.headers += [
            Header(name: "CF-Access-Client-Id"), Header(name: "CF-Access-Client-Secret"),
          ]
        }
      }
    }
    Section {
      if draft.client != nil {
        Label("Client certificate", systemImage: "lock.shield")
        Button("Remove identity", role: .destructive) {
          draft.client = nil
          staged = nil
        }
      } else if let bytes {
        SecureField("Certificate password", text: $password).privacySensitive()
        Button("Unlock identity") {
          defer {
            password = ""
          }
          do {
            _ = try draft.request(body: Data())
            staged = try ImportedID(data: bytes, password: password)
            draft.client = staged?.info
            self.bytes = nil
          } catch { self.error = error.localizedDescription }
        }.disabled(password.isEmpty)
        if draft.paired != true {
          Button("Cancel import") {
            self.bytes = nil
            password = ""
          }
        }
      } else {
        Button("Import .p12 or .pfx") { pick = true }
      }
    } header: {
      Text("Client certificate")
    }
  }
  func test() {
    busy = true
    Task {
      defer { busy = false }
      do {
        let code = try await draft.send(Page(test: true).json(), staged: staged)
        error = "Server accepted the test. (HTTP \(code))"
      } catch { self.error = error.localizedDescription }
    }
  }
  func save() {
    guard protectionReady else { return }
    busy = true
    Task {
      defer { busy = false }
      do {
        _ = try draft.request(body: Data())
        if !draft.groups.isEmpty { try await Health.shared.request(draft.groups, gps: draft.gps) }
        try staged?.save()
        try delivery.save(draft)
        dismiss()
        if draft.automatic { await delivery.sync(draft) }
      } catch { self.error = error.localizedDescription }
    }
  }
}
