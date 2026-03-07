import SwiftUI
import CoreImage
import CoreImage.CIFilterBuiltins

// MARK: - MobileSyncSettingsView

/// Settings tab for the Mobile Sync feature.
/// Displays a QR code linking to the local WebSocket server and
/// allows the user to enable/disable Mobile Sync.
struct MobileSyncSettingsView: View {

    @ObservedObject private var server = LocalWebServer.shared
    @AppStorage("companionModeEnabled") private var isEnabled: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {

            // Toggle Header
            ModernSettingsSection("Mobile Sync", icon: "iphone.and.arrow.forward") {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Stealth Mirroring")
                                .font(.system(size: 13, weight: .medium))
                            Text("Move AI solutions to your phone for total discretion. Invisible to screen-sharing.")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Toggle("", isOn: $isEnabled)
                            .toggleStyle(.switch)
                            .labelsHidden()
                            .onChange(of: isEnabled) { enabled in
                                if enabled {
                                    server.start()
                                } else {
                                    server.stop()
                                }
                            }
                    }
                }
            }

            // QR Code + Status (only when running)
            if server.isRunning, let url = server.localURL {
                ModernSettingsSection("Scan to Connect", icon: "qrcode") {
                    VStack(spacing: 20) {

                        // QR Code
                        if let qrImage = generateQRCode(from: url.absoluteString) {
                            Image(nsImage: qrImage)
                                .interpolation(.none)
                                .resizable()
                                .scaledToFit()
                                .frame(width: 180, height: 180)
                                .padding(16)
                                .background(.white)
                                .clipShape(RoundedRectangle(cornerRadius: 16))
                                .shadow(color: .black.opacity(0.2), radius: 12, y: 4)
                                .frame(maxWidth: .infinity)
                        }

                        // URL label
                        VStack(spacing: 6) {
                            Text(url.absoluteString)
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                                .textSelection(.enabled)

                            Button("Copy Link") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(url.absoluteString, forType: .string)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }

                        // Safari HTTPS-Only warning
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 6) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(.orange)
                                    .font(.system(size: 12))
                                Text("Safari Users")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(.orange)
                            }
                            Text("If Safari shows a connection error, you need to disable HTTPS-Only Mode:")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                            Text("Settings \u{2192} Apps \u{2192} Safari \u{2192} Advanced \u{2192} HTTPS-Only Mode \u{2192} OFF")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.primary)
                            Text("Chrome works without any setup.")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        .padding(12)
                        .background(Color.orange.opacity(0.08))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10)
                                .stroke(Color.orange.opacity(0.25), lineWidth: 1)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 10))

                        // Live device badge
                        HStack(spacing: 8) {
                            Circle()
                                .fill(server.connectedDevices > 0 ? Color.green : Color.secondary.opacity(0.4))
                                .frame(width: 8, height: 8)
                                .shadow(color: server.connectedDevices > 0 ? .green : .clear, radius: 4)

                            Text(server.connectedDevices == 0
                                 ? "No devices connected"
                                 : "\(server.connectedDevices) device\(server.connectedDevices == 1 ? "" : "s") connected")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(server.connectedDevices > 0 ? .primary : .secondary)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(.thinMaterial)
                        .clipShape(Capsule())
                    }
                }
            } else if isEnabled && !server.isRunning {
                // Starting up
                ModernSettingsSection("Starting Server\u{2026}", icon: "arrow.triangle.2.circlepath") {
                    HStack(spacing: 12) {
                        ProgressView()
                            .controlSize(.small)
                        Text("Starting local companion server\u{2026}")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                }
            }

            // How it works
            ModernSettingsSection("How It Works", icon: "info.circle") {
                VStack(alignment: .leading, spacing: 10) {
                    howItWorksRow(number: "1", text: "Enable Mobile Sync above.")
                    howItWorksRow(number: "2", text: "Scan the QR code with your phone camera.")
                    howItWorksRow(number: "3", text: "Browser opens the sync page \u{2014} no app needed.")
                    howItWorksRow(number: "4", text: "AI hints stream live to your phone as the interviewer speaks.")
                    Text("\u{26A0}\u{FE0F} Both devices must be on the same Wi-Fi network.")
                        .font(.system(size: 11))
                        .foregroundStyle(.orange)
                        .padding(.top, 4)
                }
            }
        }
        .onAppear {
            // Sync state: if user previously enabled and relaunched app
            if isEnabled && !server.isRunning {
                server.start()
            }
        }
    }

    // MARK: - Helpers

    private func howItWorksRow(number: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(number)
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .frame(width: 18, height: 18)
                .background(Color.accentColor)
                .clipShape(Circle())
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
    }

    private func generateQRCode(from string: String) -> NSImage? {
        let data = string.data(using: .utf8)
        let filter = CIFilter.qrCodeGenerator()
        filter.setValue(data, forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")

        guard let ciImage = filter.outputImage else { return nil }

        let transform = CGAffineTransform(scaleX: 10, y: 10)
        let scaled = ciImage.transformed(by: transform)

        let rep = NSCIImageRep(ciImage: scaled)
        let nsImage = NSImage(size: rep.size)
        nsImage.addRepresentation(rep)
        return nsImage
    }
}

#Preview {
    MobileSyncSettingsView()
        .frame(width: 550)
        .padding(32)
}
