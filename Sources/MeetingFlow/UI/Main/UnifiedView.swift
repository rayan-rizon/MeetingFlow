import SwiftUI
import Combine

/// Master view that combines the Control Bar and Transcript Overlay into a single unified interface.
struct UnifiedView: View {
    @Environment(\.colorScheme) var colorScheme
    @State private var showTranscript: Bool = false
    @ObservedObject private var sttService = STTService.shared
    @State private var isResizing: Bool = false
    @State private var isHandleHovered: Bool = false
    @AppStorage("overlayOpacity") private var overlayOpacity: Double = 0.95
    @AppStorage("isControlBarMinimized") private var isMinimized: Bool = false
    
    var body: some View {
        VStack(spacing: 0) {
            // ── Error/Warning Banner ──────────────────────────
            if let error = sttService.errorMessage {
                WarningBannerView(message: error, isError: true, settingsTab: "Audio & Models") {
                    withAnimation(.easeOut(duration: 0.2)) { sttService.errorMessage = nil }
                }
            } else if let warning = sttService.warningMessage {
                WarningBannerView(message: warning, isError: false, settingsTab: "Audio & Models") {
                    withAnimation(.easeOut(duration: 0.2)) { sttService.warningMessage = nil }
                }
            }

            // ── Top Control Bar ──────────────────────────────────
            ControlBarView(isTranscriptVisible: showTranscript)
                .zIndex(1) // Keep bar on top
            
            // ── Transcript Overlay (Collapsible) ─────────────────
            if showTranscript {
                OverlayView()
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .padding(.top, 0) // Perfectly unified gap
            }
        }
        .background(
            ZStack {
                backgroundShape
                    .fill(isResizing ? Color.primary.opacity(0.12) : Color.clear)
                
                if !isResizing {
                    if colorScheme == .dark {
                        backgroundShape
                            .fill(.thinMaterial)
                        backgroundShape
                            .fill(Color.black.opacity(0.34))
                        backgroundShape
                            .fill(liquidSweepGradient)
                        backgroundShape
                            .fill(liquidEdgeGradient)
                    } else {
                        backgroundShape
                            .fill(.thinMaterial)
                        backgroundShape
                            .fill(Color.white.opacity(0.24))
                        backgroundShape
                            .fill(liquidSweepGradient)
                        backgroundShape
                            .fill(liquidEdgeGradient)
                    }

                    if showTranscript {
                        backgroundShape
                            .fill(
                                LinearGradient(
                                    colors: [
                                        Color.primary.opacity(colorScheme == .light ? 0.015 : 0.025),
                                        Color.clear
                                    ],
                                    startPoint: .bottom,
                                    endPoint: .center
                                )
                            )
                    }
                } else {
                    if colorScheme == .light {
                        backgroundShape
                            .fill(Color.white.opacity(0.34))
                    }
                }
            }
            .opacity(overlayOpacity)
        )
        .clipShape(backgroundShape)
        .overlay(
            Group {
                if showTranscript {
                    if colorScheme == .dark {
                        // Deep glass specular highlights
                        backgroundShape
                            .stroke(
                                LinearGradient(
                                    colors: [
                                        Color.white.opacity(0.35),
                                        Color.white.opacity(0.02),
                                        Color.white.opacity(0.1)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 1.0
                            )
                        // Beveled edge inner feeling
                        backgroundShape
                            .stroke(
                                LinearGradient(
                                    colors: [Color.white.opacity(0.1), Color.clear],
                                    startPoint: .topLeading,
                                    endPoint: .center
                                ),
                                lineWidth: 2.5
                            )
                    } else {
                        // Liquid white edge - Specular Top
                        backgroundShape
                            .stroke(
                                LinearGradient(
                                    colors: [
                                        Color.white.opacity(0.92),
                                        Color.white.opacity(0.18),
                                        Color.primary.opacity(0.08)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 1.2
                            )
                        // Edge inner glow (3D effect)
                        backgroundShape
                            .stroke(
                                LinearGradient(
                                    colors: [Color.white.opacity(0.4), Color.clear],
                                    startPoint: .topLeading,
                                    endPoint: .center
                                ),
                                lineWidth: 3.0
                            )
                            .shadow(color: Color.black.opacity(0.10), radius: 2, x: 0, y: 1)
                    }
                }
            }
            .opacity(overlayOpacity)
        )
        .onReceive(NotificationCenter.default.publisher(for: .toggleTranscript)) { _ in
            withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) {
                showTranscript.toggle()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .showTranscript)) { _ in
            withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) {
                showTranscript = true
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .hideTranscript)) { _ in
            withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) {
                showTranscript = false
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .overlay(
            Group {
                if showTranscript {
                    VStack {
                        Spacer()
                        HStack {
                            Spacer()
                            ResizeHandle(isHovered: isHandleHovered)
                                .overlay(WindowResizeHandleRepresentable(isResizing: $isResizing, isHovered: $isHandleHovered))
                        }
                    }
                }
            }
        )
    }
    
    @ViewBuilder
    private var backgroundShape: some Shape {
        RoundedRectangle(cornerRadius: showTranscript ? 22 : (isMinimized ? 18 : 28), style: .continuous)
    }

    private var liquidSweepGradient: LinearGradient {
        LinearGradient(
            colors: [
                Color.white.opacity(colorScheme == .light ? 0.46 : 0.12),
                Color.white.opacity(colorScheme == .light ? 0.18 : 0.05),
                Color.brandOrange.opacity(colorScheme == .light ? 0.045 : 0.025),
                Color.primary.opacity(colorScheme == .light ? 0.025 : 0.045)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    private var liquidEdgeGradient: LinearGradient {
        LinearGradient(
            colors: [
                Color.white.opacity(colorScheme == .light ? 0.55 : 0.16),
                Color.clear,
                Color.white.opacity(colorScheme == .light ? 0.10 : 0.04)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }
}

// MARK: - Handcrafted Resize Handle
struct ResizeHandle: View {
    let isHovered: Bool
    
    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            // Hit area (invisible but large)
            Color.clear
                .frame(width: 40, height: 40)
                .contentShape(Rectangle())

            // Three standard diagonal ridgeline effect
            ZStack(alignment: .bottomTrailing) {
                // Subtle glow on hover
                if isHovered {
                    Color.brandOrange.opacity(0.18)
                        .frame(width: 28, height: 28)
                        .blur(radius: 8)
                        .transition(.opacity)
                }

                Path { path in
                    let spacing: CGFloat = 4.0
                    for i in 0..<3 {
                        let offset = CGFloat(i) * spacing
                        path.move(to: CGPoint(x: 20 - offset, y: 20))
                        path.addLine(to: CGPoint(x: 20, y: 20 - offset))
                    }
                }
                .stroke(isHovered ? Color.brandOrange : Color.adaptiveInteractive, 
                        style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                .frame(width: 20, height: 20)
            }
            .padding(10)
        }
        .animation(.spring(response: 0.3), value: isHovered)
    }
}

// Removed ResizeCursorModifier as cursor is now handled by NSView layer


// MARK: - AppKit Resize Handle

struct WindowResizeHandleRepresentable: NSViewRepresentable {
    @Binding var isResizing: Bool
    @Binding var isHovered: Bool
    
    func makeNSView(context: Context) -> ResizeHandleNSView {
        let view = ResizeHandleNSView()
        view.onResizeStateChanged = { isResizing in
            self.isResizing = isResizing
        }
        view.onHoverChanged = { isHovered in
            self.isHovered = isHovered
        }
        return view
    }
    
    func updateNSView(_ nsView: ResizeHandleNSView, context: Context) {}
}

class ResizeHandleNSView: NSView {
    var onResizeStateChanged: ((Bool) -> Void)?
    var onHoverChanged: ((Bool) -> Void)?
    
    private var initialFrame: NSRect = .zero
    private var initialLocation: NSPoint = .zero
    private var trackingArea: NSTrackingArea?
    private var isCursorPushed = false

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let options: NSTrackingArea.Options = [.mouseEnteredAndExited, .activeAlways, .enabledDuringMouseDrag]
        let area = NSTrackingArea(rect: bounds, options: options, owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        onHoverChanged?(true)
        if !isCursorPushed {
            NSCursor.crosshair.push() // Diagonal resize indicator
            isCursorPushed = true
        }
    }

    override func mouseExited(with event: NSEvent) {
        onHoverChanged?(false)
        if isCursorPushed {
            NSCursor.pop()
            isCursorPushed = false
        }
    }
    
    deinit {
        if isCursorPushed {
            NSCursor.pop()
        }
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override var mouseDownCanMoveWindow: Bool { false }
    
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        return true
    }

    override func mouseDown(with event: NSEvent) {
        guard let window = self.window else { return }
        
        onResizeStateChanged?(true)
        
        initialFrame = window.frame
        initialLocation = NSEvent.mouseLocation
        
        // Use a dedicated event tracking loop for maximum performance and minimal jitter
        var keepGoing = true
        while keepGoing {
            guard let nextEvent = window.nextEvent(matching: [.leftMouseUp, .leftMouseDragged], 
                                                  until: .distantFuture, 
                                                  inMode: .eventTracking, 
                                                  dequeue: true) else { continue }
            
            switch nextEvent.type {
            case .leftMouseDragged:
                let currentLocation = NSEvent.mouseLocation
                let dx = currentLocation.x - initialLocation.x
                let dy = currentLocation.y - initialLocation.y
                
                var newFrame = initialFrame
                newFrame.size.width = max(680, min(1200, initialFrame.width + dx))
                let computedHeight = initialFrame.height - dy
                newFrame.size.height = max(250, min(1000, computedHeight))
                newFrame.origin.y = initialFrame.maxY - newFrame.size.height
                
                window.setFrame(newFrame, display: false, animate: false)
                window.invalidateShadow()
                
            case .leftMouseUp:
                keepGoing = false
                UserDefaults.standard.set(Double(window.frame.width), forKey: "overlayWidth")
                UserDefaults.standard.set(Double(window.frame.height), forKey: "overlayHeight")
                onResizeStateChanged?(false)
                
            default:
                break
            }
        }
    }
}
