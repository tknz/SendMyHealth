import CryptoKit
import SwiftUI

enum SyncFrequency: String, Codable, CaseIterable {
  case changes = "On changes"
  case hourly = "Hourly"
  case daily = "Daily"
  case weekly = "Weekly"

  func due(after last: Date?, now: Date = .now) -> Bool {
    guard let last, last <= now else { return true }
    switch self {
    case .changes: return true
    case .hourly: return now.timeIntervalSince(last) >= 3600
    case .daily: return now.timeIntervalSince(last) >= 86400
    case .weekly: return now.timeIntervalSince(last) >= 604800
    }
  }
}

struct StorageSettings: View {
  @Binding var storage: Storage
  @Binding var address: String
  @Binding var passwordCheck: String
  @Binding var keySaved: Bool
  let existing: Bool
  @State private var reveal = false

  var body: some View {
    Section {
      if existing {
        Text(verbatim: address)
      } else {
        TextField(
          storage.kind == .s3
            ? "https://bucket.s3.region.amazonaws.com/folder/" : "https://host.example/dav/folder/",
          text: $address
        )
        .keyboardType(.URL)
      }
      if storage.kind == .s3 { TextField("Region", text: $storage.region) }
      TextField(storage.kind == .s3 ? "Access key ID" : "Username", text: $storage.user)
        .privacySensitive().disabled(existing)
      SecureField(storage.kind == .s3 ? "Secret access key" : "App password", text: $storage.secret)
        .privacySensitive()
      Toggle("Avoid cellular data", isOn: $storage.wifiOnly)
    } header: {
      Label(storage.kind.rawValue, systemImage: storage.kind.icon)
    } footer: {
      Text(
        storage.kind == .s3
          ? "Enter the full HTTPS bucket URL with an optional prefix. Use a dedicated key limited to writing that prefix. For R2 use region auto."
          : "Use the HTTPS URL of an existing writable folder with Basic authentication. Use an app password if available."
      )
    }
    Section {
      Toggle(
        "Password-protected ZIP",
        isOn: Binding(
          get: { storage.password != nil },
          set: {
            storage.password = $0 ? "" : nil
            passwordCheck = ""
          }))
      if storage.password != nil {
        SecureField(
          "ZIP passphrase",
          text: Binding(get: { storage.password ?? "" }, set: { storage.password = $0 }))
        SecureField("Confirm ZIP passphrase", text: $passwordCheck)
        if let validation = ShareOptions(
          password: storage.password ?? "", confirmation: passwordCheck
        ).validation {
          Text(validation).font(.footnote)
        }
        Text(
          "Use an AES-compatible ZIP reader. Keep this passphrase separate from your storage credentials."
        ).font(.footnote)
      }
      Toggle(
        "Encrypt entire file",
        isOn: Binding(
          get: { storage.recoveryKey != nil },
          set: { on in
            storage.recoveryKey =
              on
              ? SymmetricKey(size: .bits256).withUnsafeBytes { Data($0).base64EncodedString() }
              : nil
            keySaved = false
            reveal = false
          }))
      if let key = storage.recoveryKey {
        Button(reveal ? "Hide recovery key" : "Show recovery key") { reveal.toggle() }
        if reveal {
          Text(verbatim: key).font(.footnote.monospaced()).privacySensitive()
          Button("Copy key for 60 seconds") {
            UIPasteboard.general.setItems(
              [["public.utf8-plain-text": key]],
              options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(60)])
          }
        }
        Toggle("I saved the key outside this app", isOn: $keySaved)
        Text(
          "AES-GCM protects the complete file. You’ll need this key and any ZIP passphrase to open it. Keep old keys for earlier files."
        ).font(.footnote)
      }
    } header: {
      Text("Protection on this iPhone")
    } footer: {
      Text(
        storage.recoveryKey == nil && storage.password == nil
          ? "Files will be readable by anyone with access to the destination."
          : "Protection applies to new uploads. Save recovery details before removing or changing protection."
      )
    }
  }
}

// Session preferences never contain a passphrase or consent to share a route.
final class ExportPreferences: ObservableObject {
  @Published var contents: ArchiveContents = .json
  @Published var requirePassword = false
  var workoutFormat: Format { contents == .csv ? .csv : .json }
}

struct ShareOptions {
  var password = ""
  var confirmation = ""
  var validation: String? {
    do { try Storage.validatePassword(password) } catch { return error.localizedDescription }
    return password == confirmation ? nil : "The passphrases don’t match."
  }
  var ready: Bool { validation == nil }

  func password(ifRequired required: Bool) throws -> String? {
    guard required else { return nil }
    if let validation { throw Issue.failure(validation) }
    return password
  }
}

struct ShareProtection: View {
  @EnvironmentObject private var preferences: ExportPreferences
  @Binding var options: ShareOptions
  var body: some View {
    Toggle("Require password", isOn: $preferences.requirePassword)
      .onChange(of: preferences.requirePassword) { _, _ in options = ShareOptions() }
    if preferences.requirePassword {
      SecureField("ZIP passphrase", text: $options.password)
        .textInputAutocapitalization(.never)
      SecureField("Confirm ZIP passphrase", text: $options.confirmation)
        .textInputAutocapitalization(.never)
      if let validation = options.validation { Text(validation).font(.footnote) }
    } else {
      Text("Anyone with the ZIP can read it.").font(.footnote).foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }
  }
}
