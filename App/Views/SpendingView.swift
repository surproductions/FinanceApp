import Charts
import SwiftUI

struct SpendingView: View {
    enum Page: String, CaseIterable, Identifiable {
        case month = "Month", compare = "Compare"
        var id: String { rawValue }
    }
    @Environment(AppModel.self) private var model
    @State private var page: Page = .month
    @State private var offset = 0

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    Picker("View", selection: $page) {
                        ForEach(Page.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    if page == .month { MonthPage(offset: $offset) } else { ComparePage() }
                }
                .padding(16)
            }
            .background(Color.page)
            .navigationTitle("Spending")
            .refreshable { await model.refresh() }
            .navigationDestination(for: CategoryMonth.self) { CategoryDetail(category: $0.category, month: $0.month) }
            .navigationDestination(for: Transaction.self) { TransactionDetail(id: $0.id) }
        }
    }
}

struct CategoryMonth: Hashable {
    var category: Category
    var month: Month
}

struct MonthPage: View {
    @Environment(AppModel.self) private var model
    @Binding var offset: Int
    @State private var selectedDate: Date?

    var body: some View {
        let ledger = model.ledger
        let month = model.today.monthKey.adding(offset)
        let summary = ledger.summary(month)
        let through = offset == 0 ? model.today.day : month.length
        let before = ledger.summary(month.adding(-1), throughDay: through)
        let daily = ledger.dailySpending(in: month)
        let selected = selectedDate.map { Day(date: $0) }.flatMap { d in daily.first { $0.day == d } }

        Card {
            HStack {
                step(-1, "Previous month", disabled: month.first <= (ledger.firstEverydayDay ?? model.today))
                Spacer()
                Text(month.nameAndYear).font(.headline)
                Spacer()
                step(1, "Next month", disabled: offset == 0)
            }
            VStack(alignment: .leading, spacing: 2) {
                Amount(cents: selected?.amount ?? summary.spent).font(.largeTitle.weight(.semibold)).fontWidth(.expanded)
                    .lineLimit(1).minimumScaleFactor(0.5)
                Text(selected.map { "Spent \($0.day.relative(to: model.today))" } ?? note(summary, before))
                    .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            chart(daily, month: month, selected: selected?.day)
        }
        .sensoryFeedback(.selection, trigger: selected?.day)

        Card(title: "Categories", trailing: "Tap to set a limit") {
            let rows = categories(summary)
            let biggest = rows.map(\.1).max() ?? 1
            if rows.isEmpty { Text("Nothing spent yet.").foregroundStyle(.secondary) }
            ForEach(rows, id: \.0) { c, amount in
                NavigationLink(value: CategoryMonth(category: c, month: month)) {
                    CategoryRow(category: c, amount: amount, limit: model.user.limits[c.rawValue], biggest: biggest)
                }
                .buttonStyle(.plain)
            }
        }

        let places = ledger.topPlaces(in: month)
        if !places.isEmpty {
            Card(title: "Top places") {
                ForEach(places) { p in
                    HStack(spacing: 12) {
                        IconBadge(symbol: p.category.icon)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(p.name)
                            Text("\(p.visits) time\(p.visits == 1 ? "" : "s") · \(p.category.title)").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(Money.text(p.total)).monospacedDigit()
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private func step(_ by: Int, _ label: String, disabled: Bool) -> some View {
        Button { offset += by; selectedDate = nil } label: {
            Image(systemName: by < 0 ? "chevron.left" : "chevron.right").fontWeight(.semibold).frame(width: 44, height: 44)
        }
        .disabled(disabled)
        .accessibilityLabel(label)
    }

    private func note(_ now: MonthSummary, _ before: MonthSummary) -> String {
        guard before.isComplete else { return "Spent this month" }
        let change = now.spent - before.spent
        return "\(Money.text(abs(change), whole: true)) \(change >= 0 ? "more" : "less") than \(before.month.short) 1–\(before.throughDay)"
    }

    private func categories(_ s: MonthSummary) -> [(Category, Cents)] {
        // A category with a limit stays visible before anything is spent on it.
        var all = s.byCategory.filter { $0.value != 0 }
        for key in model.user.limits.keys { if let c = Category(rawValue: key), all[c] == nil { all[c] = 0 } }
        return all.sorted { ($1.value, $0.key.rawValue) < ($0.value, $1.key.rawValue) }.map { ($0.key, $0.value) }
    }

    private func chart(_ daily: [(day: Day, amount: Cents)], month: Month, selected: Day?) -> some View {
        Chart(daily, id: \.day) { d in
            BarMark(x: .value("Day", d.day.date, unit: .day), y: .value("Spent", max(0, Double(d.amount))), width: .ratio(0.7))
                .foregroundStyle(Color.spent.opacity(selected == nil || selected == d.day ? 1 : 0.35))
                .cornerRadius(3)
                .accessibilityLabel(d.day.medium)
                .accessibilityValue(Money.text(d.amount))
        }
        .chartXScale(domain: month.first.date.addingTimeInterval(-43_200)...month.last.date.addingTimeInterval(43_200))
        .chartXSelection(value: $selectedDate)
        .chartXAxis {
            AxisMarks(values: [1, 8, 15, 22, 29].filter { $0 <= month.length }.map { month.day($0).date }) { _ in
                AxisValueLabel(format: .dateTime.day(), centered: false, anchor: .top)
            }
        }
        .chartYAxis {
            AxisMarks(values: .automatic(desiredCount: 3)) { v in
                AxisGridLine().foregroundStyle(Color.track)
                AxisValueLabel { if let x = v.as(Double.self) { Text(Money.compact(Cents(x))) } }
            }
        }
        .frame(height: 150)
        // Bigger axis labels would leave no room for the bars.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }
}

struct CategoryRow: View {
    var category: Category
    var amount: Cents
    var limit: Cents?
    var biggest: Cents

    var body: some View {
        let over = limit.map { amount > $0 } ?? false
        HStack(spacing: 12) {
            IconBadge(symbol: category.icon)
            VStack(alignment: .leading, spacing: 6) {
                SplitRow(alignment: .firstTextBaseline) {
                    Text(category.title)
                } trailing: {
                    Text(Money.text(amount)).monospacedDigit()
                }
                Meter(fraction: Double(amount) / Double(max(1, limit ?? biggest)), color: over ? .warning : limit == nil ? Color.spent : .accentColor)
                if let limit {
                    HStack(spacing: 4) {
                        if over { Image(systemName: "exclamationmark.triangle.fill") }
                        Text(over ? "\(Money.text(amount - limit, whole: true)) over the \(Money.text(limit, whole: true)) limit"
                                  : "\(Money.text(limit - amount, whole: true)) left of \(Money.text(limit, whole: true))")
                    }
                    .font(.caption.monospacedDigit()).foregroundStyle(over ? Color.warning : .secondary)
                }
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

struct CategoryDetail: View {
    @Environment(AppModel.self) private var model
    var category: Category
    var month: Month
    @State private var editsLimit = false
    @State private var text = ""

    var body: some View {
        let ledger = model.ledger
        let list = ledger.spending(in: month).filter { ledger.category($0) == category }
        let months = (0..<6).reversed().map { ledger.summary(month.adding(-$0)) }
        let limit = model.user.limits[category.rawValue]
        List {
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    CategoryRow(category: category, amount: months.last?.byCategory[category] ?? 0, limit: limit, biggest: months.map { $0.byCategory[category] ?? 0 }.max() ?? 1)
                    Chart(months) { m in
                        BarMark(x: .value("Month", m.month.short), y: .value("Spent", max(0, Double(m.byCategory[category] ?? 0))), width: .ratio(0.55))
                            .foregroundStyle(Color.spent.opacity(m.month == month ? 1 : 0.45)).cornerRadius(4)
                            .annotation(position: .top) {
                                Text(Money.text(m.byCategory[category] ?? 0, whole: true)).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                            }
                        if let limit, m.id == months.last?.id {
                            RuleMark(y: .value("Limit", Double(limit))).lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3])).foregroundStyle(Color.accentColor)
                        }
                    }
                    .chartYAxis(.hidden)
                    .frame(height: 150)
                }
            }
            .listRowBackground(Color.card)
            Section {
                Button(limit == nil ? "Set a monthly limit" : "Change the limit") {
                    text = limit.map { Money.text($0, whole: $0 % 100 == 0).filter { $0 != "$" } } ?? ""
                    editsLimit = true
                }
                if limit != nil { Button("Remove the limit", role: .destructive) { model.setLimit(nil, for: category) } }
            }
            .listRowBackground(Color.card)
            Section(month.nameAndYear) {
                if list.isEmpty { Text("No transactions.").foregroundStyle(.secondary) }
                ForEach(list) { t in NavigationLink(value: t) { TransactionRow(transaction: t, showsDay: true) } }
            }
            .listRowBackground(Color.card)
        }
        .scrollContentBackground(.hidden)
        .background(Color.page)
        .navigationTitle(category.title)
        .navigationBarTitleDisplayMode(.inline)
        .alert("Monthly limit for \(category.title)", isPresented: $editsLimit) {
            AmountField(title: "Amount", text: $text)
            Button("Save") { if let c = Money.parse(text), c > 0 { model.setLimit(c, for: category) } }
            Button("Cancel", role: .cancel) {}
        }
    }
}

struct ComparePage: View {
    @Environment(AppModel.self) private var model
    @State private var baseline: Month?

    var body: some View {
        let ledger = model.ledger
        let months = ledger.comparison()
        let now = months[months.count - 1]
        let base = months.first { $0.month == baseline } ?? months[months.count - 2]
        let changes = Ledger.changes(from: base, to: now)

        Card(title: "Days 1–\(model.today.day) of each month") {
            HStack(spacing: 16) {
                key("Money in", .moneyIn)
                key("Spent", .spent)
            }
            Chart(months) { m in
                bar(m, "Money in", m.moneyIn, .moneyIn)
                bar(m, "Spent", m.spent, .spent)
            }
            .chartXAxis { AxisMarks { _ in AxisValueLabel() } }
            .chartYAxis {
                AxisMarks(values: .automatic(desiredCount: 3)) { v in
                    AxisGridLine().foregroundStyle(Color.track)
                    AxisValueLabel { if let x = v.as(Double.self) { Text(Money.compact(Cents(x))) } }
                }
            }
            .frame(height: 170)
            table(months, base: base.month)
        }

        Card(title: "\(now.month.name) against \(base.month.name)", trailing: "Biggest change first") {
            if !base.isComplete {
                Text("\(base.month.name) is only partly on record, so this comparison is not complete.").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(changes) { c in
                HStack(spacing: 12) {
                    IconBadge(symbol: c.category.icon)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(c.category.title)
                        Text("\(Money.text(c.before, whole: true)) → \(Money.text(c.now, whole: true))")
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Label(Money.text(abs(c.change), whole: true), systemImage: c.change > 0 ? "arrow.up" : c.change < 0 ? "arrow.down" : "equal")
                        .labelStyle(ChangeLabel())
                        .foregroundStyle(c.change > 0 ? Color.spent : .primary)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(c.category.title), \(Money.text(abs(c.change), whole: true)) \(c.change > 0 ? "more" : c.change < 0 ? "less" : "changed"), from \(Money.text(c.before, whole: true)) to \(Money.text(c.now, whole: true))")
            }
        }
    }

    private func key(_ text: String, _ color: Color) -> some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 3).fill(color).frame(width: 12, height: 12)
            Text(text).font(.caption)
        }
    }

    private func bar(_ m: MonthSummary, _ series: String, _ cents: Cents, _ color: Color) -> some ChartContent {
        BarMark(x: .value("Month", m.month.short), y: .value(series, max(0, Double(cents))), width: .fixed(14))
            .position(by: .value("Kind", series), span: .fixed(32))
            .foregroundStyle(color)
            .cornerRadius(4)
            .accessibilityLabel("\(m.month.name), \(series)")
            .accessibilityValue(Money.text(cents, whole: true))
    }

    @ViewBuilder private func table(_ months: [MonthSummary], base: Month) -> some View {
        let rows = Array(months.reversed())
        Grid(alignment: .trailing, horizontalSpacing: 8, verticalSpacing: 0) {
            GridRow {
                Text("Month").gridColumnAlignment(.leading)
                Text("In"); Text("Spent"); Text("Left over")
            }
            .font(.caption).foregroundStyle(.secondary).padding(.bottom, 4)
            ForEach(rows) { m in
                Divider()
                GridRow {
                    HStack(spacing: 4) {
                        Text(m.month.short).fontWeight(m.month == model.today.monthKey || m.month == base ? .semibold : .regular)
                        if m.month == base { Image(systemName: "arrow.left.and.right").font(.caption2) }
                        if !m.isComplete { Text("partial").font(.caption2).foregroundStyle(.secondary) }
                    }
                    Text(Money.text(m.moneyIn, whole: true))
                    Text(Money.text(m.spent, whole: true))
                    Text(Money.text(m.left, whole: true)).foregroundStyle(m.left < 0 ? Color.warning : .primary)
                }
                .font(.subheadline.monospacedDigit())
                .lineLimit(1).minimumScaleFactor(0.6)
                .frame(minHeight: 40)
                .contentShape(Rectangle())
                .onTapGesture { if m.month != model.today.monthKey { baseline = m.month } }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(m.month == model.today.monthKey ? [] : .isButton)
                .accessibilityHint(m.month == model.today.monthKey ? "" : "Compares with this month")
            }
        }
        Text("Tap a month to compare it with \(model.today.monthKey.name).").font(.caption).foregroundStyle(.secondary)
    }
}

struct ChangeLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon.font(.caption.weight(.bold))
            configuration.title.font(.body.monospacedDigit().weight(.medium))
        }
    }
}
