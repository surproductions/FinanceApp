import Foundation

struct Payday: Hashable, Sendable {
    /// Day the first deposit arrived.
    var day: Day
    /// Total of all deposits combined into this payday.
    var amount: Cents
    var deposits: Int
}

enum PayCadence: String, Sendable {
    case weekly, biweekly, semimonthly, monthly
    var title: String {
        switch self {
        case .weekly: return "Every week"
        case .biweekly: return "Every two weeks"
        case .semimonthly: return "Twice a month"
        case .monthly: return "Every month"
        }
    }
}

struct PaySource: Hashable, Sendable {
    var payerKey: String
    var name: String
    var cadence: PayCadence?
    var paydays: [Payday]
}

struct PayCycle: Hashable, Sendable {
    var last: Day
    var next: Day
    var source: PaySource?
    /// The next payday was typed in by the user.
    var isManual = false
    /// The predicted payday has passed and the deposit has not shown up yet.
    var isLate = false

    func daysLeft(from today: Day) -> Int { max(0, next - today) }

    /// 0 on payday, 1 when the next one arrives. Drives the sky.
    func progress(on day: Day) -> Double {
        next > last ? min(1, max(0, Double(day - last) / Double(next - last))) : 0
    }
}

enum PayDetector {
    static let splitWindow = 3
    static let minimumPay: Cents = 200_00
    static let lateGrace = 5
    static let fallbackLength = 14

    /// Deposits that could be pay, grouped by payer, biggest total first.
    static func candidates(_ transactions: [Transaction], kinds: [String: AccountKind],
                           transfers: Set<String>, user: UserData) -> [PaySource] {
        let deposits = transactions.filter { t in
            guard t.amount > 0, !transfers.contains(t.id), !TransferDetector.isPeerPayment(t),
                  let kind = kinds[t.accountID], kind == .checking || kind == .savings else { return false }
            if let once = user.overrides[t.id] ?? t.pendingID.flatMap({ user.overrides[$0] }) { return once == .income }
            if let rule = user.rules[UserData.ruleKey(t)] { return rule == .income }
            return true
        }
        return Dictionary(grouping: deposits, by: \.payerKey)
            .map { key, group in
                let days = paydays(from: group)
                return PaySource(payerKey: key, name: group.max { $0.day < $1.day }!.title,
                                 cadence: cadence(of: days), paydays: days)
            }
            .sorted { a, b in
                let x = a.paydays.reduce(0) { $0 + $1.amount }, y = b.paydays.reduce(0) { $0 + $1.amount }
                return x != y ? x > y : a.payerKey < b.payerKey
            }
    }

    /// Combines deposits within three days of the first into one payday, then drops
    /// small extras (such as an expense refund between paychecks).
    static func paydays(from deposits: [Transaction]) -> [Payday] {
        var result: [Payday] = []
        for t in deposits.sorted(by: { ($0.day, $0.id) < ($1.day, $1.id) }) {
            if let last = result.last, t.day - last.day <= splitWindow {
                result[result.count - 1].amount += t.amount
                result[result.count - 1].deposits += 1
            } else {
                result.append(Payday(day: t.day, amount: t.amount, deposits: 1))
            }
        }
        let typical = median(result.map(\.amount))
        return result.filter { $0.amount * 4 >= typical }
    }

    /// Nil when the deposits are not regular.
    static func cadence(of paydays: [Payday]) -> PayCadence? {
        let recent = paydays.suffix(8)
        guard recent.count >= 3 else { return nil }
        let gaps = zip(recent.dropFirst(), recent).map { $0.day - $1.day }
        func share(_ range: ClosedRange<Int>) -> Double {
            Double(gaps.filter(range.contains).count) / Double(gaps.count)
        }
        if share(6...8) >= 0.75 { return .weekly }
        // Biweekly gaps are always about 14. Twice-a-month gaps wander between 13 and 18.
        if share(13...15) >= 0.75, abs(gaps.reduce(0, +) - 14 * gaps.count) <= 1,
           Set(recent.map(\.day.weekday)).count <= 2 { return .biweekly }
        if share(11...20) >= 0.75 { return .semimonthly }
        if share(26...35) >= 0.75 { return .monthly }
        return nil
    }

