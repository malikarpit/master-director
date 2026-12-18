import SwiftUI
import CoreImage.CIFilterBuiltins

/// HUD presenting a local network QR code and URL for zero-install mobile and web monitoring.
public struct RemoteWebPreviewHUD: View {
    public let localMonitoringURL: URL
    public let activeViewersCount: Int

    public init(localMonitoringURL: URL = URL(string: "http://127.0.0.1:8080/monitor")!, activeViewersCount: Int = 1) {
        self.localMonitoringURL = localMonitoringURL
        self.activeViewersCount = activeViewersCount
    }

    public var body: some View {
        VStack(spacing: 12) {
            HStack {
                Image(systemName: "iphone.radiowaves.left.and.right")
                    .foregroundColor(.accentColor)
                Text("REMOTE WEB MONITOR")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                Spacer()
                HStack(spacing: 4) {
                    Circle()
                        .fill(Color.green)
                        .frame(width: 6, height: 6)
                    Text("\(activeViewersCount) VIEWING")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundColor(.secondary)
                }
            }

            HStack(spacing: 16) {
                // QR Code Display
                if let qrImage = generateQRCode(from: localMonitoringURL.absoluteString) {
                    Image(decorative: qrImage, scale: 1.0)
                        .interpolation(.none)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 84, height: 84)
                        .background(Color.white)
                        .cornerRadius(6)
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("Scan with iPhone / iPad or visit:")
                        .font(.caption)
                        .foregroundColor(.secondary)

                    Text(localMonitoringURL.absoluteString)
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundColor(.cyan)
                        .textSelection(.enabled)

                    Text("Zero-install WebRTC live audio/video feed")
                        .font(.system(size: 9))
                        .foregroundColor(.gray)
                }
            }
        }
        .padding(12)
        .background(Color.black.opacity(0.3))
        .cornerRadius(8)
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.white.opacity(0.1), lineWidth: 1))
    }

    private func generateQRCode(from string: String) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.setValue(Data(string.utf8), forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")

        let context = CIContext()
        if let outputImage = filter.outputImage {
            return context.createCGImage(outputImage, from: outputImage.extent)
        }
        return nil
    }
}
