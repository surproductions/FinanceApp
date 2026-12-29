import Foundation

struct SafeToSpend: Hashable, Sendable {
    var checking: Cents
    var bills: Cents
    var cards: Cents
    var cushion: Cents
    var amount: Cents { checking - bills - cards - cushion }

    static func perDay(_ amount: Cents, days: Int) -> Cents { max(0, amount) / max(1, days) }
}

struct FlightPoint: Hashable, Identifiable, Sendable {
    var day: Day
    var balance: Cents
    var isProjected: Bool
    var id: Int { day.number }
}

struct MonthSummary: Hashable, Identifiable, Sendable {
    var month: Month
    /// Last day of the month that was counted.
    var throughDay: Int
    var moneyIn: Cents = 0
    var byCategory: [Category: Cents] = [:]
    /// False when the history starts after this month began.
    var isComplete = true
    var spent: Cents { byCategory.values.reduce(0, +) }
    var left: Cents { moneyIn - spent }
    var id: Month { month }
}

struct CategoryChange: Hashable, Identifiable, Sendable {
    var category: Category
    var now: Cents
    var before: Cents
    var change: Cents { now - before }
    var id: Category { category }
}

struct Place: Hashable, Identifiable, Sendable {
    var key: String
    var name: String
    var total: Cents
    var visits: Int
    var category: Category
    var id: String { key }
}

/// Every number in the app, worked out from the raw data and the user's choices.
/// It never reads the clock: `today` is passed in, so results can be tested.
struct Ledger: Sendable {
    let today: Day
    let user: UserData
    let accounts: [Account]
    let transactions: [Transaction]
    let categories: [String: Category]
    let transfers: Set<String>
    let cycle: PayCycle
    let payCandidates: [PaySource]
    let bills: [Bill]
    let billsDue: [BillDue]
    let safe: SafeToSpend
    let history: [String: [BalancePoint]]
    private let kinds: [String: AccountKind]

    init(snapshot: Snapshot, user: UserData, today: Day) {
        self.today = today
        self.user = user
        accounts = snapshot.accounts + user.manualAccounts.map(\.account)
        let kinds = Dictionary(accounts.map { ($0.id, $0.kind) }, uniquingKeysWith: { a, _ in a })
        self.kinds = kinds
        transactions = snapshot.transactions.sorted {
            $0.day != $1.day ? $0.day > $1.day : ($0.pending != $1.pending ? $0.pending : $0.id < $1.id)
        }
        transfers = TransferDetector.find(transactions, kinds: kinds)
        payCandidates = PayDetector.candidates(transactions, kinds: kinds, transfers: transfers, user: user)
        cycle = PayDetector.detect(transactions, kinds: kinds, transfers: transfers, user: user, today: today)
        categories = Ledger.categorize(transactions, kinds: kinds, transfers: transfers,
                                       payer: cycle.source?.payerKey, user: user)
        let everyday = transactions.filter { kinds[$0.accountID]?.isEveryday == true }
        bills = BillDetector.detect(everyday, categories: categories, today: today)
        billsDue = BillDetector.dueBefore(cycle.next, bills, user: user)

        let pendingByAccount = Dictionary(grouping: transactions.filter(\.pending), by: \.accountID)
        let checking = accounts.filter { $0.kind == .checking }.reduce(0) { sum, a in
            // Without a reported available balance, take pending transactions off ourselves.
            sum + (a.available ?? a.balance + (pendingByAccount[a.id] ?? []).reduce(0) { $0 + $1.amount })
        }
        safe = SafeToSpend(
            checking: checking,
            bills: billsDue.filter { !$0.isPaid }.reduce(0) { $0 + $1.bill.amount },
            cards: accounts.filter { $0.kind == .credit }.reduce(0) { $0 + max(0, $1.balance) },
            cushion: user.cushion)

        var history = snapshot.history
        for m in user.manualAccounts { history[m.id] = m.history }
        self.history = history
    }

    // MARK: Categories

