import AppKit

// MARK: - MeetingFlowApp Entry Point

/// Main application entry point using the AppKit lifecycle with AppDelegate adapter.
/// We use AppKit rather than SwiftUI App protocol because:
/// 1. We need precise NSPanel control (non-activating floating window)
/// 2. We need to suppress the default main window (LSUIElement app)
/// 3. We need applicationDidFinishLaunching for ordered service startup

// ProcessDisguiser.disguise()

// Create the application instance and set delegate
let delegate = MainActor.assumeIsolated { AppDelegate() }
NSApplication.shared.delegate = delegate
_ = NSApplicationMain(CommandLine.argc, CommandLine.unsafeArgv)

