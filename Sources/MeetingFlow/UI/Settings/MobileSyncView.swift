import SwiftUI
import CoreImage
import CoreImage.CIFilterBuiltins

public struct MobileSyncView: View {
    @ObservedObject private var server = LocalWebServer.shared
    @AppStorage("companionModeEnabled") private var isCompanionEnabled: Bool = false
    
    public init() {}
    
    public var body: some View {
        VStack(alignment: .leading, spacing: 32) {
            ModernSettingsSection("Mobile Sync", icon: "iphone.and.arrow.forward") {
                VStack(alignment: .leading, spacing: 16) {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Stealth Mirroring")
                                .font(.system(size: 13, weight: .medium))
                            Text("Move AI solutions to your phone for total discretion.")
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
                                if enabled { server.start() } else { server.stop() }
                            }
                    }
                    
                    if isCompanionEnabled {
                        Divider().opacity(0.3)
                        
                        if server.isRunning, let url = server.localURL {
                            VStack(spacing: 16) {
                                if let qrImage = generateQRCode(from: url.absoluteString) {
                                    Image(nsImage: qrImage)
                                        .interpolation(.none)
                                        .resizable()
                                        .scaledToFit()
                                        .frame(width: 140, height: 140)
                                        .padding(12)
                                        .background(.white)
                                        .clipShape(RoundedRectangle(cornerRadius: 12))
                                        .shadow(color: .black.opacity(0.1), radius: 8, y: 2)
                                        .frame(maxWidth: .infinity)
                                }
                                
                                Button("Copy Connection Link") {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(url.absoluteString, forType: .string)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                
                                HStack(spacing: 8) {
                                    Circle()
                                        .fill(server.connectedDevices > 0 ? Color.statusSuccess : Color.secondary.opacity(0.4))
                                        .frame(width: 6, height: 6)
                                    Text(server.connectedDevices == 0 ? "No devices connected" : "\(server.connectedDevices) connected")
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(server.connectedDevices > 0 ? .primary : .secondary)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(Color(nsColor: .controlBackgroundColor))
                                .clipShape(Capsule())
                            }
                        } else {
                            ProgressView()
                                .controlSize(.small)
                                .frame(maxWidth: .infinity)
                        }
                    }
                }
            }
            
            // Helpful Guide
            ModernSettingsSection("Quick Start Guide", icon: "questionmark.circle") {
                VStack(alignment: .leading, spacing: 12) {
                    guideStep(number: 1, text: "Enable Stealth Mirroring above.")
                    guideStep(number: 2, text: "Wait for the QR code to appear.")
                    guideStep(number: 3, text: "Scan it with your phone's camera.")
                    guideStep(number: 4, text: "Keep the page open to see live hints.")
                }
            }
        }
    }
    
    private func guideStep(number: Int, text: String) -> some View {
        HStack(spacing: 12) {
            Text("\(number)")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 18, height: 18)
                .background(Circle().fill(Color.accentColor))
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
