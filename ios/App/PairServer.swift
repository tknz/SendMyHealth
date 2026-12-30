import AVFoundation
import CoreImage
import PhotosUI
import SwiftUI
import VisionKit

struct PairServer: View {
  @Environment(\.dismiss) private var dismiss
  @State private var invite: ServerInvite?
  @State private var setup: ServerInvite.Setup?
  @State private var photo: PhotosPickerItem?
  @State private var camera = false
  @State private var retry = false
  @State private var scanning = true
  @State private var busy = false
  @State private var error: String?
  @State private var request: Task<Void, Never>?

  var body: some View {
    NavigationStack {
      if let setup {
        EditServer(draft: setup.server, identity: setup.identity)
      } else {
        VStack(spacing: 20) {
          if let invite {
            ScrollView {
              VStack(alignment: .leading, spacing: 16) {
                Image(systemName: "exclamationmark.triangle.fill").font(.largeTitle)
                  .foregroundStyle(.orange)
                Text("Is this the right server?").font(.title2.bold())
                Text(
                  "Your health exports will go to this address. Check who runs the server before continuing."
                )
                VStack(alignment: .leading, spacing: 8) {
                  Text(verbatim: invite.host).font(.headline)
                  Text(verbatim: invite.address).font(.callout.monospaced())
                }
                .environment(\.layoutDirection, .leftToRight)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding().background(Color.canvas, in: RoundedRectangle(cornerRadius: 15))
                if invite.signed {
                  Label("Signed request", systemImage: "signature").foregroundStyle(.tint)
                  if !invite.suggested.isEmpty {
                    Text("Requested data").font(.headline)
                    ForEach(invite.suggested.sorted { $0.rawValue < $1.rawValue }) { group in
                      Text(group.rawValue)
                    }
                  }
                } else {
                  Text("Unsigned request").foregroundStyle(.secondary)
                }
              }
            }
            if busy { ProgressView() }
            Button {
              confirm(invite)
            } label: {
              Text(invite.requiresExchange ? "Confirm and retrieve credentials" : "Confirm address")
                .primaryAction()
            }.disabled(busy)
          } else {
            if retry {
              Spacer()
              Button("Scan again") { retry = false }
              Spacer()
            } else if camera && scanning {
              CodeCamera(receive: read, unavailable: { camera = false })
                .clipShape(RoundedRectangle(cornerRadius: 20))
            } else {
              Spacer()
              Image(systemName: "qrcode.viewfinder").font(.system(size: 70)).foregroundStyle(.tint)
              Text(scanning ? "Camera unavailable" : "Reading code…").foregroundStyle(.secondary)
              Spacer()
            }
            PhotosPicker(selection: $photo, matching: .images) {
              Label("Choose QR image", systemImage: "photo")
            }.disabled(!scanning)
          }
        }
        .padding(22)
        .navigationTitle("Connect a server")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
          ToolbarItem(placement: .cancellationAction) {
            Button("Cancel") {
              request?.cancel()
              dismiss()
            }
          }
        }
        .message($error, title: "Couldn’t connect to the server")
        .task {
          guard DataScannerViewController.isSupported else { return }
          if await AVCaptureDevice.requestAccess(for: .video) {
            camera = DataScannerViewController.isAvailable
          }
        }
        .onChange(of: photo) { _, choice in
          guard let choice, invite == nil else { return }
          scanning = false
          Task {
            defer {
              photo = nil
              scanning = true
            }
            do {
              guard let data = try await choice.loadTransferable(type: Data.self) else {
                throw ServerInvite.invalid
              }
              let text = try await Task.detached { try Self.decode(data) }.value
              read(text)
            } catch { self.error = ServerInvite.invalid.localizedDescription }
          }
        }
      }
    }
    .onDisappear { request?.cancel() }
  }

  nonisolated static func decode(_ data: Data) throws -> String {
    guard let image = CIImage(data: data),
      let scanner = CIDetector(
        ofType: CIDetectorTypeQRCode, context: CIContext(options: [.useSoftwareRenderer: true]),
        options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]),
      let results = scanner.features(in: image) as? [CIQRCodeFeature], results.count == 1,
      let text = results[0].messageString
    else { throw ServerInvite.invalid }
    return text
  }

  private func read(_ text: String) {
    guard invite == nil else { return }
    do { invite = try ServerInvite(text) } catch {
      retry = camera
      self.error = ServerInvite.invalid.localizedDescription
    }
  }

  private func confirm(_ invitation: ServerInvite) {
    guard !busy else { return }
    busy = true
    request = Task {
      defer { busy = false }
      do {
        let result = try await invitation.accept()
        try Task.checkCancellation()
        setup = result
      } catch {
        if !Task.isCancelled { self.error = ServerInvite.invalidReply.localizedDescription }
      }
    }
  }
}

private struct CodeCamera: UIViewControllerRepresentable {
  let receive: (String) -> Void
  let unavailable: () -> Void
  func makeCoordinator() -> Reader { Reader(self) }
  func makeUIViewController(context: Context) -> DataScannerViewController {
    let scanner = DataScannerViewController(
      recognizedDataTypes: [.barcode(symbologies: [.qr])],
      recognizesMultipleItems: false, isHighlightingEnabled: true)
    scanner.delegate = context.coordinator
    Task { @MainActor in
      do { try scanner.startScanning() } catch { unavailable() }
    }
    return scanner
  }
  func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {}
  static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Reader) {
    scanner.stopScanning()
  }
  final class Reader: DataScannerViewControllerDelegate {
    let owner: CodeCamera
    init(_ owner: CodeCamera) { self.owner = owner }
    func dataScanner(
      _ scanner: DataScannerViewController, didAdd items: [RecognizedItem],
      allItems: [RecognizedItem]
    ) {
      guard case .barcode(let code) = items.first, let text = code.payloadStringValue else {
        return
      }
      scanner.stopScanning()
      owner.receive(text)
    }
    func dataScanner(
      _ scanner: DataScannerViewController,
      becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable
    ) {
      owner.unavailable()
    }
  }
}
