import SwiftUI
import UniformTypeIdentifiers


// MARK: - Usage

/// Usage details, shown in a sidebar on the right of the home page: flat sections, no cards.
struct UsageSidebar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let cal = Calendar.current
        let today = model.tokens(since: cal.startOfDay(for: .now))
        let week = model.tokens(since: cal.date(byAdding: .day, value: -7, to: .now)!)
        let all = model.tokens(since: .distantPast)
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                // Plan
                HStack(alignment: .firstTextBaseline) {
                    Text("Plan limits").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary).textCase(.uppercase)
                    Spacer()
                    UpdatedAgoButton().frame(height: 18)
                }
                .padding(.bottom, 14)
                if let l = model.limits {
                    VStack(alignment: .leading, spacing: 18) {
                        LimitBar(title: "Current session", window: l.session, resetStyle: .time)
                        LimitBar(title: "This week", window: l.week, resetStyle: .day)
                    }
                } else {
                    Text(model.refreshingLimits ? "Checking your plan…" : "No data yet.")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                }

                Divider().padding(.vertical, 22)

                // Tokens
                Text("Tokens used here").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary).textCase(.uppercase)
                    .padding(.bottom, 10)
                Text(today.total.compact)
                    .font(.system(size: 30, weight: .semibold).monospacedDigit())
                Text("today · \(today.requests) request\(today.requests == 1 ? "" : "s") · \(today.output.compact) output")
                    .font(.system(size: 11.5)).foregroundStyle(.secondary)
                    .padding(.bottom, 16)
                UsageWeekChart(records: model.usage)
                    .padding(.bottom, 14)
                let avg = model.averagePerRequest(since: cal.date(byAdding: .day, value: -7, to: .now)!)
                statRow("Avg per request", avg.tokens.compact,
                        detail: avg.seconds.map { "≈ \(Int($0.rounded())) s" } ?? "7 days")
                Divider()
                statRow("Last 7 days", week.total.compact, detail: "\(week.requests) requests")
                Divider()
                statRow("All time", all.total.compact, detail: "\(all.requests) requests")
            }
            .padding(.horizontal, 18).padding(.vertical, 20)
        }
        .background(.bar)
    }

    private func statRow(_ label: String, _ value: String, detail: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).font(.system(size: 12.5))
            Spacer()
            Text(detail).font(.system(size: 11)).foregroundStyle(.tertiary)
            Text(value).font(.system(size: 12.5, weight: .semibold).monospacedDigit()).frame(minWidth: 44, alignment: .trailing)
        }
        .padding(.vertical, 9)
    }
}

struct UsageSection: View {
    @Environment(AppModel.self) private var model
    @AppStorage("usageSidebar") private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Compact row: session + week at a glance. Click the row to open details in the sidebar; click "… ago" to refresh.
            let toggle = { withMotion(.snappy(duration: 0.25)) { expanded.toggle() } }
            HStack(spacing: 10) {
                Button(action: toggle) {
                    HStack(spacing: 14) {
                        Image(systemName: "gauge.with.dots.needle.33percent")
                            .font(.system(size: 12)).foregroundStyle(.secondary)
                        MiniLimit(title: "Session", window: model.limits?.session)
                        MiniLimit(title: "Week", window: model.limits?.week)
                        Spacer(minLength: 0)
                    }
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(expanded ? "Hide usage" : "Show usage")

                UpdatedAgoButton()

                Button(action: toggle) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(expanded ? 180 : 0))
                        .frame(width: 16, height: 34)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(expanded ? "Hide usage" : "Show usage")
                .accessibilityLabel(expanded ? "Hide usage" : "Show usage")
            }
            .padding(.horizontal, 12)
            .frame(height: 34)
            .background(.background, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.1)))
            .shadow(color: .black.opacity(0.04), radius: 6, y: 2)

        }
        .task {
            // Refresh plan limits on open if they're missing or older than 10 minutes.
            if Prefs.autoRefreshLimits, (model.limits?.updatedAt ?? 0) < Date().timeIntervalSince1970 - 600 { model.refreshLimits() }
        }
    }

    private var refreshButton: some View {
        Button { model.refreshLimits() } label: {
            HStack(spacing: 4) {
                Image(systemName: "arrow.clockwise")
                Text("Refresh")
            }
            .font(.system(size: 11.5))
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.secondary)
        .disabled(model.refreshingLimits)
        .help("Check plan limits")
    }
}

/// Muted "12 seconds ago" that refreshes the plan limits when clicked.
struct UpdatedAgoButton: View {
    @Environment(AppModel.self) private var model
    @State private var hover = false

