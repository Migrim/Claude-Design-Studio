import SwiftUI
import AppKit

/// All user preferences in one place (backed by UserDefaults; Settings binds to the same keys with @AppStorage).
enum Prefs {
    private static var d: UserDefaults { .standard }
    private static func bool(_ k: String, _ def: Bool) -> Bool { d.object(forKey: k) as? Bool ?? def }

    // General
    static var showSplash: Bool { bool("showSplash", true) }
    static var accentHex: String { AccentStore.shared.hex }
    static var theme: String { d.string(forKey: "theme") ?? "system" }               // system · light · dark
    static var launchPage: String { d.string(forKey: "launchPage") ?? "home" }        // home · last · library
    static var autoRefreshLimits: Bool { bool("autoRefreshLimits", true) }

    static var animateMessages: Bool { bool("animateMessages", true) }   // new chat messages ease in

    // Alerts
    static var finishSound: String { d.string(forKey: "finishSound") ?? "Glass" }      // "none" = silent
    static var failSound: String { d.string(forKey: "failSound") ?? "Basso" }
    static var alertOnQuestion: Bool { bool("alertOnQuestion", true) }                 // also when Claude asks something
    static var questionSound: String { d.string(forKey: "questionSound") ?? finishSound }
    static var alertNotifications: Bool { bool("alertNotifications", true) }           // notification when the design isn't on screen
    static var soundOnlyInBackground: Bool { bool("soundOnlyInBackground", false) }

    // Claude
    static var designInstructions: String { d.string(forKey: "designInstructions") ?? "" }
    static var systemInstructions: String { d.string(forKey: "systemInstructions") ?? "" }
    static var historyCount: Int { d.object(forKey: "historyCount") as? Int ?? 12 }
    static var allowExternal: Bool { bool("allowExternal", true) }
    /// Custom design guidance replacing Prompting.defaultGuidance ("" = default).
    static var basePrompt: String { d.string(forKey: "basePrompt") ?? "" }

    // Designs
    static var defaultDevice: String { d.string(forKey: "defaultDevice") ?? "fill" }
    static var showDeviceSwitch: Bool { bool("showDeviceSwitch", true) }   // device switch in the toolbar
    static var tweaksEnabled: Bool { bool("tweaksEnabled", true) }         // page controls (@tweak variables)
    static var hiddenDevices: String { d.string(forKey: "hiddenDevices") ?? "" }    // comma-separated, left out of the switch
    static var livePreview: Bool { bool("livePreview", true) }
    static var livePreviewInterval: Double { d.object(forKey: "livePreviewInterval") as? Double ?? 1.5 }
    static var keepVersions: Int { d.integer(forKey: "keepVersions") }               // 0 = keep all

    // Quality
    static var reviewDirections: Bool { bool("reviewDirections", true) }   // edit variation directions before building
    static var autoFixErrors: Bool { bool("autoFixErrors", true) }         // fix render errors after a generation
    /// Check finished designs against screenshots: "off", "new" (new designs only) or "all" (every request).
    static var webTools: Bool { bool("webTools", true) }                    // Claude may search and read the web
    /// Offline mode (Settings → Advanced): no web tools, no network for commands, designs without remote resources.
    static var offline: Bool { !allowExternal }
    static var webAllowed: Bool { webTools && !offline }
    static var exportScale: Int { max(1, min(3, d.object(forKey: "exportScale") as? Int ?? 2)) }   // PNG pixels per CSS px
    static var exportFPS: Int { [24, 30, 60].contains(d.object(forKey: "exportFPS") as? Int ?? 30) ? (d.object(forKey: "exportFPS") as? Int ?? 30) : 30 }
    /// Short side of the video in px (0 = the stage's own size).
    static var videoResolution: Int { [0, 720, 1080, 1440, 2160].contains(d.object(forKey: "videoResolution") as? Int ?? 0) ? (d.object(forKey: "videoResolution") as? Int ?? 0) : 0 }
    static var videoQuality: Int { max(0, min(2, d.object(forKey: "videoQuality") as? Int ?? 1)) }   // 0 standard, 1 high, 2 maximum
    static var videoCodec: String { d.string(forKey: "videoCodec") ?? "h264" }                       // h264 | hevc
    static var videoLoops: Int { max(1, min(10, d.object(forKey: "videoLoops") as? Int ?? 1)) }
    static var bashTools: Bool { bool("bashTools", true) }                  // Claude may run sandboxed shell commands in the working folder
    static var askQuestions: Bool { bool("askQuestions", true) }            // Claude may stop to ask the user questions
    static var askPermissions: Bool { bool("askPermissions", true) }        // other tool calls no rule allows: ask (Allow / Always allow / Deny) instead of refusing
    static var autoCompact: Bool { bool("autoCompact", true) }              // summarise a nearly full conversation before the next request
    static var autoCompactAt: Double { d.object(forKey: "autoCompactAt") as? Double ?? 0.85 }
    static var verifyMode: String { d.string(forKey: "verifyMode") ?? "new" }
    static var skillsEnabled: Bool { bool("skillsEnabled", true) }         // let Claude read skill folders for new designs
    static var disabledSkills: Set<String> { Set((d.string(forKey: "disabledSkills") ?? "").split(separator: ",").map(String.init)) }

