import AppKit
import SwiftUI
import Carbon.HIToolbox
import Combine

/// Manages the single unified window containing both the Control Bar and Transcript.
public class UnifiedWindowController: NSWindowController {
    
    public static let shared: UnifiedWindowController = UnifiedWindowController()
    
    private var panel: NSPanel?
    private var hotKeyRef1: EventHotKeyRef?
    private var hotKeyRef2: EventHotKeyRef?
    private var hotKeyRefLeft: EventHotKeyRef?
    private var hotKeyRefRight: EventHotKeyRef?
    private var hotKeyRefUp: EventHotKeyRef?
    private var hotKeyRefDown: EventHotKeyRef?
    private var hotKeyRefCapture: EventHotKeyRef?
    private var eventHandlerRef: EventHandlerRef?
    private var cancellables = Set<AnyCancellable>()
    private var frameBeforeReport: NSRect?
    
    private init() {
        super.init(window: nil)
        subscribeToEvents()
        subscribeToSettings()
        subscribeToCodePanelToggle()
        subscribeToMinimize()
        subscribeToReportPresentation()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private class UnifiedPanel: NSPanel {
        override var canBecomeKey: Bool { return true }
        override var canBecomeMain: Bool { return true }
    }

    public func setup() {
        if UserDefaults.standard.double(forKey: "overlayWidth") >= 700 {
            UserDefaults.standard.set(540.0, forKey: "overlayWidth")
        }
        let view = UnifiedView()
        let hosting = NSHostingController(rootView: view)
        
        let panel = UnifiedPanel(
            contentRect: calculateInitialFrame(),
            styleMask: [.borderless, .nonactivatingPanel, .utilityWindow, .resizable],
            backing: .buffered,
            defer: false
        )
        
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false // Disable native shadow to remove the rectangular box frame
        panel.isMovableByWindowBackground = true
        panel.preservesContentDuringLiveResize = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        
        // Stealth mode: hide from screen capture/sharing/screenshots
        let stealthOn = UserDefaults.standard.bool(forKey: "isStealthMode")
        panel.sharingType = stealthOn ? .none : .readOnly
        
        panel.contentViewController = hosting
        self.panel = panel
        self.window = panel
        
        setupGlobalHotkey()
        
        AppLogger.ui.info("Unified window initialized — stealth=\(stealthOn)")
    }

    public func show() {
        // Re-verify position on show only when not expanded with transcript
        if let frame = panel?.frame, frame.height < 100 {
            panel?.setFrame(calculateInitialFrame(), display: true)
        }
        panel?.makeKeyAndOrderFront(nil)
        panel?.orderFrontRegardless()
    }

    public func toggleTranscript() {
        NotificationCenter.default.post(name: .toggleTranscript, object: nil)
    }

    public func showTranscript() {
        NotificationCenter.default.post(name: .showTranscript, object: nil)
    }

    // MARK: - Search Activation

    /// Makes the unified window key and activates the app so SwiftUI TextField receives keyboard focus.
    public func activateForSearch() {
        guard let panel = self.panel else { return }
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: - Settings Window Support

    /// Temporarily hide the floating panel when another window (like Settings) needs focus.
    /// This prevents the nonactivatingPanel from intercepting mouse/keyboard events.
    public func setInteractionEnabled(_ enabled: Bool) {
        guard let panel = self.panel else { return }

        if enabled {
            // Re-show the panel
            panel.ignoresMouseEvents = false
            panel.orderFront(nil)
            AppLogger.ui.info("Control panel interaction re-enabled")
        } else {
            // Hide the panel to prevent event interception
            panel.ignoresMouseEvents = true
            panel.orderOut(nil)
            AppLogger.ui.info("Control panel hidden for settings window")
        }
    }

    // MARK: - Global Hotkey

    // MARK: - Global Hotkey

    private func setupGlobalHotkey() {
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        
        let handler: EventHandlerUPP = { (nextHandler, theEvent, userData) -> OSStatus in
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(theEvent,
                                           EventParamName(kEventParamDirectObject),
                                           EventParamType(typeEventHotKeyID),
                                           nil,
                                           MemoryLayout<EventHotKeyID>.size,
                                           nil,
                                           &hotKeyID)
            
            AppLogger.ui.info("Carbon Handler Fired! Status: \(status), ID: \(hotKeyID.id)")
            
            if status == noErr {
                Task { @MainActor in
                    if hotKeyID.id == 1 {
                        UnifiedWindowController.shared.toggleTranscript()
                    } else if hotKeyID.id >= 3 && hotKeyID.id <= 6 {
                        UnifiedWindowController.shared.moveOverlay(direction: hotKeyID.id)
                    } else if hotKeyID.id == 7 {
                        // Screen Capture: ⌥⌘S
                        EventBus.shared.publish(.screenCaptureRequested)
                    }
                }
            }
            return noErr
        }
        
        InstallEventHandler(GetApplicationEventTarget(), handler, 1, &eventType, nil, &eventHandlerRef)
        
        // Option = 0x0800 (optionKey)
        let optionModifiers = UInt32(optionKey)
        let hotKeyID1 = EventHotKeyID(signature: 0x4D464831 /* MFH1 */, id: 1)
        RegisterEventHotKey(UInt32(kVK_Space),
                            optionModifiers,
                            hotKeyID1,
                            GetApplicationEventTarget(),
                            0,
                            &hotKeyRef1)
        
        // Option + Command modifiers (⌥⌘)
        let moveModifiers = UInt32(optionKey | cmdKey)
        
        // Left
        let idLeft = EventHotKeyID(signature: 0x4D4F5633, id: 3)
        RegisterEventHotKey(UInt32(123), moveModifiers, idLeft, GetApplicationEventTarget(), 0, &hotKeyRefLeft)
        
        // Right
        let idRight = EventHotKeyID(signature: 0x4D4F5634, id: 4)
        RegisterEventHotKey(UInt32(124), moveModifiers, idRight, GetApplicationEventTarget(), 0, &hotKeyRefRight)
        
        // Up
        let idUp = EventHotKeyID(signature: 0x4D4F5635, id: 5)
        RegisterEventHotKey(UInt32(126), moveModifiers, idUp, GetApplicationEventTarget(), 0, &hotKeyRefUp)
        
        // Down
        let idDown = EventHotKeyID(signature: 0x4D4F5636, id: 6)
        RegisterEventHotKey(UInt32(125), moveModifiers, idDown, GetApplicationEventTarget(), 0, &hotKeyRefDown)

        // Screen Capture: ⌥⌘S (kVK_ANSI_S = 1)
        let idCapture = EventHotKeyID(signature: 0x4D465343 /* MFSC */, id: 7)
        RegisterEventHotKey(UInt32(1), moveModifiers, idCapture, GetApplicationEventTarget(), 0, &hotKeyRefCapture)

        AppLogger.ui.info("Unified hotkeys registered using Carbon: ⌥Space, ⌥⌘+Arrows, ⌥⌘S")
    }
    
    // direction IDs: 3 = Left, 4 = Right, 5 = Up, 6 = Down
    private func moveOverlay(direction: UInt32) {
        guard let panel = self.panel else { return }
        var frame = panel.frame
        let step: CGFloat = 40.0
        
        AppLogger.ui.info("Moving overlay direction: \(direction) from frame: \(frame.debugDescription)")
        
        switch direction {
        case 3: frame.origin.x -= step // Left
        case 4: frame.origin.x += step // Right
        case 5: frame.origin.y += step // Up (origin is bottom-left)
        case 6: frame.origin.y -= step // Down
        default: break
        }
        
        panel.setFrame(frame, display: true, animate: true)
    }

    // MARK: - Event Subscriptions

    private func subscribeToEvents() {
        EventBus.shared.subscribe(filter: {
            switch $0 {
            case .overlayToggleRequested, .overlayShowRequested, .overlayHideRequested,
                 .responseComplete:
                return true
            default: return false
            }
        }) { [weak self] event in
            guard let self else { return }
            Task { @MainActor in
                switch event {
                case .overlayToggleRequested:    self.toggleTranscript()
                case .overlayShowRequested:      self.showTranscript()
                case .overlayHideRequested:      self.toggleTranscript() // Best effort
                case .responseComplete:          self.showTranscript()
                default: break
                }
            }
        }
        .store(in: &cancellables)
    }

    private func subscribeToSettings() {
        // Subscribe to UserDefaults changes using NotificationCenter
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .debounce(for: .milliseconds(100), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                self?.updateFromUserDefaults()
            }
            .store(in: &cancellables)
        
        // Initial load
        updateFromUserDefaults()
    }
    
    private func updateFromUserDefaults() {
        // We keep the window itself fully opaque (alphaValue=1) so that text and icons 
        // stay high-contrast even when the background glass is transparent.
        // The background opacity is now handled in UnifiedView using @AppStorage("overlayOpacity").
        panel?.alphaValue = 1.0
        
        let stealth = UserDefaults.standard.bool(forKey: "isStealthMode")
        panel?.sharingType = stealth ? .none : .readOnly
    }

    private func updateWidth(_ width: CGFloat) {
        guard let panel = self.panel else { return }
        var frame = panel.frame
        let diff = width - frame.width
        frame.origin.x -= diff / 2
        frame.size.width = width
        panel.setFrame(frame, display: true, animate: true)
    }

    private func calculateInitialFrame() -> NSRect {
        // Always prefer the primary screen (first in the array) for the main bar placement
        guard let screen = NSScreen.screens.first else { return NSRect(x: 100, y: 100, width: 540, height: 400) }
        let screenFrame = screen.visibleFrame
        
        // Width is ALWAYS the full expanded width — never changes with minimized state.
        // Only height varies: 36pt minimized, 56pt expanded.
        let savedWidth = UserDefaults.standard.double(forKey: "overlayWidth")
        let width: CGFloat = (savedWidth > 400 && savedWidth <= 600) ? CGFloat(savedWidth) : 540
        
        let isMinimized = UserDefaults.standard.bool(forKey: "isControlBarMinimized")
        let height: CGFloat = isMinimized ? 36 : 56
        
        // Explicitly calculate the Y coordinate relative to the top of the visible area
        // screenFrame.maxY is the top edge (just below menu bar)
        let xPos = screenFrame.origin.x + (screenFrame.width - width) / 2
        let yPos = screenFrame.maxY - height - 20
        
        return NSRect(x: xPos, y: yPos, width: width, height: height)
    }

    /// Expands or shrinks the window so when the code panel appears, the transcript isn't compressed.
    private func subscribeToCodePanelToggle() {
        NotificationCenter.default.publisher(for: .codePanelToggled)
            .compactMap { $0.object as? Bool }
            .sink { [weak self] isShowing in
                guard let self, let panel = self.panel else { return }
                var frame = panel.frame
                
                // When showing, expand window by ~280 downwards. When hiding, shrink by ~280.
                let adjustment: CGFloat = isShowing ? 280 : -280
                let newHeight = max(56, min(1000, frame.height + adjustment))
                let heightDelta = newHeight - frame.height
                
                frame.origin.y -= heightDelta
                frame.size.height = newHeight
                
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.3
                    context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    panel.animator().setFrame(frame, display: true)
                }
            }
            .store(in: &cancellables)
    }

    /// Animates ONLY the window height between minimized (36pt) and expanded (56pt).
    /// Width is intentionally kept constant to prevent horizontal drift / layout glitches
    /// caused by SwiftUI's hosting view resizing racing against NSAnimationContext.
    private func subscribeToMinimize() {
        NotificationCenter.default.publisher(for: .controlBarMinimized)
            .compactMap { $0.object as? Bool }
            .receive(on: RunLoop.main)
            .sink { [weak self] minimized in
                guard let self, let panel = self.panel else { return }

                // Don't resize if transcript is open — leave height alone
                guard panel.frame.height <= 80 else { return }

                let targetHeight: CGFloat = minimized ? 36 : 56
                var frame = panel.frame

                // Only adjust Y origin to keep top edge pinned; width stays untouched
                let heightDelta = targetHeight - frame.size.height
                frame.origin.y -= heightDelta
                frame.size.height = targetHeight

                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.3
                    ctx.allowsImplicitAnimation = true
                    ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                    panel.animator().setFrame(frame, display: true)
                }

                AppLogger.ui.info("Control bar \(minimized ? "minimized" : "expanded") → height=\(targetHeight)")
            }
            .store(in: &cancellables)
    }

