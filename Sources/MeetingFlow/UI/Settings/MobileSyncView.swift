import SwiftUI
import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins

public struct MobileSyncView: View {
    @ObservedObject private var server = LocalWebServer.shared
    @AppStorage("companionModeEnabled") private var isCompanionEnabled: Bool = false

    @State private var cachedQRImage: NSImage?
    @State private var cachedURLString: String?
    @State private var hasCopied: Bool = false

    public init() {}

    public var body: some View {
        VStack(alignment: .leading, spacing: 32) {
            // MARK: - Stealth Mirroring Control
            ModernSettingsSection("Stealth Mirroring", icon: "iphone.and.arrow.forward") {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(alignment: .center) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Enable Phone Companion")
                                .font(.system(size: 13, weight: .semibold))
                            Text("Opens a private local server to mirror live hints to any mobile browser.")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Toggle("", isOn: $isCompanionEnabled)
                            .toggleStyle(.switch)
                            .labelsHidden()
                            .accessibilityLabel("Stealth Mirroring")
                            .accessibilityHint("Start or stop the local companion connection")
                            .onChange(of: isCompanionEnabled) { _, enabled in
                                if enabled {
                                    server.start()
                                } else {
                                    server.stop()
                                }
                            }

                        Text("Local network only. A new pairing link is generated each time you enable the companion.")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if isCompanionEnabled {
                        Divider().opacity(0.4)

                        if server.isRunning, let url = server.localURL {
                            VStack(spacing: 20) {
                                // QR Code Display Card
                                ZStack {
                                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                                        .fill(Color.white)
                                        .shadow(color: Color.black.opacity(0.15), radius: 12, y: 4)

                                    if let qr = qrImage(for: url.absoluteString) {
                                        Image(nsImage: qr)
                                            .interpolation(.none)
                                            .resizable()
                                            .scaledToFit()
                                            .padding(14)
                                    } else {
                                        ProgressView()
                                            .controlSize(.small)
                                    }
                                }
                                .frame(width: 170, height: 170)
                                .frame(maxWidth: .infinity)
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel("Phone companion QR code")
                                .accessibilityHint("Scan this code on a trusted device connected to the same local network")

                                Text("Scan only on a trusted Wi-Fi network. Turning off Phone Companion invalidates this link.")
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(.secondary)
                                    .multilineTextAlignment(.center)
                                    .frame(maxWidth: 300)

                                // Action Buttons
                                HStack(spacing: 12) {
                                    Button {
                                        copyConnectionLink(url.absoluteString)
                                    } label: {
                                        Label(
                                            hasCopied ? "Link Copied!" : "Copy Link",
                                            systemImage: hasCopied ? "checkmark" : "doc.on.doc"
                                        )
                                        .font(.system(size: 12, weight: .medium))
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .tint(hasCopied ? Color.statusSuccess : Color.brandOrange)
                                    .controlSize(.regular)

                                    Button {
                                        NSWorkspace.shared.open(url)
                                    } label: {
                                        Label("Open in Browser", systemImage: "safari")
                                            .font(.system(size: 12, weight: .medium))
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.regular)
                                }

                                // Live Connection & Network Badge
                                HStack(spacing: 14) {
                                    HStack(spacing: 6) {
                                        Circle()
                                            .fill(server.connectedDevices > 0 ? Color.statusSuccess : Color.brandOrange)
                                            .frame(width: 7, height: 7)
                                        Text(server.connectedDevices == 0 ? "Waiting for phone" : "\(server.connectedDevices) Phone\(server.connectedDevices == 1 ? "" : "s") Connected")
                                            .font(.system(size: 11, weight: .semibold))
                                            .foregroundStyle(server.connectedDevices > 0 ? Color.statusSuccess : .secondary)
                                    }

                                    Divider()
                                        .frame(height: 12)

                                        Text(url.host.map { "Local address: \($0)" } ?? "Ready")
                                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 6)
                                .background(Color(nsColor: .controlBackgroundColor).opacity(0.8))
                                .clipShape(Capsule())
                                .overlay {
                                    Capsule()
                                        .stroke(Color.settingsStroke, lineWidth: 0.5)
                                }
                            }
                            .padding(.top, 4)
                            .onAppear {
                                updateQRCode(for: url.absoluteString)
                            }
                            .onChange(of: server.localURL) { _, newURL in
                                if let newURL {
                                    updateQRCode(for: newURL.absoluteString)
                                }
                            }
                        } else {
                            HStack(spacing: 10) {
                                ProgressView()
                                    .controlSize(.small)
                                Text("Starting local server…")
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 20)
                        }
                    }
                }
            }

            // MARK: - Privacy & Security Highlights
            ModernSettingsSection("Security & Privacy", icon: "lock.shield.fill") {
                HStack(spacing: 24) {
                    securityFeature(
                        icon: "wifi",
                        title: "100% Local Network",
                        description: "Never routes through any external cloud server or relay."
                    )
                    securityFeature(
                        icon: "key.fill",
                        title: "Authenticated Pairing",
                        description: "HMAC-SHA256 token verification on every WebSocket frame."
                    )
                    securityFeature(
                        icon: "eye.slash.fill",
                        title: "Zero Log Footprint",
                        description: "Turning it off closes connections and clears the pairing credentials."
                    )
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            // MARK: - Quick Start Guide
            ModernSettingsSection("Quick Start Guide", icon: "questionmark.circle") {
                VStack(alignment: .leading, spacing: 14) {
                    guideStep(
                        number: 1,
                        icon: "switch.2",
                        title: "Turn on Stealth Mirroring",
                        detail: "Toggle the switch above to activate the local connection."
                    )
                    guideStep(
                        number: 2,
                        icon: "qrcode.viewfinder",
                        title: "Scan the QR Code",
                        detail: "Point your phone's camera at the QR code and open the link."
                    )
                    guideStep(
                        number: 3,
                        icon: "sparkles",
                        title: "Receive Real-time Answers",
                        detail: "Keep the page open to view live streaming suggestions during your meeting."
                    )
                }
            }
        }
        .onAppear {
            if isCompanionEnabled && !server.isRunning {
                server.start()
            }
        }
    }

    // MARK: - Helpers

    private func copyConnectionLink(_ urlString: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(urlString, forType: .string)
        withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
            hasCopied = true
        }
        Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            await MainActor.run {
                withAnimation {
                    hasCopied = false
                }
            }
        }
    }

    private func qrImage(for urlString: String) -> NSImage? {
        if cachedURLString == urlString, let cached = cachedQRImage {
            return cached
        }
        updateQRCode(for: urlString)
        return cachedQRImage
    }

    private func updateQRCode(for string: String) {
        guard cachedURLString != string else { return }
        cachedURLString = string

        guard let data = string.data(using: .utf8) else { return }
        let filter = CIFilter.qrCodeGenerator()
        filter.setValue(data, forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let ciImage = filter.outputImage else { return }

        let transform = CGAffineTransform(scaleX: 10, y: 10)
        let scaled = ciImage.transformed(by: transform)
        let rep = NSCIImageRep(ciImage: scaled)
        let nsImage = NSImage(size: rep.size)
        nsImage.addRepresentation(rep)

        self.cachedQRImage = nsImage
    }

    private func securityFeature(icon: String, title: String, description: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.brandOrange)
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.primary)
            }
            Text(description)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func guideStep(number: Int, icon: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            ZStack {
                Circle()
                    .fill(Color.brandOrange.opacity(0.15))
                    .frame(width: 26, height: 26)
                Text("\(number)")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Color.brandOrange)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Image(systemName: icon)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text(title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.primary)
                }

                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
    }
}
