import SwiftUI
import AppKit

/// The Claude Code mark, in its own colour. Icon from LobeHub Icons, MIT License, Copyright (c) 2023 LobeHub.
struct ClaudeCodeLogo: View {
    var size: CGFloat = 20
    private static let image: NSImage? = {
        let svg = ##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" width="96" height="96"><path fill="#D97757" fill-rule="evenodd" clip-rule="evenodd" d="M20.998 10.949H24v3.102h-3v3.028h-1.487V20H18v-2.921h-1.487V20H15v-2.921H9V20H7.488v-2.921H6V20H4.487v-2.921H3V14.05H0V10.95h3V5h17.998v5.949zM6 10.949h1.488V8.102H6v2.847zm10.51 0H18V8.102h-1.49v2.847z"/></svg>"##
        return NSImage(data: Data(svg.utf8))
    }()
    var body: some View {
        if let img = Self.image {
            Image(nsImage: img).resizable().interpolation(.high).scaledToFit().frame(width: size, height: size)
        } else {
            Image(systemName: "terminal").font(.system(size: size * 0.8))
        }
    }
}

/// A settings row with its control centred against the whole label, also when the label has two lines
/// (`LabeledContent` lines the control up with the first one).
struct CenteredRow<Label: View, Control: View>: View {
    @ViewBuilder var control: () -> Control
    @ViewBuilder var label: () -> Label
    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            label()
            Spacer(minLength: 0)
            control()
        }
    }
}

/// Settings → Advanced: the `claude` command the app runs, its sign-in and where it is.
struct ClaudeCodeSection: View {
    @AppStorage("claudePath") private var claudePath = ""
    @State private var auth = ClaudeAuth.shared

    private var badPath: Bool {
        let p = ClaudeRunner.customPath
        return !p.isEmpty && !ClaudeRunner.isRunnable(p)
    }

    var body: some View {
        Section {
            header
            if auth.status?.path != nil { signIn }
            location
        }
        .task { await auth.refresh() }
        .task(id: claudePath) {   // check again after another command was chosen
            guard auth.status != nil else { return }
            try? await Task.sleep(for: .milliseconds(300))
            if !Task.isCancelled { await auth.refresh() }
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            ClaudeCodeLogo(size: 24)
                .frame(width: 36, height: 36)
                .background(Color(red: 0.85, green: 0.47, blue: 0.34).opacity(0.14), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text("Claude Code").font(.system(size: 13, weight: .semibold))
                HStack(spacing: 5) {
                    Circle().fill(state.color).frame(width: 6, height: 6)
                    Text(state.text).font(.system(size: 11.5)).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if auth.checking {
                ProgressView().controlSize(.small)
            } else {
                Button { Task { await auth.refresh() } } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless)
                    .help("Check again")
                    .accessibilityLabel("Check again")
            }
        }
        .padding(.vertical, 4)
    }

    private var state: (text: String, color: Color) {
        guard let s = auth.status else { return ("Checking…", .secondary) }
        guard s.path != nil else { return ("Not found", .red) }
        let version = s.version.map { " · Version \($0)" } ?? ""
        switch auth.warning {
        case .signedOut: return ("Signed out" + version, .red)
        case .ended: return ("Sign-in ended" + version, .red)
        case .ends: return ("Ready" + version, .orange)
        case nil: return ("Ready" + version, .green)
        }
    }

    private var signIn: some View {
        CenteredRow {
            if auth.warning == nil {
                Button("Sign In Again") { auth.signIn(fromSettings: true) }
            } else {
                Button(auth.warning == .signedOut || auth.warning == .ended ? "Sign In" : "Sign In Again") { auth.signIn(fromSettings: true) }
                    .buttonStyle(.borderedProminent)
            }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text("Account")
                Group {
                    switch auth.warning {
                    case .signedOut, .ended: Text("Sign in to generate designs.").foregroundStyle(.secondary)
                    case .ends(let end, _): Text("Sign-in ends \(end.formatted(.dateTime.day().month(.wide))).").foregroundStyle(.orange)
                    case nil: Text(auth.status?.plan.map { "\($0.capitalized) plan" } ?? "Signed in").foregroundStyle(.secondary)
                    }
                }
                .font(.caption)
            }
        }
    }

    private var location: some View {
        CenteredRow {
            Menu("Change") {
                Button("Choose…", action: choosePath)
                Button("Find Automatically") { claudePath = "" }.disabled(claudePath.isEmpty)
                if let path = auth.status?.path {
                    Divider()
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
                    Button("Copy Path") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(path, forType: .string) }
                }
            }
            .fixedSize()
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text("Location")
                Group {
                    if badPath {
                        Text("Nothing runnable at the chosen path, so the one found automatically is used.").foregroundStyle(.orange)
                    } else if let path = auth.status?.path {
                        Text((path as NSString).abbreviatingWithTildeInPath)
                            .foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.middle)
                            .help(path)
                    } else {
                        Text(auth.status == nil ? "Looking…" : "Install Claude Code, or choose where it is.").foregroundStyle(.secondary)
                    }
                }
                .font(.caption)
            }
        }
    }

    private func choosePath() {
        let panel = NSOpenPanel()
        panel.message = "Choose the claude command (⌘⇧G to type a path)"
        panel.canChooseFiles = true; panel.canChooseDirectories = false; panel.showsHiddenFiles = true
        panel.treatsFilePackagesAsDirectories = true
        if panel.runModal() == .OK, let u = panel.url { claudePath = u.path }
    }
}
