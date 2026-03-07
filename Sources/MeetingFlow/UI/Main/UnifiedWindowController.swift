import AppKit
import SwiftUI
import Carbon.HIToolbox
import Combine

/// Manages the single unified window containing both the Control Bar and Transcript.
public class UnifiedWindowController: NSWindowController {
    
    public static let shared: UnifiedWindowController = UnifiedWindowController()
    
    private var panel: NSPanel?
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var cancellables = Set<AnyCancellable>()
    
    private init() {
        super.init(window: nil)
        subscribeToEvents()
        subscribeToSettings()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func setup() {
        if UserDefaults.standard.double(forKey: "overlayWidth") >= 700 {
            UserDefaults.standard.set(540.0, forKey: "overlayWidth")
        }
        let view = UnifiedView()
        let hosting = NSHostingController(rootView: view)
        
        let panel = NSPanel(
            contentRect: calculateInitialFrame(),
            styleMask: [.borderless, .nonactivatingPanel, .utilityWindow, .resizable],
            backing: .buffered,
            defer: false
        )
        
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true // Native AppKit shadows are hardware accelerated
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
        if let frame = panel?.frame, frame.height < 100 {
             // Re-verify top positioning on show if it's in bar mode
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

    private func setupGlobalHotkey() {
        // Global monitor: fires when app is NOT focused
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            self?.handleHotkey(event)
        }

        // Local monitor: fires when app IS focused
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            if self?.handleHotkey(event) == true {
                return nil  // consume the event
            }
            return event
        }

        AppLogger.ui.info("Unified hotkeys registered: ⌥Space, ⌘B")
    }

    @discardableResult
    private func handleHotkey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        // ⌥Space — primary toggle
        if flags == .option, event.keyCode == kVK_Space {
            Task { @MainActor in self.toggleTranscript() }
            return true
        }

        // ⌘B — secondary toggle
        if flags == .command, event.keyCode == kVK_ANSI_B {
            Task { @MainActor in self.toggleTranscript() }
            return true
        }

        return false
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
        let opacity = UserDefaults.standard.double(forKey: "overlayOpacity")
        panel?.alphaValue = CGFloat(opacity > 0 ? opacity : 0.95)
        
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
        
        let savedWidth = UserDefaults.standard.double(forKey: "overlayWidth")
        var width: CGFloat = savedWidth > 400 ? CGFloat(savedWidth) : 540
        if width > 600 { width = 540 } // Re-force compact width for existing users
        let height: CGFloat = 68 // Fixed altura for the control bar on startup
        
        // Explicitly calculate the Y coordinate relative to the top of the visible area
        // screenFrame.maxY is the top edge (just below menu bar)
        let xPos = screenFrame.origin.x + (screenFrame.width - width) / 2
        let yPos = screenFrame.maxY - height - 20 
        
        return NSRect(x: xPos, y: yPos, width: width, height: height)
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