    static func categorize(_ transactions: [Transaction], kinds: [String: AccountKind], transfers: Set<String>,
                           payer: String?, user: UserData) -> [String: Category] {
        var result: [String: Category] = [:]
        for t in transactions {
            result[t.id] = category(t, kinds[t.accountID], transfers.contains(t.id), payer, user)
        }
        return result
    }

    private static func category(_ t: Transaction, _ kind: AccountKind?, _ isTransfer: Bool,
                                 _ payer: String?, _ user: UserData) -> Category {
        if let once = user.overrides[t.id] ?? t.pendingID.flatMap({ user.overrides[$0] }) { return once }
        if let always = user.rules[UserData.ruleKey(t)] { return always }
        if isTransfer { return .transfer }
        if t.amount > 0, let payer, t.payerKey == payer, kind == .checking || kind == .savings { return .income }
        // A refund goes back to wherever the purchases from that shop were filed.
        if t.amount > 0, let purchases = user.rules["out:" + t.payerKey], purchases.isSpending { return purchases }
        guard let mapped = Category.fromPlaid(primary: t.primary, detailed: t.detailed) else { return .other }
        // The transfer detector already decided this is not one (for example, Zelle to a person).
        if mapped == .transfer { return .other }
        if mapped == .income && t.amount < 0 { return .other }
        return mapped
    }

    func category(_ t: Transaction) -> Category { categories[t.id] ?? .other }
    func account(_ id: String) -> Account? { accounts.first { $0.id == id } }

    /// Counts toward spending or income, and not only toward an account's own page.
    func isEveryday(_ t: Transaction) -> Bool { kinds[t.accountID]?.isEveryday == true }

    // MARK: Today

    /// Checking cash for each day from the last payday to the next one.
    var flightPath: [FlightPoint] {
        let checkingIDs = Set(accounts.filter { $0.kind == .checking }.map(\.id))
        var change: [Day: Cents] = [:]
        for t in transactions where checkingIDs.contains(t.accountID) { change[t.day, default: 0] += t.amount }

        var past: [FlightPoint] = []
        var balance = safe.checking
        for day in Day.range(cycle.last, today).reversed() {
            past.append(FlightPoint(day: day, balance: balance, isProjected: false))
            balance -= change[day] ?? 0
        }
        var future: [FlightPoint] = []
        balance = safe.checking
        var drops: [Day: Cents] = [:]
        // A bill due today or earlier has not left the account yet, so take it off tomorrow.
        for b in billsDue where !b.isPaid { drops[max(b.due, today.adding(1)), default: 0] += b.bill.amount }
        for day in Day.range(today.adding(1), cycle.next) {
            balance -= drops[day] ?? 0
            future.append(FlightPoint(day: day, balance: balance, isProjected: true))
        }
        return past.reversed() + future
    }

    var netWorth: Cents { accounts.reduce(0) { $0 + $1.net } }

    // MARK: Months

    func summary(_ month: Month, throughDay: Int? = nil) -> MonthSummary {
        let limit = min(throughDay ?? month.length, month.length)
        var s = MonthSummary(month: month, throughDay: limit)
        let end = month.day(limit)
        for t in transactions where t.day >= month.first && t.day <= end && isEveryday(t) {
            let c = category(t)
            if c == .income { s.moneyIn += t.amount } else if c.isSpending { s.byCategory[c, default: 0] -= t.amount }
        }
        s.isComplete = (firstEverydayDay ?? today) <= month.first
        return s
    }

    var firstEverydayDay: Day? { transactions.last(where: isEveryday)?.day }

    /// The last six months, oldest first, each counted only up to today's day of the
    /// month so a half-finished month is compared fairly.
    func comparison(months: Int = 6) -> [MonthSummary] {
        (0..<months).reversed().map { summary(today.monthKey.adding(-$0), throughDay: today.day) }
    }

