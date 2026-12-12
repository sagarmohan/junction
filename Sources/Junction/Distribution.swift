import Foundation
import Security

/// Which way this copy of Junction was distributed. The Mac App Store build is compiled
/// with `-DAPP_STORE` (scripts/make-store-pkg.sh) and runs in the App Sandbox, so a few
/// features are left out or work differently there:
/// - no slicer download or install (App Store rule 2.4.5); Junction links to the slicer's site
/// - no Model Marketplace (third-party site terms, rule 5.2.2)
/// - Connect to Claude can't edit Claude's settings files, so it guides the user instead
/// - the queue lives in a shared App Group folder so junction-mcp can reach it
enum Distribution {
    #if APP_STORE
    static let isAppStore = true
    #else
    static let isAppStore = false
    #endif

    /// The App Group folder shared with junction-mcp, when this copy is signed with an
    /// App Group entitlement (the App Store build). nil in the download build.
    /// junction-mcp works it out the same way (Sources/JunctionMCP/main.swift).
    static let sharedFolder: URL? = {
        guard let task = SecTaskCreateFromSelf(nil),
              let value = SecTaskCopyValueForEntitlement(task, "com.apple.security.application-groups" as CFString, nil),
              let group = (value as? [String])?.first else { return nil }
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
    }()
}
