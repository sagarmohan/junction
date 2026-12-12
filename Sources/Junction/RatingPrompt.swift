import SwiftUI
import AppKit
import StoreKit

/// Asks for an App Store rating after the second successful print, at most once per version
/// (Apple also limits how often the prompt appears). Only App Store copies show it.
@MainActor
enum RatingPrompt {
    /// Junction's App Store ID (the number in its App Store link). Fill in once the app
    /// record exists in App Store Connect; until then Rate Junction asks through StoreKit.
    static let appStoreID = ""

    static let printsBeforeAsking = 2
    private static let countKey = "successfulPrintCount"
    private static let askedVersionKey = "ratingPromptVersion"
    private static var observer: NSObjectProtocol?

    private static var currentVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
    }

    /// Called when a real print (not a simulation) finishes successfully.
    static func printSucceeded() {
        let defaults = UserDefaults.standard
        let count = defaults.integer(forKey: countKey) + 1
        defaults.set(count, forKey: countKey)
        guard count >= printsBeforeAsking,
              defaults.string(forKey: askedVersionKey) != currentVersion else { return }
        // Wait until the user is looking at Junction, not mid-way through something else.
        if NSApp.isActive {
            askSoon()
        } else if observer == nil {
            observer = NotificationCenter.default.addObserver(
                forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
                    MainActor.assumeIsolated {
                        if let observer { NotificationCenter.default.removeObserver(observer) }
                        observer = nil
                        askSoon()
                    }
                }
        }
    }

    private static func askSoon() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            UserDefaults.standard.set(currentVersion, forKey: askedVersionKey)
            SKStoreReviewController.requestReview()
        }
    }

    /// Rate Junction in About: opens the App Store's review page when the ID is known.
    static func rateNow() {
        if !appStoreID.isEmpty,
           let url = URL(string: "macappstore://apps.apple.com/app/id\(appStoreID)?action=write-review") {
            NSWorkspace.shared.open(url)
        } else {
            SKStoreReviewController.requestReview()
        }
    }
}

/// A labelled button for About, next to Watch the tour.
struct RateButton: View {
    var body: some View {
        Button { RatingPrompt.rateNow() } label: {
            Label("Rate Junction", systemImage: "star")
        }
    }
}
