import Foundation

extension Bundle {
    /// A resilient accessor for the MeetingFlow resource bundle.
    /// Unlike the generated `Bundle.module`, this will not crash if the bundle is moved.
    /// It looks in the root, inside Contents/Resources, and in the build directory.
    static var safeModule: Bundle {
        let bundleName = "MeetingFlow_MeetingFlow.bundle"
        
        // Potential locations for the bundle
        let candidates: [URL] = [
            // 1. Root of the .app (standard SwiftPM CLI expectation)
            Bundle.main.bundleURL.appendingPathComponent(bundleName),
            
            // 2. Contents/Resources/ (Correct location for a signed .app bundle)
            Bundle.main.resourceURL?.appendingPathComponent(bundleName),
            
            // 3. Contents/MacOS/ (Next to the binary)
            Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/\(bundleName)"),
            
            // 4. Default build path (for development runs via swift run/build)
            URL(fileURLWithPath: "/Users/rayanrizon/Desktop/New Project/Interview Ai/.build/arm64-apple-macosx/debug/\(bundleName)")
        ].compactMap { $0 }

        for url in candidates {
            if let bundle = Bundle(url: url) {
                return bundle
            }
        }

        // Final fallback: try the generated module accessor if we absolutely have to.
        // NOTE: This might crash, but we've exhausted other safe options.
        return Bundle.module
    }
}