    /// Every category in either month, biggest change first.
    static func changes(from before: MonthSummary, to now: MonthSummary) -> [CategoryChange] {
        Set(before.byCategory.keys).union(now.byCategory.keys)
            .map { CategoryChange(category: $0, now: now.byCategory[$0] ?? 0, before: before.byCategory[$0] ?? 0) }
            .sorted {
                abs($0.change) != abs($1.change) ? abs($0.change) > abs($1.change)
                    : $0.category.rawValue < $1.category.rawValue
            }
    }

    func spending(in month: Month) -> [Transaction] {
        transactions.filter { $0.day.monthKey == month && isEveryday($0) && category($0).isSpending }
    }

    func dailySpending(in month: Month) -> [(day: Day, amount: Cents)] {
        var totals: [Day: Cents] = [:]
        for t in spending(in: month) { totals[t.day, default: 0] -= t.amount }
        let end = month == today.monthKey ? today : month.last
        return Day.range(month.first, end).map { ($0, totals[$0] ?? 0) }
    }

    func topPlaces(in month: Month, limit: Int = 6) -> [Place] {
        Dictionary(grouping: spending(in: month), by: \.payerKey)
            .map { key, group in
                Place(key: key, name: group[0].title, total: -group.reduce(0) { $0 + $1.amount },
                      visits: group.filter { $0.amount < 0 }.count, category: category(group[0]))
            }
            .filter { $0.total > 0 }
            .sorted { ($1.total, $0.key) < ($0.total, $1.key) }
            .prefix(limit).map { $0 }
    }

    // MARK: Balances over time

    /// Daily balances, oldest first. Everyday accounts are worked backwards from today's
    /// balance through their transactions. Others use the balances recorded each day.
    func balances(_ account: Account, from start: Day) -> [BalancePoint] {
        if account.kind.isEveryday && !account.isManual {
            let own = transactions.filter { $0.accountID == account.id && !$0.pending }
            guard let first = own.last?.day else { return [BalancePoint(day: today, balance: account.balance)] }
            var change: [Day: Cents] = [:]
            for t in own { change[t.day, default: 0] += t.amount }
            var result: [BalancePoint] = []
            var balance = account.balance
            for day in Day.range(max(start, first.adding(-1)), today).reversed() {
                result.append(BalancePoint(day: day, balance: balance))
                balance -= (account.kind.isDebt ? -1 : 1) * (change[day] ?? 0)
            }
            return result.reversed()
        }
        var known = Dictionary((history[account.id] ?? []).map { ($0.day, $0.balance) }, uniquingKeysWith: { _, b in b })
        known[today] = account.balance
        let first = known.keys.min()!
        var balance = known[first]!
        var result: [BalancePoint] = []
        for day in Day.range(first, today) {
            balance = known[day] ?? balance
            if day >= start { result.append(BalancePoint(day: day, balance: balance)) }
        }
        return result
    }

    /// Net worth per day. An account with no record that far back is held at its first known balance.
    func netWorthHistory(days: Int) -> [BalancePoint] {
        let start = max(today.adding(-days), firstEverydayDay ?? today.adding(-1))
        var totals: [Day: Cents] = [:]
        for account in accounts {
            let points = balances(account, from: start)
            guard let first = points.first else { continue }
            let byDay = Dictionary(points.map { ($0.day, $0.balance) }, uniquingKeysWith: { _, b in b })
            for day in Day.range(start, today) {
                totals[day, default: 0] += (account.kind.isDebt ? -1 : 1) * (byDay[day] ?? first.balance)
            }
        }
        return Day.range(start, today).map { BalancePoint(day: $0, balance: totals[$0] ?? 0) }
    }

    /// Money in and out of one account. Buying or selling inside a brokerage moves nothing in or out.
    func flows(accountID: String, since start: Day) -> (moneyIn: Cents, moneyOut: Cents) {
        var moneyIn = 0, moneyOut = 0
        for t in transactions where t.accountID == accountID && t.day >= start {
            if t.detailed == "INVESTMENT_BUY" || t.detailed == "INVESTMENT_SELL" { continue }
            if t.amount > 0 { moneyIn += t.amount } else { moneyOut -= t.amount }
        }
        return (moneyIn, moneyOut)
    }
}
