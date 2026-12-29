import Charts
import SwiftUI

struct TodayView: View {
    @Environment(AppModel.self) private var model
    @Binding var tab: AppTab
    @State private var selectedDay: Day?
    @State private var showsSettings = false
    @State private var showsPay = false

    var body: some View {
        let ledger = model.ledger
        NavigationStack {
            ScrollView {
                VStack(spacing: 0) {
                    HeroView(selectedDay: $selectedDay, showsSettings: $showsSettings)
                        .background {
                            GeometryReader { g in
                                Color.clear.preference(key: HeroBottom.self, value: g.frame(in: .global).maxY)
                            }
                        }
                    VStack(spacing: 14) {
                        ConnectionNotices()
                        if ledger.cycle.source == nil { payPrompt }
                        tiles(ledger)
                        moneyIn(ledger)
                        BillsCard()
                        latest(ledger)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 16)
                }
            }
            .background(Color.page)
            .overlay(alignment: .top) {
                // Keeps the clock readable once the cards slide under it.
                GeometryReader { g in
                    Rectangle().fill(.bar).frame(height: g.safeAreaInsets.top).ignoresSafeArea(edges: .top)
                        .opacity(heroIsGone ? 1 : 0)
                }
                .allowsHitTesting(false)
            }
            .onPreferenceChange(HeroBottom.self) { bottom in heroIsGone = bottom < 70 }
            .toolbar(.hidden, for: .navigationBar)
            .refreshable { await model.refresh() }
            .navigationDestination(for: Transaction.self) { TransactionDetail(id: $0.id) }
        }
        .sheet(isPresented: $showsSettings) { SettingsView() }
        .sheet(isPresented: $showsPay) { NavigationStack { PaySettings().toolbar { DoneButton() } } }
    }

    @State private var heroIsGone = false

    private var payPrompt: some View {
        Card(title: "Your payday is not known yet") {
            Text("Glidepath is counting two weeks ahead until it finds regular deposits. You can pick the payer or type in the date.")
                .font(.subheadline).foregroundStyle(.secondary)
            Button("Set up pay") { showsPay = true }.buttonStyle(.borderedProminent)
        }
    }

