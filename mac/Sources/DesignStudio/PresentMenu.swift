import SwiftUI
import WebKit

/// The design in an app window of its own (not the browser), optionally full screen.
enum PreviewSize { case standard, fill, desktop, phone }

@MainActor
final class PreviewWindow: NSObject, NSWindowDelegate {
    private static var open: [PreviewWindow] = []
    private let window: NSWindow

    static func open(_ url: URL, title: String, fullscreen: Bool, size: PreviewSize = .standard) {
        let w = PreviewWindow(url, title: title, size: size)
        open.append(w)
        w.window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        if fullscreen { w.window.toggleFullScreen(nil) }
    }

    private init(_ url: URL, title: String, size: PreviewSize) {
        let screen = (NSApp.keyWindow?.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        // Content size: the page is laid out at exactly this width, so Phone really shows the mobile layout.
        let content: NSSize = switch size {
        case .standard: NSSize(width: 1280, height: 800)
        case .fill: NSSize(width: screen.width, height: screen.height - 28)
        case .desktop: NSSize(width: min(1440, screen.width), height: min(900, screen.height - 28))
        case .phone: NSSize(width: 390, height: min(844, screen.height - 28))
        }
        let web = WKWebView(frame: NSRect(origin: .zero, size: content), configuration: WKWebViewConfiguration())
        web.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        window = NSWindow(contentRect: NSRect(origin: .zero, size: content),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        super.init()
        window.title = title
        window.isReleasedWhenClosed = false
        window.contentView = web
        window.delegate = self
        window.collectionBehavior = [.fullScreenPrimary]
        window.center()
        if size == .fill { window.setFrame(screen, display: false) }
    }

    func windowWillClose(_ notification: Notification) {
        window.contentView = nil
        Self.open.removeAll { $0 === self }
    }
}

/// Toolbar "Present" button: a small popover with the ways to show the design.
struct PresentButton: View {
    @Environment(AppModel.self) private var model
    @State private var open = false

    var body: some View {
        Button { open.toggle() } label: {
            HStack(spacing: 4) {
                Text("Present")
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).opacity(0.6)
            }
        }
        .help("Present")
        .popover(isPresented: $open, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 0) {
                if model.supportsDeviceWindows {
                    Text("New Window").font(.system(size: 11, weight: .medium)).foregroundStyle(.tertiary)
                        .padding(.horizontal, 8).padding(.top, 4).padding(.bottom, 2)
                    row("macwindow", "Fill Screen", nil) { model.openInWindow(size: .fill) }
                    row("desktopcomputer", "Desktop", nil) { model.openInWindow(size: .desktop) }
                    row("iphone", "Phone", nil) { model.openInWindow(size: .phone) }
                    Divider().padding(.vertical, 4)
                } else {
                    row("macwindow", "Open in New Window", nil) { model.openInWindow() }
                }
                row("safari", "Present in Browser", "⇧⌘O") { model.openInBrowser() }
                row("arrow.up.left.and.arrow.down.right", "Fullscreen", model.isDeck ? "⌥⌘↩" : nil) { model.presentFullscreen() }
            }
            .padding(5)
            .frame(width: 230)
        }
    }

    private func row(_ icon: String, _ title: String, _ key: String?, _ action: @escaping () -> Void) -> some View {
        PresentRow(icon: icon, title: title, key: key) { open = false; action() }
    }

    private struct PresentRow: View {
        var icon: String, title: String, key: String?
        var action: () -> Void
        @State private var hover = false
        var body: some View {
            Button(action: action) {
                HStack(spacing: 9) {
                    Image(systemName: icon).font(.system(size: 12)).frame(width: 18).foregroundStyle(.secondary)
                    Text(title).font(.system(size: 13))
                    Spacer(minLength: 0)
                    if let key { Text(key).font(.system(size: 11)).foregroundStyle(.tertiary) }
                }
                .padding(.horizontal, 8).padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 5).fill(hover ? Color.primary.opacity(0.07) : .clear))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hover = $0 }
        }
    }
}
