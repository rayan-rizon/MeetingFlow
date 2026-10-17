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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init() {}

    public var body: some View {
        SettingsPageSections(spacing: 32) {
            // MARK: - Phone Companion Control
            // One name for the feature everywhere ("Phone Companion"); the page,
            // section, switch and guide used to call it three different things.
            // "Connection", not "Phone Companion": the page header above
            // already says that, and the two titles stacked read as a stutter.
            ModernSettingsSection("Connection", icon: "iphone.and.arrow.forward") {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(alignment: .center) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Turn On Phone Companion")
                                .font(.system(size: 13, weight: .semibold))
                            Text("Shows live answers in your phone's browser. Your phone must be on the same Wi-Fi as this Mac; a new link is made each time you turn it on.")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 16)
                        // The switch sits at the trailing edge like every other
                        // switch in Settings, not in the middle of the row.
                        Toggle("", isOn: $isCompanionEnabled)
                            .toggleStyle(.switch)
                            .labelsHidden()
                            .accessibilityLabel("Phone Companion")
                            .accessibilityHint("Start or stop the local companion connection")
                            .onChange(of: isCompanionEnabled) { _, enabled in
                                if enabled {
                                    server.start()
                                } else {
                                    server.stop()
                                }
                            }
                    }

                    if isCompanionEnabled {
                        companionReady
                            .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.97, anchor: .top)))
                    } else {
                        // Where the code will appear, so the page says what
                        // happens next instead of ending at a switch.
                        HStack(spacing: 14) {
                            Image(systemName: "qrcode")
                                .font(.system(size: 34, weight: .light))
                                .foregroundStyle(.tertiary)
                                .frame(width: 64, height: 64)
                                .background(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(Color.primary.opacity(0.16), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                                )
                            Text("Turn on Phone Companion and a QR code appears here. Scan it with your phone's camera.")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .accessibilityElement(children: .combine)
                        .transition(.opacity)
                    }
                }
                // One easing for the whole reveal: the switch, the card growing
                // and the code arriving read as a single motion.
                .animation(reduceMotion ? .easeOut(duration: 0.15) : Self.reveal, value: isCompanionEnabled)
                .animation(reduceMotion ? nil : Self.reveal, value: server.isRunning)
            }

            // MARK: - Privacy & Security Highlights
            ModernSettingsSection("Security & Privacy", icon: "lock.shield.fill") {
                HStack(spacing: 24) {
                    securityFeature(
                        icon: "wifi",
                        title: "Stays on your Wi-Fi",
                        description: "Your Mac talks to your phone directly. Nothing goes through our servers."
                    )
                    securityFeature(
                        icon: "key.fill",
                        title: "Only your phone",
                        description: "Each link carries a private key, so other devices on the network can't read it."
                    )
                    securityFeature(
                        icon: "eye.slash.fill",
                        title: "Gone when off",
                        description: "Turning it off disconnects the phone and the old link stops working."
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
                        title: "Turn on Phone Companion",
                        detail: "Use the switch above. Your phone and Mac must be on the same Wi-Fi."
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
                        title: "Read answers on your phone",
                        detail: "Keep the page open during the meeting; answers appear as they're written."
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

    /// Strong ease-out (0.23, 1, 0.32, 1), 280 ms: the card opens fast and
    /// settles, instead of three separate jumps (placeholder out, "Starting…"
    /// row in, then the QR card replacing it at a different height).
    private static let reveal = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.28)

    /// The same layout while the server starts and once it runs, so only the
    /// code inside the card changes; nothing below it moves.
    private var companionReady: some View {
        let url = server.isRunning ? server.localURL : nil
        return VStack(spacing: 20) {
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color.white)
                    .shadow(color: Color.black.opacity(0.15), radius: 12, y: 4)

                if let url, let qr = qrImage(for: url.absoluteString) {
                    Image(nsImage: qr)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                        .padding(14)
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.96)))
                } else {
                    ProgressView()
                        .controlSize(.small)
                        .tint(.black.opacity(0.5))
                        .transition(.opacity)
                }
            }
            .frame(width: 170, height: 170)
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(url == nil ? "Preparing QR code" : "Phone companion QR code")
            .accessibilityHint("Scan this code on a trusted device connected to the same local network")

            Text("Scan only on a trusted Wi-Fi network. Turning off Phone Companion invalidates this link.")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 300)

            // Both actions share the capsule shape; Copy is the primary one.
            HStack(spacing: 12) {
                Button {
                    if let url { copyConnectionLink(url.absoluteString) }
                } label: {
                    Label(
                        hasCopied ? "Link Copied" : "Copy Link",
                        systemImage: hasCopied ? "checkmark" : "doc.on.doc"
                    )
                    .contentTransition(.opacity)
                }
                .buttonStyle(.pillProminent)

                Button {
                    if let url { NSWorkspace.shared.open(url) }
                } label: {
                    Label("Open in Browser", systemImage: "safari")
                }
                .buttonStyle(.pill)
            }
            .disabled(url == nil)

            HStack(spacing: 14) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(server.connectedDevices > 0 ? Color.statusSuccess : Color.statusWarning)
                        .frame(width: 7, height: 7)
                    Text(url == nil ? "Starting…" : (server.connectedDevices == 0 ? "Waiting for phone" : "\(server.connectedDevices) Phone\(server.connectedDevices == 1 ? "" : "s") Connected"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(server.connectedDevices > 0 ? Color.statusSuccess : .secondary)
                }

                if let host = url?.host {
                    Divider().frame(height: 12)
                    Text("Local address: \(host)")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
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
        .onChange(of: server.localURL) { _, newURL in
            if let newURL { updateQRCode(for: newURL.absoluteString) }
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
                    .foregroundStyle(.secondary)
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
