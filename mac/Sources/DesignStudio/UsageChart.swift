import SwiftUI
import Charts

/// Tokens per day for the last 7 days. One series: today in full accent, earlier days softer; hover shows the exact value.
struct UsageWeekChart: View {
    let records: [UsageRecord]
    @State private var hovered: Date?

    private struct Day: Identifiable { let date: Date; let tokens: Int; let requests: Int; var id: Date { date } }

    private var days: [Day] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: .now)
        return (0..<7).reversed().map { offset in
            let start = cal.date(byAdding: .day, value: -offset, to: today)!
            let end = cal.date(byAdding: .day, value: 1, to: start)!
            let rs = records.filter { $0.at >= start.timeIntervalSince1970 && $0.at < end.timeIntervalSince1970 }
            return Day(date: start, tokens: rs.reduce(0) { $0 + $1.total }, requests: rs.count)
        }
    }

    var body: some View {
        let data = days
        let today = Calendar.current.startOfDay(for: .now)
        let shown = hovered.flatMap { h in data.first { Calendar.current.isDate($0.date, inSameDayAs: h) } }
        VStack(alignment: .leading, spacing: 8) {
            // Readout: hovered day, else a quiet total.
            HStack(alignment: .firstTextBaseline) {
                if let d = shown {
                    Text(d.date.formatted(.dateTime.weekday(.wide)))
                        .font(.system(size: 11.5, weight: .medium))
                    Spacer()
                    Text("\(d.tokens.compact) · \(d.requests) req").font(.system(size: 11.5).monospacedDigit()).foregroundStyle(.secondary)
                } else {
                    Text("Last 7 days").font(.system(size: 11.5)).foregroundStyle(.secondary)
                    Spacer()
                    Text(data.reduce(0) { $0 + $1.tokens }.compact).font(.system(size: 11.5).monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            Chart(data) { d in
                BarMark(x: .value("Day", d.date, unit: .day), y: .value("Tokens", d.tokens), width: .ratio(0.55))
                    .foregroundStyle(Color.appAccent.opacity(d.date == today || shown?.date == d.date ? 1 : 0.45))
                    .clipShape(UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4))
            }
            .chartXSelection(value: $hovered)
            .chartXAxis {
                AxisMarks(values: .stride(by: .day)) { v in
                    AxisValueLabel(format: .dateTime.weekday(.narrow), centered: true)
                        .font(.system(size: 10))
                }
            }
            .chartYAxis {
                AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { v in
                    AxisGridLine().foregroundStyle(Color.primary.opacity(0.08))
                    AxisValueLabel {
                        if let n = v.as(Int.self) { Text(n.compact).font(.system(size: 9.5)).foregroundStyle(.tertiary) }
                    }
                }
            }
            .frame(height: 110)
            .accessibilityLabel("Tokens per day for the last 7 days")
        }
    }
}
