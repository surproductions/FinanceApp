import Charts
import SwiftUI

enum ChartRange: String, CaseIterable, Identifiable {
    case month = "1M", quarter = "3M", half = "6M", year = "1Y", all = "All"
    var id: String { rawValue }
    var days: Int {
        switch self {
        case .month: return 30
        case .quarter: return 91
        case .half: return 182
        case .year: return 365
        case .all: return 3650
        }
    }
    var spoken: String {
        switch self {
        case .month: return "1 month"
        case .quarter: return "3 months"
        case .half: return "6 months"
        case .year: return "1 year"
        case .all: return "All time"
        }
    }
}

/// A big balance with a line under it. Drag along the line to read any day.
struct BalanceChart: View {
    var title: String
    var points: [BalancePoint]
    /// Owed balances: going down is good news.
    var isDebt = false
    var today: Day
    @Binding var range: ChartRange

    @State private var selectedDate: Date?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var selected: BalancePoint? {
        guard let selectedDate, let first = points.first, let last = points.last else { return nil }
        let day = min(max(Day(date: selectedDate), first.day), last.day)
        return points.last { $0.day <= day }
    }

    var body: some View {
        let shown = selected ?? points.last
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline).foregroundStyle(.secondary)
                Amount(cents: shown?.balance ?? 0)
                    .font(.largeTitle.weight(.semibold)).fontWidth(.expanded)
                    .lineLimit(1).minimumScaleFactor(0.5)
                Text(caption).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)

            if points.count > 1 {
                chart
            } else {
                Text("The line starts once there is more than one day of history.")
                    .font(.footnote).foregroundStyle(.secondary).padding(.vertical, 24)
            }
            Picker("Range", selection: $range) {
                ForEach(ChartRange.allCases) { r in Text(r.rawValue).accessibilityLabel(r.spoken).tag(r) }
            }
            .pickerStyle(.segmented)
        }
        .sensoryFeedback(.selection, trigger: selected?.day)
    }

    private var caption: String {
        guard let first = points.first, let last = points.last else { return "" }
        if let selected { return selected.day.relative(to: today) }
        let change = last.balance - first.balance
        return "\(Money.text(change, whole: true, signed: true)) since \(first.day.short)"
    }

    private var chart: some View {
        let low = points.map(\.balance).min() ?? 0, high = points.map(\.balance).max() ?? 0
        let pad = Double(max(high - low, 100)) * 0.12
        let bottom = Double(low) - pad, top = Double(high) + pad
        return Chart {
            ForEach(points, id: \.day) { p in
                AreaMark(x: .value("Day", p.day.date), yStart: .value("Floor", bottom), yEnd: .value("Balance", Double(p.balance)))
                    .foregroundStyle(LinearGradient(colors: [Color.accentColor.opacity(0.22), Color.accentColor.opacity(0)], startPoint: .top, endPoint: .bottom))
                    .accessibilityHidden(true)
                LineMark(x: .value("Day", p.day.date), y: .value("Balance", Double(p.balance)))
                    .foregroundStyle(Color.accentColor)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    .accessibilityLabel(p.day.medium)
                    .accessibilityValue(Money.text(p.balance))
            }
            if let selected {
                RuleMark(x: .value("Day", selected.day.date)).foregroundStyle(Color.secondary.opacity(0.5)).lineStyle(StrokeStyle(lineWidth: 1))
                PointMark(x: .value("Day", selected.day.date), y: .value("Balance", Double(selected.balance)))
                    .foregroundStyle(Color.accentColor).symbolSize(90)
            }
        }
        .chartYScale(domain: bottom...top)
        .chartXSelection(value: $selectedDate)
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                AxisValueLabel(format: .dateTime.month(.abbreviated).day())
            }
        }
        .chartYAxis {
            AxisMarks(values: .automatic(desiredCount: 3)) { value in
                AxisGridLine().foregroundStyle(Color.track)
                AxisValueLabel { if let v = value.as(Double.self) { Text(Money.compact(Cents(v))) } }
            }
        }
        .frame(height: 180)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .accessibilityIdentifier("balance-chart")
    }
}

extension Money {
    /// "$12.5K" for axis labels.
    static func compact(_ cents: Cents) -> String {
        let dollars = Double(cents) / 100
        let number = abs(dollars).formatted(.number.notation(.compactName).precision(.significantDigits(1...3)))
        return (dollars < 0 ? "\u{2212}" : "") + "$" + number
    }
}
