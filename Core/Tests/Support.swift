import XCTest
#if canImport(GlidepathCore)
@testable import GlidepathCore
#else
@testable import FinanceApp
#endif

/// Small builder so each test shows only the facts it is about.
struct Book {
    var snapshot = Snapshot()
    var user = UserData()
    private var counter = 0

    init() {}

    mutating func account(_ id: String, _ kind: AccountKind, _ balance: Cents, available: Cents? = nil) {
        snapshot.accounts.append(Account(id: id, name: id, kind: kind, balance: balance, available: available))
    }

    @discardableResult
    mutating func add(_ account: String, _ day: String, _ amount: Cents, _ name: String, _ primary: String? = nil,
                      _ detailed: String? = nil, pending: Bool = false, pendingID: String? = nil) -> String {
        counter += 1
        let id = "t\(counter)"
        snapshot.transactions.append(Transaction(id: id, accountID: account, day: Day(day)!, amount: amount, name: name,
                                                 primary: primary, detailed: detailed, pending: pending, pendingID: pendingID))
        return id
    }

    func ledger(_ today: String) -> Ledger { Ledger(snapshot: snapshot, user: user, today: Day(today)!) }
}