    private func tiles(_ ledger: Ledger) -> some View {
        let now = ledger.summary(model.today.monthKey, throughDay: model.today.day)
        let before = ledger.summary(model.today.monthKey.adding(-1), throughDay: model.today.day)
        let worth = ledger.netWorthHistory(days: 90)
        let change = ledger.netWorth - (worth.first(where: { $0.day >= model.today.adding(-30) })?.balance ?? ledger.netWorth)
        return Adaptive {
            Button { tab = .accounts } label: {
                Tile(title: "Net worth", amount: ledger.netWorth, note: "\(Money.text(change, whole: true, signed: true)) in 30 days") {
                    Sparkline(values: worth.map { Double($0.balance) }, color: .accentColor)
                }
            }
            Button { tab = .spending } label: {
                Tile(title: "Spent in \(model.today.monthKey.name)", amount: now.spent,
                     note: before.isComplete ? "\(Money.text(now.spent - before.spent, whole: true, signed: true)) vs \(before.month.short) 1–\(before.throughDay)" : "Through \(model.today.short)") {
                    SpendPace(ledger: ledger)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func moneyIn(_ ledger: Ledger) -> some View {
        let month = model.today.monthKey
        let deposits = ledger.transactions.filter { $0.day.monthKey == month && ledger.isEveryday($0) && ledger.category($0) == .income }
        let total = deposits.reduce(0) { $0 + $1.amount }
        return Card(title: "Money in", trailing: month.name) {
            HStack(alignment: .firstTextBaseline) {
                Amount(cents: total).font(.title2.weight(.semibold))
                Spacer()
                Text("\(deposits.count) deposit\(deposits.count == 1 ? "" : "s")").font(.subheadline).foregroundStyle(.secondary)
            }
            if let source = ledger.cycle.source, let last = source.paydays.last {
                Divider()
                Button { showsPay = true } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(source.name).font(.subheadline.weight(.medium))
                            Text([source.cadence?.title, last.deposits > 1 ? "\(last.deposits) deposits combined" : nil].compactMap { $0 }.joined(separator: " · "))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(Money.text(last.amount)).font(.subheadline.monospacedDigit())
                            Text("Paid \(last.day.short)").font(.caption).foregroundStyle(.secondary)
                        }
                        Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Correct your pay")
            }
        }
    }

    private func latest(_ ledger: Ledger) -> some View {
        let recent = ledger.transactions.filter { ledger.isEveryday($0) }.prefix(6)
        return Card(title: "Latest transactions") {
            if recent.isEmpty {
                Text("Transactions appear here once an account is connected.").font(.subheadline).foregroundStyle(.secondary)
            }
            ForEach(recent) { t in
                NavigationLink(value: t) { TransactionRow(transaction: t, showsDay: true) }.buttonStyle(.plain)
            }
            if !recent.isEmpty {
                Button("See all transactions") { tab = .transactions }.font(.subheadline.weight(.medium))
            }
        }
    }
}

private struct HeroBottom: PreferenceKey {
    static let defaultValue: CGFloat = 1000
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

/// The sky, the big number and the line down to payday.
struct HeroView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @Binding var selectedDay: Day?
    @Binding var showsSettings: Bool

    var body: some View {
        let ledger = model.ledger
        let path = ledger.flightPath
        let point = selectedDay.flatMap { d in path.first { $0.day == d } }
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(status(ledger)).font(.subheadline.weight(.medium))
                Spacer()
                if model.isSyncing { ProgressView().tint(.white).accessibilityLabel("Refreshing") }
                Button { showsSettings = true } label: {
                    Image(systemName: "gearshape.fill").font(.body.weight(.semibold)).frame(width: 44, height: 44)
                }
                .accessibilityLabel("Settings")
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(point.map { heading($0) } ?? "Safe to spend until \(ledger.cycle.next.medium)")
                    .font(.headline)
                Amount(cents: point?.balance ?? ledger.safe.amount, whole: true)
                    .font(.system(size: heroSize, weight: .semibold)).fontWidth(.expanded)
                    .lineLimit(1).minimumScaleFactor(0.4)
                    .accessibilityIdentifier("hero-amount")
                Text(point.map { billsText($0, ledger) } ?? perDay(ledger)).font(.subheadline)
            }
            .accessibilityElement(children: .combine)

            FlightPath(path: path, bills: ledger.billsDue, today: model.today, selectedDay: $selectedDay)

            Breakdown(safe: ledger.safe)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 20)
        .padding(.bottom, 22)
        .background {
            let progress = ledger.cycle.progress(on: selectedDay ?? model.today)
            Sky(progress: progress)
                // More sky behind the status bar, and when the page is pulled down.
                .overlay(alignment: .top) {
                    Sky.colors(progress, dark: scheme == .dark)[0].frame(height: 900).offset(y: -899)
                }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.3), value: selectedDay)
        }
    }

    @ScaledMetric(relativeTo: .largeTitle) private var heroSize: CGFloat = 56

    private func status(_ ledger: Ledger) -> String {
        let days = ledger.cycle.daysLeft(from: model.today)
        if ledger.cycle.isLate { return "Paycheck expected any day" }
        return "\(days) day\(days == 1 ? "" : "s") to payday" + (model.mode == .sample ? " · Sample data" : "")
    }

    private func perDay(_ ledger: Ledger) -> String {
        let days = ledger.cycle.daysLeft(from: model.today)
        if ledger.safe.amount <= 0 { return "Bills, cards and your cushion use all of it" }
        return "About \(Money.text(SafeToSpend.perDay(ledger.safe.amount, days: days), whole: true)) a day"
    }

    private func heading(_ p: FlightPoint) -> String {
        p.isProjected ? "Expected cash, \(p.day.medium)" : "Checking cash, \(p.day.medium)"
    }

    private func billsText(_ p: FlightPoint, _ ledger: Ledger) -> String {
        let names = ledger.billsDue.filter { !$0.isPaid && max($0.due, model.today.adding(1)) == p.day && p.isProjected }
            .map { "\($0.bill.name) \(Money.text($0.bill.amount, whole: true))" }
        if !names.isEmpty { return "After " + names.joined(separator: ", ") }
        if p.day == model.today { return "Today" }
        return p.isProjected ? "No bills due" : "End of day"
    }
}