    static func detect(_ transactions: [Transaction], kinds: [String: AccountKind], transfers: Set<String>,
                       user: UserData, today: Day) -> PayCycle {
        let all = candidates(transactions, kinds: kinds, transfers: transfers, user: user)
        var source: PaySource?
        switch user.payChoice {
        case .payer(let key):
            source = all.first { $0.payerKey == key }
        case .automatic:
            let steady = all.filter { s in
                s.cadence != nil && median(s.paydays.map(\.amount)) >= minimumPay
                    && today - s.paydays.last!.day <= 45
            }
            // A payer the user labelled as income wins over a guess.
            source = steady.first { user.rules["in:" + $0.payerKey] == .income } ?? steady.first
        }
        let past = source?.paydays.filter { $0.day <= today } ?? []
        let last = past.last?.day

        if let chosen = user.nextPayday, chosen > today {
            let start = last ?? chosen.adding(-fallbackLength)
            return PayCycle(last: min(start, today), next: chosen, source: source, isManual: true)
        }
        guard let last else {
            return PayCycle(last: today, next: today.adding(fallbackLength))
        }
        let cadence = source?.cadence ?? .biweekly
        var history = past.map(\.day)
        var next = predict(after: history, cadence: cadence)
        if next <= today, today - next <= lateGrace {
            // Due but not here yet. Expect it tomorrow, so bills still count.
            return PayCycle(last: last, next: today.adding(1), source: source, isLate: next < today)
        }
        while next <= today {
            history.append(next)
            next = predict(after: history, cadence: cadence)
        }
        return PayCycle(last: last, next: next, source: source)
    }

    static func predict(after paydays: [Day], cadence: PayCadence) -> Day {
        let last = paydays.last!
        switch cadence {
        case .weekly: return last.adding(7)
        case .biweekly: return last.adding(14)
        case .monthly:
            return nextOccurrence(of: usualDay(paydays.suffix(6)), after: last, atLeast: 20)
        case .semimonthly:
            // Every other payday falls on the same day of the month.
            let sameSlot = paydays.reversed().enumerated().filter { $0.offset % 2 == 1 }.prefix(4).map(\.element)
            guard !sameSlot.isEmpty else { return last.adding(15) }
            return nextOccurrence(of: usualDay(sameSlot), after: last, atLeast: 8)
        }
    }

    /// The nominal day of the month. Paydays move earlier around weekends, so the later
    /// of two equally common days is the real one. 31 stands for "last day of the month".
    private static func usualDay<S: Sequence>(_ days: S) -> Int where S.Element == Day {
        var counts: [Int: Int] = [:]
        for d in days {
            let atEnd = d.day >= 28 || d.monthKey.last - d <= 2 && isBeforeWeekend(d)
            counts[atEnd ? 31 : d.day, default: 0] += 1
        }
        return counts.max { ($0.value, $0.key) < ($1.value, $1.key) }?.key ?? 1
    }

    private static func isBeforeWeekend(_ d: Day) -> Bool { d.weekday == 5 }

    private static func nextOccurrence(of day: Int, after last: Day, atLeast gap: Int) -> Day {
        var month = last.monthKey
        while true {
            let nominal = month.day(day)
            // Banks pay on the Friday before a weekend.
            let actual = nominal.weekday == 6 ? nominal.adding(-1) : nominal.weekday == 0 ? nominal.adding(-2) : nominal
            if actual - last >= gap { return actual }
            month = month.adding(1)
        }
    }
}

func median(_ values: [Int]) -> Int {
    guard !values.isEmpty else { return 0 }
    let s = values.sorted()
    return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
}