    private func subscribeToReportPresentation() {
        MeetingReportService.shared.$currentReport
            .map { $0 != nil }
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] isPresented in
                self?.setReportPresented(isPresented)
            }
            .store(in: &cancellables)
    }

    private func setReportPresented(_ isPresented: Bool) {
        guard let panel else { return }

        if isPresented {
            guard frameBeforeReport == nil else { return }
            frameBeforeReport = panel.frame
            showTranscript()

            let screen = panel.screen ?? NSScreen.main ?? NSScreen.screens.first
            guard let visibleFrame = screen?.visibleFrame else { return }
            animatePanel(to: ReportWindowLayout.expandedFrame(
                from: panel.frame,
                within: visibleFrame
            ))
            panel.orderFrontRegardless()
            return
        }

        guard let savedFrame = frameBeforeReport else { return }
        frameBeforeReport = nil
        let screen = panel.screen ?? NSScreen.main ?? NSScreen.screens.first
        let restoredFrame = screen.map { panel.constrainFrameRect(savedFrame, to: $0) } ?? savedFrame
        animatePanel(to: restoredFrame)
    }

    private func animatePanel(to frame: NSRect) {
        guard let panel else { return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.28
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().setFrame(frame, display: true)
        }
    }
}

enum ReportWindowLayout {
    static let preferredHeight: CGFloat = 640
    private static let screenMargin: CGFloat = 20

    static func expandedFrame(from currentFrame: NSRect, within visibleFrame: NSRect) -> NSRect {
        let maximumHeight = max(56, visibleFrame.height - screenMargin * 2)
        let targetHeight = min(max(currentFrame.height, preferredHeight), maximumHeight)
        let anchoredTop = min(currentFrame.maxY, visibleFrame.maxY - screenMargin)

        var frame = currentFrame
        frame.size.height = targetHeight
        frame.origin.y = max(visibleFrame.minY + screenMargin, anchoredTop - targetHeight)
        return frame
    }
}

// MARK: - UserDefaults Extension for Observation
extension UserDefaults {
    @objc dynamic var overlayWidth: Double {
        return double(forKey: "overlayWidth")
    }
    
    @objc dynamic var overlayHeight: Double {
        return double(forKey: "overlayHeight")
    }
    
    @objc dynamic var overlayOpacity: Double {
        return double(forKey: "overlayOpacity")
    }
    
    @objc dynamic var isStealthMode: Bool {
        return bool(forKey: "isStealthMode")
    }
}