struct FlightPath: View {
    var path: [FlightPoint]
    var bills: [BillDue]
    var today: Day
    @Binding var selectedDay: Day?

    @State private var selectedDate: Date?

    var body: some View {
        let high = Double(path.map(\.balance).max() ?? 0), low = Double(path.map(\.balance).min() ?? 0)
        // Zoomed to the days shown, but never so far that a small change looks like a plunge.
        let span = max(high - low, abs(high) * 0.2, 100_00)
        let top = high + span * 0.25
        let bottom = low - span * 0.35
        let past = path.filter { !$0.isProjected }
        let future = past.suffix(1) + path.filter(\.isProjected)
        let billDays = Set(bills.filter { !$0.isPaid }.map { max($0.due, today.adding(1)) })
        let selected = selectedDay.flatMap { d in path.first { $0.day == d } }

        VStack(spacing: 6) {
            Chart {
                ForEach(past) { p in
                    AreaMark(x: .value("Day", p.day.date), yStart: .value("Floor", bottom), yEnd: .value("Cash", Double(p.balance)), series: .value("Part", "past area"))
                        .foregroundStyle(LinearGradient(colors: [.white.opacity(0.28), .white.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                        .interpolationMethod(.monotone)
                }
                ForEach(past) { p in
                    LineMark(x: .value("Day", p.day.date), y: .value("Cash", Double(p.balance)), series: .value("Part", "past"))
                        .lineStyle(StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                        .foregroundStyle(.white)
                        .interpolationMethod(.monotone)
                }
                ForEach(Array(future)) { p in
                    LineMark(x: .value("Day", p.day.date), y: .value("Cash", Double(p.balance)), series: .value("Part", "expected"))
                        .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, dash: [2, 6]))
                        .foregroundStyle(.white.opacity(0.95))
                        .interpolationMethod(.monotone)
                }
                ForEach(path.filter { billDays.contains($0.day) }) { p in
                    PointMark(x: .value("Day", p.day.date), y: .value("Cash", Double(p.balance)))
                        .symbolSize(44).foregroundStyle(.white)
                }
                if let selected {
                    RuleMark(x: .value("Day", selected.day.date)).foregroundStyle(.white.opacity(0.6)).lineStyle(StrokeStyle(lineWidth: 1))
                    PointMark(x: .value("Day", selected.day.date), y: .value("Cash", Double(selected.balance)))
                        .symbolSize(150).foregroundStyle(.white)
                }
                if let now = past.last {
                    PointMark(x: .value("Day", now.day.date), y: .value("Cash", Double(now.balance)))
                        .symbol { SunMark() }
                }
            }
            .chartYScale(domain: bottom...top)
            .chartXScale(domain: path.first!.day.date...path.last!.day.date, range: .plotDimension(padding: 14))
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .chartLegend(.hidden)
            .chartXSelection(value: $selectedDate)
            .frame(height: 170)

            HStack {
                label(path.first!.day.short, "Last payday")
                Spacer()
                label(path.last!.day.short, "Next payday")
            }
        }
        .onChange(of: selectedDate) { _, date in
            selectedDay = date.map { min(max(Day(date: $0), path.first!.day), path.last!.day) }
        }
        .sensoryFeedback(.selection, trigger: selectedDay)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Checking cash from last payday to next payday")
        .accessibilityValue(spoken(selected ?? path.first { $0.day == today } ?? path[0]))
        .accessibilityHint("Swipe up or down to read each day")
        .accessibilityAdjustableAction { direction in
            let current = selectedDay ?? today
            let next = current.adding(direction == .increment ? 1 : -1)
            selectedDay = min(max(next, path.first!.day), path.last!.day)
        }
        .accessibilityIdentifier("flight-path")
    }

    private func spoken(_ p: FlightPoint) -> String {
        "\(p.day.relative(to: today)), \(Money.text(p.balance, whole: true))\(p.isProjected ? " expected" : "")"
    }

    private func label(_ day: String, _ caption: String) -> some View {
        VStack(alignment: caption.hasPrefix("Last") ? .leading : .trailing, spacing: 0) {
            Text(day).font(.footnote.weight(.semibold))
            Text(caption).font(.caption2)
        }
    }
}

struct SunMark: View {
    var body: some View {
        ZStack {
            Circle().fill(Color(red: 1, green: 0.8, blue: 0.35).opacity(0.35)).frame(width: 34, height: 34)
            Circle().fill(Color(red: 1, green: 0.84, blue: 0.42)).frame(width: 18, height: 18)
        }
    }
}

/// Shows how the big number was worked out.
struct Breakdown: View {
    var safe: SafeToSpend
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        let parts: [(String, Cents)] = [("Checking", safe.checking), ("Bills", -safe.bills), ("Cards", -safe.cards), ("Cushion", -safe.cushion)]
        Group {
            if size >= .xxLarge {
                VStack(spacing: 6) {
                    ForEach(parts, id: \.0) { p in
                        HStack { Text(p.0); Spacer(); Text(Money.text(p.1, whole: true)).monospacedDigit().fontWeight(.semibold) }
                    }
                }
                .font(.subheadline)
            } else {
                HStack(spacing: 0) {
                    ForEach(parts, id: \.0) { p in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(p.0).font(.caption)
                            Text(Money.text(p.1, whole: true)).font(.subheadline.monospacedDigit().weight(.semibold))
                                .lineLimit(1).minimumScaleFactor(0.7)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
        .padding(12)
        // Dark glass keeps white text readable over the bright horizon.
        .background(.black.opacity(0.34), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

struct Tile<Graphic: View>: View {
    var title: String
    var amount: Cents
    var note: String
    @ViewBuilder var graphic: Graphic

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
            Amount(cents: amount, whole: true).font(.title2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.6)
            graphic.frame(height: 36).accessibilityHidden(true)
            Text(note).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

struct Sparkline: View {
    var values: [Double]
    var color: Color
    var body: some View {
        Chart(Array(values.enumerated()), id: \.offset) { i, v in
            LineMark(x: .value("Day", i), y: .value("Value", v))
                .foregroundStyle(color).lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        }
        .chartXAxis(.hidden).chartYAxis(.hidden)
        .chartYScale(domain: .automatic(includesZero: false))
    }
}

/// This month's running total against last month's, in gray.
struct SpendPace: View {
    var ledger: Ledger
    var body: some View {
        let month = ledger.today.monthKey
        Chart {
            ForEach(running(month.adding(-1)), id: \.0) { d, v in
                LineMark(x: .value("Day", d), y: .value("Spent", v), series: .value("Month", "last"))
                    .foregroundStyle(Color.secondary.opacity(0.45)).lineStyle(StrokeStyle(lineWidth: 1.5))
            }
            ForEach(running(month), id: \.0) { d, v in
                LineMark(x: .value("Day", d), y: .value("Spent", v), series: .value("Month", "this"))
                    .foregroundStyle(Color.spent).lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round))
            }
        }
        .chartXAxis(.hidden).chartYAxis(.hidden)
        .chartXScale(domain: 1...31)
    }
    private func running(_ m: Month) -> [(Int, Double)] {
        var sum = 0
        return ledger.dailySpending(in: m).map { sum += $0.amount; return ($0.day.day, Double(sum)) }
    }
}

struct BillsCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let ledger = model.ledger
        let due = ledger.billsDue
        let paid = ledger.bills.filter { $0.lastPaid >= ledger.cycle.last && !model.user.ignoredBills.contains($0.id) }
        Card(title: "Bills before payday", trailing: due.isEmpty ? nil : "\(Money.text(ledger.safe.bills, whole: true)) left") {
            if due.isEmpty {
                Text(ledger.bills.isEmpty ? "Monthly bills appear after three regular payments." : "Nothing is due before \(ledger.cycle.next.medium).")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            ForEach(due) { b in row(b) }
            if !due.isEmpty {
                Text("Tap a bill to mark it paid.").font(.caption).foregroundStyle(.secondary)
            }
            if !paid.isEmpty {
                Divider()
                Text("Already paid since \(ledger.cycle.last.short): " + paid.map { "\($0.name) (\($0.lastPaid.short))" }.joined(separator: ", "))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func row(_ b: BillDue) -> some View {
        let overdue = b.due < model.today && !b.isPaid
        return Button { model.togglePaid(b) } label: {
            HStack(spacing: 12) {
                Image(systemName: b.isPaid ? "checkmark.circle.fill" : "circle")
                    .font(.title2).foregroundStyle(b.isPaid ? Color.accentColor : .secondary)
                    .contentTransition(.symbolEffect(.replace))
                VStack(alignment: .leading, spacing: 2) {
                    Text(b.bill.name).strikethrough(b.isPaid)
                    Text(b.isPaid ? "Marked paid" : overdue ? "Expected \(b.due.short), not seen yet" : "Due \(b.due.relative(to: model.today))")
                        .font(.caption).foregroundStyle(overdue ? Color.warning : .secondary)
                }
                Spacer(minLength: 8)
                Text((b.bill.isEstimate ? "about " : "") + Money.text(b.bill.amount, whole: b.bill.isEstimate))
                    .monospacedDigit().foregroundStyle(b.isPaid ? .secondary : .primary)
            }
            .contentShape(Rectangle())
            .frame(minHeight: 44)
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.success, trigger: b.isPaid) { _, new in new }
        .contextMenu {
            Button("Not a bill", systemImage: "eye.slash") { model.hideBill(b.bill.id) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(b.isPaid ? [.isButton, .isSelected] : .isButton)
        .accessibilityHint(b.isPaid ? "Marks it unpaid" : "Marks it paid")
        .accessibilityAction(named: "Not a bill") { model.hideBill(b.bill.id) }
        .accessibilityIdentifier("bill-\(b.bill.id)")
    }
}

/// Anything wrong with the data, stated where it matters.
struct ConnectionNotices: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.mode == .live {
            if let problem = model.syncProblem {
                notice("wifi.exclamationmark", "Showing saved data", problem) {
                    Button("Try again") { Task { await model.refresh() } }
                }
            }
            ForEach(model.snapshot.connections) { c in
                switch c.status {
                case .loginRequired:
                    notice("person.badge.key.fill", "\(c.institution) needs you to sign in", "Balances and transactions stopped updating.") {
                        Button("Sign in again") { Task { await model.link(.repair(c.id)) } }
                    }
                case .loading:
                    notice("hourglass", "Loading \(c.institution)", "Plaid is still collecting your history. This can take a few minutes, and bills and pay fill in as it arrives.") { EmptyView() }
                case .error:
                    notice("exclamationmark.triangle.fill", "\(c.institution) could not update", "The saved data is still here. Glidepath tries again at the next refresh.") { EmptyView() }
                case .ok:
                    if let end = c.consentExpiresAt, end.timeIntervalSinceNow < 14 * 86_400 {
                        notice("calendar.badge.exclamationmark", "\(c.institution) access ends \(end.formatted(date: .abbreviated, time: .omitted))", "Renew it to keep getting updates.") {
                            Button("Renew") { Task { await model.link(.repair(c.id)) } }
                        }
                    }
                }
            }
        }
    }

    private func notice<B: View>(_ icon: String, _ title: String, _ text: String, @ViewBuilder action: () -> B) -> some View {
        HStack(alignment: .top, spacing: 12) {
            IconBadge(symbol: icon)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(text).font(.footnote).foregroundStyle(.secondary)
                action().font(.subheadline.weight(.medium)).disabled(model.isLinking)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .background(Color.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

struct DoneButton: ToolbarContent {
    @Environment(\.dismiss) private var dismiss
    var body: some ToolbarContent {
        ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
    }
}
