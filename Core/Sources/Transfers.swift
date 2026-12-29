import Foundation

/// Finds money that only moves between the user's own accounts, including credit
/// card payments. These are neither spending nor income.
enum TransferDetector {
    static let maxDaysApart = 5

    private static let words = [
        "transfer", "xfer", "tfr", "trnsfr", "credit card", "card payment", "card pmt", "crd autopay", "crd epay",
        "epay", "to savings", "from savings", "to checking", "from checking",
    ]
    private static let cardPaymentWords = ["payment", "autopay", "thank you", "pymt", "pmt", "epay"]
    private static let peerWords = ["zelle", "venmo", "cash app", "cashapp", "paypal", "apple cash"]
    private static let payWords = ["payroll", "salary", "direct dep", "dir dep", "wages", "paycheck"]

    private static func text(_ t: Transaction) -> String { (t.name + " " + (t.merchant ?? "")).lowercased() }

    static func isPeerPayment(_ t: Transaction) -> Bool {
        let s = text(t)
        return peerWords.contains { s.contains($0) }
    }

    static func looksLikePay(_ t: Transaction) -> Bool {
        let s = text(t)
        return t.primary == "INCOME" || payWords.contains { s.contains($0) }
    }

    /// The transaction describes itself as a transfer or card payment.
    static func hasHint(_ t: Transaction, _ kind: AccountKind) -> Bool {
        if looksLikePay(t) { return false }
        let s = text(t)
        if words.contains(where: { s.contains($0) }) { return true }
        if kind == .credit && t.amount > 0 {
            return t.primary == "LOAN_PAYMENTS" || t.primary == "TRANSFER_IN"
                || cardPaymentWords.contains { s.contains($0) }
        }
        if (t.detailed ?? "").contains("CREDIT_CARD") { return true }
        return t.primary == "TRANSFER_IN" && !(t.detailed ?? "").contains("DEPOSIT")
            || t.primary == "TRANSFER_OUT" && !(t.detailed ?? "").contains("WITHDRAWAL")
    }

    /// Could be the unlabelled half of a transfer. A plane ticket or paycheck could not.
    private static func isPlausible(_ t: Transaction, _ kind: AccountKind) -> Bool {
        if hasHint(t, kind) { return true }
        if looksLikePay(t) { return false }
        switch t.primary {
        case nil, "", "OTHER", "TRANSFER_IN", "TRANSFER_OUT", "LOAN_PAYMENTS": return true
        default: return false
        }
    }

    static func find(_ transactions: [Transaction], kinds: [String: AccountKind]) -> Set<String> {
        var found = Set<String>()
        let everyday = transactions.filter { kinds[$0.accountID]?.isEveryday == true && $0.amount != 0 }

        // Two sides of one movement: equal and opposite, in different accounts, days apart at most.
        let candidates = everyday.filter { isPlausible($0, kinds[$0.accountID]!) }
        let incoming = Dictionary(grouping: candidates.filter { $0.amount > 0 }, by: \.amount)
        for out in candidates.filter({ $0.amount < 0 }).sorted(by: { ($0.day, $0.id) < ($1.day, $1.id) }) {
            let outHint = hasHint(out, kinds[out.accountID]!)
            let match = (incoming[-out.amount] ?? [])
                .filter { !found.contains($0.id) && $0.accountID != out.accountID
                    && abs($0.day - out.day) <= maxDaysApart
                    && (outHint || hasHint($0, kinds[$0.accountID]!)) }
                .min { (abs($0.day - out.day), $0.id) < (abs($1.day - out.day), $1.id) }
            if let match {
                found.insert(out.id)
                found.insert(match.id)
            }
        }

        // One side only, because the other account is not connected. Money sent to or
        // received from a person is real spending or income, so it is left alone.
        for t in everyday where !found.contains(t.id) {
            if hasHint(t, kinds[t.accountID]!) && !isPeerPayment(t) { found.insert(t.id) }
        }
        return found
    }
}
