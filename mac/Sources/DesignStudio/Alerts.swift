import AppKit
@preconcurrency import UserNotifications

/// Tells the user when a request ends (done or failed) or Claude needs an answer: a sound, plus a notification
/// when the design isn't on screen, like Claude Code on the web does for a session that's finished or waiting.
@MainActor
enum RunAlerts {
    enum Event { case finished, failed, needsInput }

    /// Opens a design when its notification is clicked (set by the app).
    static var open: ((String) -> Void)?

    /// Sounds to choose from: macOS's own, plus any in ~/Library/Sounds.
    static var sounds: [String] {
        let fm = FileManager.default
        let dirs = ["/System/Library/Sounds", NSHomeDirectory() + "/Library/Sounds"]
        var names = Set<String>()
        for d in dirs {
            for f in (try? fm.contentsOfDirectory(atPath: d)) ?? [] {
                let ext = (f as NSString).pathExtension.lowercased()
                if ["aiff", "aif", "wav", "caf", "mp3", "m4a"].contains(ext) { names.insert((f as NSString).deletingPathExtension) }
            }
        }
        return names.sorted()
    }

    /// macOS has notifications turned off for the app.
    static func notificationsBlocked() async -> Bool {
        guard Bundle.main.bundleIdentifier != nil else { return false }   // a bare development binary has no notification centre
        return await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .denied
    }

    /// Plays a sound by name ("none" or "" = silent). A copy, so the same sound can overlap itself.
    static func play(_ name: String) {
        guard !name.isEmpty, name != "none", let s = NSSound(named: NSSound.Name(name))?.copy() as? NSSound else { return }
        s.play()
    }

    /// Test runs make no noise.
    private static var quiet: Bool { CommandLine.arguments.contains { $0.hasPrefix("--") && $0.hasSuffix("test") } }

    /// - onScreen: the design is the one the user is looking at.
    static func post(_ event: Event, design: String, pid: String, detail: String, onScreen: Bool) {
        guard !quiet else { return }
        let inFront = NSApp.isActive
        let sound: String
        switch event {
        case .finished: sound = Prefs.finishSound
        case .failed: sound = Prefs.failSound
        case .needsInput:
            guard Prefs.alertOnQuestion else { return }
            sound = Prefs.questionSound
        }
        if !(Prefs.soundOnlyInBackground && inFront && onScreen) { play(sound) }
        if !inFront { NSApp.requestUserAttention(event == .failed ? .criticalRequest : .informationalRequest) }
        guard Prefs.alertNotifications, !(inFront && onScreen) else { return }
        notify(event, design: design, pid: pid, detail: detail)
    }

    private static let delegate = NotificationDelegate()

    private static func notify(_ event: Event, design: String, pid: String, detail: String) {
        let center = UNUserNotificationCenter.current()
        center.delegate = delegate
        center.requestAuthorization(options: [.alert]) { granted, _ in
            guard granted else { return }
            let c = UNMutableNotificationContent()
            switch event {
            case .finished: c.title = "Claude finished “\(design)”"
            case .failed: c.title = "“\(design)” failed"
            case .needsInput: c.title = "Claude needs your answer on “\(design)”"
            }
            let body = detail.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ")
            c.body = body.count > 180 ? String(body.prefix(177)) + "…" : body
            c.userInfo = ["pid": pid]
            // The app plays its own sound (the one chosen in Settings).
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "run-\(pid)", content: c, trigger: nil))
        }
    }
}

private final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    // Show banners while the app is in front too (the design may not be on screen).
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let pid = response.notification.request.content.userInfo["pid"] as? String
        Task { @MainActor in
            NSApp.activate(ignoringOtherApps: true)
            if let pid { RunAlerts.open?(pid) }
            completionHandler()
        }
    }
}