    var body: some View {
        Button { model.refreshLimits() } label: {
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                HStack(spacing: 4) {
                    if model.refreshingLimits {
                        ProgressView().controlSize(.mini)
                        Text("Refreshing…")
                    } else if let t = model.limits?.updatedAt {
                        if hover { Image(systemName: "arrow.clockwise").font(.system(size: 9.5, weight: .semibold)) }
                        Text(Self.ago(ctx.date.timeIntervalSince1970 - t))
                    } else {
                        Image(systemName: "arrow.clockwise").font(.system(size: 9.5, weight: .semibold))
                        Text("Refresh")
                    }
                }
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(hover ? .secondary : .tertiary)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(model.refreshingLimits)
        .onHover { hover = $0 }
        .help("Refresh")
    }

    static func ago(_ s: Double) -> String {
        let s = max(0, Int(s))
        switch s {
        case ..<5: return "just now"
        case ..<60: return "\(s) seconds ago"
        case ..<120: return "1 min ago"
        case ..<3600: return "\(s / 60) min ago"
        case ..<7200: return "1 hour ago"
        case ..<86400: return "\(s / 3600) hours ago"
        default: return "\(s / 86400) day\(s / 86400 == 1 ? "" : "s") ago"
        }
    }
}

/// "Session 52% ▬▬▬" — label, percentage and a tiny bar.
struct MiniLimit: View {
    var title: String
    var window: LimitWindow?

    var body: some View {
        let u = min(1, max(0, window?.utilization ?? 0))
        let color: Color = u >= 0.9 ? .red : (u >= 0.7 ? .orange : .accentColor)
        HStack(spacing: 6) {
            Text(title).font(.system(size: 11.5)).foregroundStyle(.secondary)
            Text(window == nil ? "–" : "\(Int((u * 100).rounded()))%")
                .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(u >= 0.7 ? color : .primary)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.08))
                Capsule().fill(color).frame(width: max(3, 48 * u))
            }
            .frame(width: 48, height: 4)
        }
    }
}

struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 14) { content }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(.background, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.1)))
            .shadow(color: .black.opacity(0.04), radius: 6, y: 2)
    }
}

struct PlanCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Card {
            Label("Plan limits", systemImage: "gauge.with.dots.needle.33percent")
                .font(.system(size: 13, weight: .semibold))
            if let l = model.limits {
                LimitBar(title: "Current session", window: l.session, resetStyle: .time)
                LimitBar(title: "This week", window: l.week, resetStyle: .day)
                Text("Updated \(Date(timeIntervalSince1970: l.updatedAt).formatted(.relative(presentation: .named)))")
                    .font(.system(size: 11)).foregroundStyle(.tertiary)
            } else {
                Text(model.refreshingLimits ? "Checking your plan…" : "No data yet. Click Refresh.")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
        }
    }
}

struct LimitBar: View {
    enum ResetStyle { case time, day }
    var title: String
    var window: LimitWindow?
    var resetStyle: ResetStyle

    var body: some View {
        let u = min(1, max(0, window?.utilization ?? 0))
        let color: Color = u >= 0.9 ? .red : (u >= 0.7 ? .orange : .accentColor)
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.system(size: 12, weight: .medium))
                Spacer()
                Text(window == nil ? "n/a" : "\(Int((u * 100).rounded()))%")
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .foregroundStyle(u >= 0.7 ? color : .primary)
            }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.08))
                    Capsule().fill(color).frame(width: max(4, g.size.width * u))
                }
            }
            .frame(height: 6)
            if let w = window, w.resetsAt > 0 {
                let d = Date(timeIntervalSince1970: w.resetsAt)
                Text("Resets \(resetStyle == .time ? d.formatted(date: .omitted, time: .shortened) : d.formatted(.dateTime.weekday(.wide).hour().minute()))")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
    }
}

struct TokensCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let cal = Calendar.current
        let today = model.tokens(since: cal.startOfDay(for: .now))
        let week = model.tokens(since: cal.date(byAdding: .day, value: -7, to: .now)!)
        let all = model.tokens(since: .distantPast)
        Card {
            Label("Tokens used here", systemImage: "number")
                .font(.system(size: 13, weight: .semibold))
            VStack(alignment: .leading, spacing: 2) {
                Text(today.total.compact)
                    .font(.system(size: 26, weight: .semibold).monospacedDigit())
                Text("today · \(today.requests) request\(today.requests == 1 ? "" : "s") · \(today.output.compact) output")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Divider()
            HStack(spacing: 0) {
                Stat(label: "Last 7 days", value: week.total.compact)
                Stat(label: "All time", value: all.total.compact)
                Stat(label: "Requests", value: "\(all.requests)")
            }
        }
    }

    struct Stat: View {
        var label: String, value: String
        var body: some View {
            VStack(alignment: .leading, spacing: 2) {
                Text(value).font(.system(size: 14, weight: .semibold).monospacedDigit())
                Text(label).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

