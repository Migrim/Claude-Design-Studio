import SwiftUI
import Sparkle

/// In-app updates (Sparkle). The feed address and public key come from Info.plist, written by build.sh from updater.env;
/// without them (a plain `swift run`) the updater stays off and the menu item is disabled.
@MainActor
final class AppUpdater {
    static let shared = AppUpdater()
    private let controller: SPUStandardUpdaterController
    let isConfigured: Bool

    private init() {
        let info = Bundle.main.infoDictionary ?? [:]
        isConfigured = (info["SUFeedURL"] as? String)?.isEmpty == false && (info["SUPublicEDKey"] as? String)?.isEmpty == false
        controller = SPUStandardUpdaterController(startingUpdater: isConfigured, updaterDelegate: nil, userDriverDelegate: nil)
    }

    /// Call once at launch so the automatic checks start.
    func start() { _ = controller }

    /// The Sparkle release bundled with the app, e.g. "Sparkle 2.11.0".
    var engineVersion: String {
        "Sparkle " + (Bundle(for: SPUUpdater.self).infoDictionary?["CFBundleShortVersionString"] as? String ?? "?")
    }

    var automaticallyChecks: Bool {
        get { controller.updater.automaticallyChecksForUpdates }
        set { controller.updater.automaticallyChecksForUpdates = newValue }
    }

    func checkForUpdates() { controller.checkForUpdates(nil) }
}
