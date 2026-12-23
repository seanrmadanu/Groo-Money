import SwiftUI
import AVFoundation
import VisionKit

/// Reads the QR code a computer shows. Asks for the camera only when this screen opens.
struct QRCodeScanner: View {
    @Environment(\.scenePhase) private var phase
    @State private var access = AVAuthorizationStatus.notDetermined
    @State private var broken = false
    var found: (String) -> Void
    var body: some View {
        Group {
            if broken || !DataScannerViewController.isSupported {
                note("The camera can’t scan here", "Enter the code shown under the QR code instead.")
            } else if access == .authorized {
                QRCodeCamera(found: found, failed: { broken = true })
            } else if access == .denied {
                VStack(spacing: 4) {
                    note("Camera access is off", "Turn it on in iPhone Settings, or enter the code instead.")
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    }.buttonStyle(.borderless).fontWeight(.semibold).padding(.bottom, 20)
                }
            } else if access == .restricted {
                note("Camera access is restricted", "Enter the code shown under the QR code instead.")
            } else { ProgressView() }
        }.frame(maxWidth: .infinity, minHeight: 320)
            .background(Ink.periodControl, in: RoundedRectangle(cornerRadius: 22))
            .clipShape(RoundedRectangle(cornerRadius: 22))
            .task { await askForCamera() }
            .onChange(of: phase) { _, value in if value == .active { Task { await askForCamera() } } }
    }
    private func note(_ title: String, _ detail: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "qrcode.viewfinder").font(.largeTitle).foregroundStyle(Ink.muted).accessibilityHidden(true)
            Text(title).font(.headline).foregroundStyle(Ink.heading)
            Text(detail).font(.subheadline).foregroundStyle(Ink.muted)
        }.multilineTextAlignment(.center).padding(20)
    }
    private func askForCamera() async {
        guard DataScannerViewController.isSupported else { return }
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        if status == .notDetermined { access = await AVCaptureDevice.requestAccess(for: .video) ? .authorized : .denied }
        else { access = status }
    }
}

private struct QRCodeCamera: UIViewControllerRepresentable {
    var found: (String) -> Void
    var failed: () -> Void
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])], isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        return scanner
    }
    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {
        context.coordinator.parent = self
        guard !scanner.isScanning else { return }
        do { try scanner.startScanning() } catch { Task { @MainActor in failed() } }
    }
    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) { scanner.stopScanning() }

    @MainActor final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        var parent: QRCodeCamera
        init(_ parent: QRCodeCamera) { self.parent = parent }
        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            for case .barcode(let code) in addedItems { if let text = code.payloadStringValue { parent.found(text); return } }
        }
        func dataScanner(_ dataScanner: DataScannerViewController, becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) { parent.failed() }
    }
}
