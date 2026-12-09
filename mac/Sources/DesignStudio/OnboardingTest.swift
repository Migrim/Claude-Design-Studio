#if DEBUG
import SwiftUI
import AppKit

/// `Design Studio --welcometest <folder>`: draws every page of the first-run welcome in a hidden window and saves
/// a picture of each, at the smallest and a large window size.
@MainActor
enum OnboardingTest {
    static func run(dir: URL) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let model = AppModel()
        Task { @MainActor in
            for (label, size) in [("small", NSSize(width: 900, height: 600)), ("large", NSSize(width: 1440, height: 900))] {
                for step in Onboarding.Step.allCases {
                    let host = NSHostingView(rootView: OnboardingView(onFinish: { _ in }, step: step).environment(model).tint(Color.appAccent)
                        .frame(width: size.width, height: size.height))
                    host.sizingOptions = []
                    let win = OffscreenWindow(contentRect: NSRect(origin: NSPoint(x: -30000, y: -30000), size: size), styleMask: .borderless, backing: .buffered, defer: false)
                    win.isReleasedWhenClosed = false
                    win.appearance = NSAppearance(named: .darkAqua)
                    win.contentView = host
                    win.orderBack(nil)
                    try? await Task.sleep(for: .seconds(step == .claude ? 5 : 3))
                    if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                        host.cacheDisplay(in: host.bounds, to: rep)
                        try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("\(label)-\(step.rawValue).png"))
                    }
                    win.orderOut(nil); win.contentView = nil
                }
            }
            print("saved to \(dir.path)"); exit(0)
        }
    }
}
#endif
