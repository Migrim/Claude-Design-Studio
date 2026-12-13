import SwiftUI
import UniformTypeIdentifiers


// MARK: - Small pieces

struct PillButtonStyle: ButtonStyle {
    @State private var hover = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5))
            .padding(.horizontal, 12).padding(.vertical, 6)
            .foregroundStyle(hover ? .primary : .secondary)
            .background(Color.primary.opacity(configuration.isPressed ? 0.10 : (hover ? 0.07 : 0.04)), in: Capsule())
            .onHover { hover = $0 }
    }
}

struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, widest: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x + s.width > maxW, x > 0 { x = 0; y += rowH + spacing; rowH = 0 }
            x += s.width + spacing; rowH = max(rowH, s.height); widest = max(widest, x)
        }
        return CGSize(width: min(widest, maxW), height: y + rowH)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x + s.width > bounds.maxX, x > bounds.minX { x = bounds.minX; y += rowH + spacing; rowH = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing; rowH = max(rowH, s.height)
        }
    }
}

// MARK: - Shimmer

enum ShimmerStyle { case subtle, ai, verify }

/// Sweeps a glint across text every few seconds.
/// • .subtle: muted text with a soft primary-colour glint (thinking).
/// • .ai: an AI-style spectrum (cyan → blue → violet → rose → amber) with a bright core (building).
struct Shimmer: ViewModifier {
    var active: Bool
    var style: ShimmerStyle = .subtle

    private var period: Double { style == .subtle ? 2.4 : style == .verify ? 1.9 : 2.2 }
    private var sweep: Double { style == .subtle ? 1.1 : 1.3 }

    private var stops: [Gradient.Stop] {
        switch style {
        case .subtle:
            return [.init(color: .clear, location: 0), .init(color: Color.primary, location: 0.5), .init(color: .clear, location: 1)]
        case .ai:
            let cyan = Color(red: 0.13, green: 0.83, blue: 0.93)
            let blue = Color(red: 0.25, green: 0.52, blue: 1.0)
            let violet = Color(red: 0.55, green: 0.36, blue: 0.97)
            let rose = Color(red: 0.96, green: 0.36, blue: 0.62)
            let amber = Color(red: 0.99, green: 0.66, blue: 0.24)
            return [
                .init(color: .clear, location: 0),
                .init(color: cyan, location: 0.12),
                .init(color: blue, location: 0.28),
                .init(color: violet, location: 0.44),
                .init(color: Color.white, location: 0.52),     // bright core
                .init(color: rose, location: 0.62),
                .init(color: amber, location: 0.80),
                .init(color: .clear, location: 1),
            ]
        case .verify:
            // A cool green glint: checking, not creating.
            let mint = Color(red: 0.20, green: 0.84, blue: 0.62)
            let green = Color(red: 0.19, green: 0.78, blue: 0.35)
            let teal = Color(red: 0.12, green: 0.70, blue: 0.78)
            return [
                .init(color: .clear, location: 0),
                .init(color: teal, location: 0.2),
                .init(color: mint, location: 0.42),
                .init(color: Color.white, location: 0.52),
                .init(color: green, location: 0.64),
                .init(color: .clear, location: 1),
            ]
        }
    }

    func body(content: Content) -> some View {
        if active {
            content
                .foregroundStyle(style == .subtle ? AnyShapeStyle(.secondary) : AnyShapeStyle(Color.primary.opacity(0.55)))
                .overlay {
                    TimelineView(.animation(minimumInterval: 1 / 30)) { ctx in
                        let t = ctx.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: period)
                        let p = min(1, t / sweep)                       // 0…1 during the sweep, then rests
                        let eased = p < 1 ? 0.5 - cos(p * .pi) / 2 : 1  // ease in-out
                        GeometryReader { g in
                            let band = style == .subtle ? max(40, g.size.width * 0.45) : max(60, g.size.width * 0.6)
                            LinearGradient(stops: stops, startPoint: .leading, endPoint: .trailing)
                                .frame(width: band)
                                .offset(x: -band + (g.size.width + band) * eased)
                                .opacity(p < 1 ? 1 : 0)
                        }
                        .mask(content)
                        .allowsHitTesting(false)
                    }
                }
        } else {
            content
        }
    }
}

extension View {
    func shimmer(_ active: Bool = true, style: ShimmerStyle = .subtle) -> some View { modifier(Shimmer(active: active, style: style)) }
}

/// Bottom-of-canvas notice when the preview reports errors, with a one-click fix.
struct PreviewIssuesPill: View {
    @Environment(AppModel.self) private var model
    @State private var showList = false

    var body: some View {
        let n = model.previewIssues.count
        HStack(spacing: 10) {
            Button { showList.toggle() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text("\(n) problem\(n == 1 ? "" : "s") in the preview").font(.system(size: 12, weight: .medium))
                }
            }
            .buttonStyle(.plain)
            .popover(isPresented: $showList, arrowEdge: .top) {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(model.previewIssues, id: \.self) { Text($0).font(.system(size: 11.5, design: .monospaced)).textSelection(.enabled) }
                }
                .padding(12).frame(maxWidth: 460, alignment: .leading)
            }
            Button("Fix") { model.fixIssues() }
                .buttonStyle(.borderedProminent).controlSize(.small)
            Button { model.previewIssues = [] } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)) }
                .buttonStyle(.plain).foregroundStyle(.secondary).help("Dismiss").accessibilityLabel("Dismiss")
        }
        .padding(.leading, 12).padding(.trailing, 10).padding(.vertical, 6)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(.separator))
        .shadow(color: .black.opacity(0.08), radius: 8, y: 2)
    }
}


/// The command list shown while typing "/" in the composer (↑↓ to move, Tab to complete, Enter to run).
struct SlashSuggestions: View {
    let commands: [SlashCommand]
    let selected: Int
    let pick: (SlashCommand) -> Void
    @State private var hovered: SlashCommand?

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            ForEach(Array(commands.enumerated()), id: \.element) { i, c in
                Button { pick(c) } label: {
                    HStack(spacing: 8) {
                        Text(c.name).font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                        if !c.argument.isEmpty {
                            Text(c.argument).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(.tertiary)
                        }
                        Text(c.summary).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 8).padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(i == selected ? Color.appAccent.opacity(0.14) : hovered == c ? Color.primary.opacity(0.05) : .clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hovered = $0 ? c : (hovered == c ? nil : hovered) }
            }
        }
        .padding(.bottom, 4)
        .overlay(alignment: .bottom) { Divider() }
    }
}


/// The same translucent material the native sidebar uses.
struct SidebarMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .sidebar
        v.blendingMode = .behindWindow
        v.state = .followsWindowActiveState
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) {}
}