    static let allKeys = ["showSplash", "accentHex", "theme", "orbStyle", "launchPage", "autoHideSidebar", "autoRefreshLimits", "finishSound", "failSound", "alertOnQuestion", "alertNotifications", "soundOnlyInBackground", "designInstructions", "systemInstructions",
                          "historyCount", "allowExternal", "defaultDevice", "showDeviceSwitch", "tweaksEnabled", "hiddenDevices", "livePreview", "livePreviewInterval", "keepVersions",
                          "model", "effort", "systemModel", "systemEffort",
                          "basePrompt", "reviewDirections", "autoFixErrors", "verifyMode", "webTools", "bashTools", "askQuestions", "askPermissions", "autoCompact", "autoCompactAt", "skillsEnabled", "disabledSkills", "exportScale", "exportFPS", "videoResolution", "videoQuality", "videoCodec", "videoLoops", "gifResolution", "gifFPS", "gifLoopForever",
                          "onboardingDone", "export3DTextures", "questionSound", "claudePath", "planFirst", "variationCount", "codeWrapLines"]

    /// Extra system-prompt text for design requests, built from preferences.
    static var designPromptAddendum: String {
        var s = ""
        if offline { s += offlinePrompt }
        let i = designInstructions.trimmingCharacters(in: .whitespacesAndNewlines)
        if !i.isEmpty { s += "\n\nThe user's standing instructions. Always follow them:\n\(i)" }
        return s
    }

    static var systemPromptAddendum: String {
        let i = systemInstructions.trimmingCharacters(in: .whitespacesAndNewlines)
        return (offline ? offlinePrompt : "") + (i.isEmpty ? "" : "\n\nThe user's standing instructions for design systems. Always follow them:\n\(i)")
    }

    static let offlinePrompt = "\n\nOFFLINE MODE (overrides anything said earlier or in a skill): the design must load nothing from the internet. No Google Fonts, CDNs, remote scripts or remote images, including in page controls. Use system font stacks, inline SVG and CSS, and local files only. Shell commands have no network."
}

/// Applies the Light / Dark / System choice to the whole app (windows, toolbar, menus, Settings).
@MainActor
func applyTheme(_ theme: String = Prefs.theme) {
    switch theme {
    case "light": NSApp.appearance = NSAppearance(named: .aqua)
    case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
    default: NSApp.appearance = nil   // follow macOS
    }
}

/// The chosen accent, observable so every view that uses `Color.appAccent` follows a change without being rebuilt.
@Observable
final class AccentStore: @unchecked Sendable {
    static let shared = AccentStore()
    var hex: String = UserDefaults.standard.string(forKey: "accentHex") ?? "system" {
        didSet { if hex != oldValue { UserDefaults.standard.set(hex, forKey: "accentHex") } }
    }
    /// Reads the stored value again (after Reset All Settings).
    func reload() { hex = UserDefaults.standard.string(forKey: "accentHex") ?? "system" }
}

/// Accent choices offered in Settings.
let accentChoices: [(id: String, name: String, hex: String?)] = [
    ("system", "System", nil), ("#0a84ff", "Blue", "#0a84ff"), ("#bf5af2", "Purple", "#bf5af2"), ("#ff375f", "Pink", "#ff375f"),
    ("#ff453a", "Red", "#ff453a"), ("#ff9f0a", "Orange", "#ff9f0a"), ("#ffd60a", "Yellow", "#ffd60a"),
    ("#30d158", "Green", "#30d158"), ("#8e8e93", "Graphite", "#8e8e93"),
]

extension Color {
    /// Text and icons drawn on the accent colour: white, or near-black on a light accent such as Yellow.
    static var onAccent: Color {
        guard let c = CSSColor.parse(Prefs.accentHex).flatMap({ $0.usingColorSpace(.sRGB) }), Prefs.accentHex != "system" else { return .white }
        func lin(_ v: CGFloat) -> CGFloat { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        let l = 0.2126 * lin(c.redComponent) + 0.7152 * lin(c.greenComponent) + 0.0722 * lin(c.blueComponent)
        return l > 0.55 ? Color(white: 0.1) : .white
    }
    /// The app's accent: the macOS accent, or the colour chosen in Settings.
    static var appAccent: Color {
        let h = Prefs.accentHex
        guard h != "system", let c = CSSColor.parse(h) else { return .accentColor }
        return Color(nsColor: c)
    }
}
