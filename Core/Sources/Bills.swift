import Foundation

struct Bill: Identifiable, Hashable, Sendable {
    /// Payer key, plus the amount when one payer has several bills.
    var id: String
    var name: String
    var category: Category
    /// Expected amount, as a positive number.
    var amount: Cents
    /// The amount changes from month to month, so it is a guess.
    var isEstimate: Bool
    var dayOfMonth: Int
    var lastPaid: Day
    var nextDue: Day
}

struct BillDue: Identifiable, Hashable, Sendable {
    var bill: Bill
    var due: Day
    var isPaid: Bool
    var id: String { BillDue.key(bill.id, due) }
    static func key(_ billID: String, _ due: Day) -> String { billID + "|" + due.iso }
}

enum BillDetector {
    static let monthly = 24...38
    /// After this many days without a payment, the bill is assumed to have ended.
    static let lateGrace = 10

    static func detect(_ transactions: [Transaction], categories: [String: Category], today: Day) -> [Bill] {
        let payments = transactions.filter {
            $0.amount < 0 && $0.day <= today && categories[$0.id]?.isSpending == true
        }
        var bills: [Bill] = []
        for (key, group) in Dictionary(grouping: payments, by: \.payerKey) {
            let sorted = group.sorted { ($0.day, $0.id) < ($1.day, $1.id) }
            if let bill = bill(id: key, sorted, categories, today, sameAmount: false) {
                bills.append(bill)
                continue
            }
            // A shop with both a subscription and ordinary purchases, or two policies with
            // one insurer: look for the same amount every month.
            var clusters: [[Transaction]] = []
            for t in sorted {
                if let i = clusters.firstIndex(where: { close($0.last!.amount, t.amount, percent: 2) }) {
                    clusters[i].append(t)
                } else {
                    clusters.append([t])
                }
            }
            for c in clusters {
                if let bill = bill(id: "\(key)@\(-c[0].amount)", c, categories, today, sameAmount: true) {
                    bills.append(bill)
                }
            }
        }
        return bills.sorted { ($0.nextDue, $0.id) < ($1.nextDue, $1.id) }
    }

    private static func close(_ a: Cents, _ b: Cents, percent: Int) -> Bool {
        abs(a - b) * 100 <= max(abs(a), abs(b)) * percent
    }

    private static func bill(id: String, _ all: [Transaction], _ categories: [String: Category],
                             _ today: Day, sameAmount: Bool) -> Bill? {
        let recent = Array(all.suffix(6))
        guard recent.count >= 3, let last = recent.last else { return nil }
        let gaps = zip(recent.dropFirst(), recent).map { $0.day - $1.day }
        guard gaps.filter(monthly.contains).count * 4 >= gaps.count * 3, monthly.contains(gaps.last!) else { return nil }

        let amounts = recent.map { -$0.amount }
        let steady = close(amounts.min()!, amounts.max()!, percent: 2)
        let category = categories[last.id] ?? .other
        // Eating out once a month is a habit, not a bill, unless the price never changes.
        let habits: Set<Category> = [.dining, .groceries, .shopping, .cash, .transport, .travel, .entertainment, .personal]
        if habits.contains(category) && !steady { return nil }
        guard amounts.max()! <= amounts.min()! * 3 else { return nil }

        let settled = amounts.count >= 2 && close(amounts[amounts.count - 1], amounts[amounts.count - 2], percent: 2)
        let amount = settled ? amounts.last! : amounts.suffix(3).reduce(0, +) / 3

        let days = recent.map(\.day.day)
        let usual = days.max()! - days.min()! > 15 ? last.day.day : median(days)
        var month = last.day.monthKey.adding(1)
        if month.day(usual) - last.day < 20 { month = month.adding(1) }
        if month.day(usual) - last.day > 45 { month = month.adding(-1) }
        let due = month.day(usual)
        guard today - due <= lateGrace else { return nil }
        return Bill(id: id, name: last.title, category: category, amount: amount, isEstimate: !settled,
                    dayOfMonth: usual, lastPaid: last.day, nextDue: due)
    }

    /// Bills that fall before payday, including any that are overdue. One due on payday
    /// itself is covered by the new paycheck.
    static func dueBefore(_ payday: Day, _ bills: [Bill], user: UserData) -> [BillDue] {
        var result: [BillDue] = []
        for bill in bills where !user.ignoredBills.contains(bill.id) {
            var due = bill.nextDue
            while due < payday {
                result.append(BillDue(bill: bill, due: due, isPaid: user.paidBills.contains(BillDue.key(bill.id, due))))
                due = due.monthKey.adding(1).day(bill.dayOfMonth)
            }
        }
        return result.sorted { ($0.due, $0.id) < ($1.due, $1.id) }
    }
}
