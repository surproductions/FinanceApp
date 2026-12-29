import XCTest
@testable import FinanceApp

@MainActor
final class AppTests: XCTestCase {
    private func temporary() -> (FileStore, UserDefaults) {
        let name = "test-" + UUID().uuidString
        return (FileStore(folder: FileManager.default.temporaryDirectory.appending(path: name)), UserDefaults(suiteName: name)!)
    }

    func testChoicesSurviveARestart() {
        let (store, defaults) = temporary()
        let first = AppModel(store: store, defaults: defaults, arguments: ["-sample"])
        let shop = first.ledger.transactions.first { first.ledger.category($0) == .shopping }!
        first.setCategory(.giving, for: shop, scope: .always)
        first.setLimit(200_00, for: .dining)
        first.saveManualAccount(id: nil, name: "Old 401(k)", kind: .retirement, balance: 12_000_00)
        first.setCushion(500_00)
        if let bill = first.ledger.billsDue.first { first.togglePaid(bill) }

        let second = AppModel(store: store, defaults: defaults, arguments: [])
        XCTAssertEqual(second.mode, .sample)
        XCTAssertEqual(second.user.rules, first.user.rules)
        XCTAssertEqual(second.user.limits["dining"], 200_00)
        XCTAssertEqual(second.user.cushion, 500_00)
        XCTAssertEqual(second.user.paidBills, first.user.paidBills)
        XCTAssertTrue(second.ledger.accounts.contains { $0.name == "Old 401(k)" && $0.balance == 12_000_00 })
        XCTAssertEqual(second.ledger.netWorth, first.ledger.netWorth)
        XCTAssertEqual(second.ledger.category(shop), .giving)
    }

    func testManualAccountCountsThenStopsCounting() {
        let (store, defaults) = temporary()
        let m = AppModel(store: store, defaults: defaults, arguments: ["-sample"])
        let before = m.ledger.netWorth
        m.saveManualAccount(id: nil, name: "X", kind: .retirement, balance: 1_000_00)
        XCTAssertEqual(m.ledger.netWorth, before + 1_000_00)
        let id = m.user.manualAccounts.last!.id
        m.saveManualAccount(id: id, name: "Y", kind: .loan, balance: 400_00)
        XCTAssertEqual(m.ledger.netWorth, before - 400_00)
        m.removeManualAccount(id)
        XCTAssertEqual(m.ledger.netWorth, before)
    }

    func testSampleEditsStayOutOfRealData() {
        let (store, defaults) = temporary()
        let m = AppModel(store: store, defaults: defaults, arguments: ["-sample"])
        m.setLimit(1, for: .fees)
        m.switchTo(.live)
        XCTAssertTrue(m.user.limits.isEmpty)
        XCTAssertTrue(m.user.manualAccounts.isEmpty)
    }

    func testUnreadableFileIsKept() throws {
        let (store, _) = temporary()
        try Data("not json".utf8).write(to: store.url("choices"))
        XCTAssertNil(store.load(UserData.self, "choices"))
        XCTAssertEqual(try String(contentsOf: store.url("choices-unreadable"), encoding: .utf8), "not json")
    }

    func testServerAddress() {
        let full = "https://abcd.supabase.co/functions/v1/finance-api"
        for text in ["abcd", "abcd.supabase.co", " https://abcd.supabase.co/ ", full] {
            XCTAssertEqual(API.functionURL(from: text)?.absoluteString, full, text)
        }
        XCTAssertNil(API.functionURL(from: "http://abcd.supabase.co"), "never without encryption")
        XCTAssertNil(API.functionURL(from: ""))
    }

    /// The same JSON the server tests produce.
    func testReadsTheServersReply() throws {
        let json = """
        {"environment":"production","connections_used":3,"connections_limit":10,
         "connections":[{"id":"i1","institution":"Harbor Bank","kind":"bank","status":"login_required","error_code":"ITEM_LOGIN_REQUIRED","last_updated":"2026-01-02T03:04:05.000Z","consent_expires_at":null}],
         "accounts":[{"id":"a1","item_id":"i1","institution":"Harbor Bank","name":"Checking","mask":"1","type":"depository","subtype":"checking","balance":123456,"available":120010,"credit_limit":null,"updated_at":"2026-01-02T03:04:05Z"}],
         "transactions":[{"id":"t1","account_id":"a1","day":"2026-01-01","amount":-1234,"name":"SHOP","merchant":null,"primary":"TRAVEL","detailed":null,"pending":false,"pending_id":"p"}],
         "history":[{"account_id":"a1","day":"2026-01-02","balance":123456},{"account_id":"a1","day":"2026-01-01","balance":100}]}
        """
        let s = try JSONDecoder().decode(SnapshotDTO.self, from: Data(json.utf8)).snapshot(at: Date())
        XCTAssertEqual(s.connections[0].status, .loginRequired)
        XCTAssertNotNil(s.connections[0].updatedAt)
        XCTAssertNotNil(s.accounts[0].updatedAt)
        XCTAssertEqual(s.accounts[0].available, 1200_10)
        XCTAssertEqual(s.transactions[0].amount, -12_34)
        XCTAssertEqual(s.history["a1"]?.map(\.balance), [100, 123456])
        let copy = try JSONDecoder().decode(Snapshot.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(copy.transactions, s.transactions)
    }

    func testKeychain() {
        let saved = Keychain.load()
        defer { if let saved { _ = Keychain.save(saved) } else { Keychain.delete() } }
        let c = ServerCredentials(url: URL(string: "https://x.supabase.co")!, key: Keychain.randomKey())
        XCTAssertTrue(Keychain.save(c))
        XCTAssertEqual(Keychain.load(), c)
        Keychain.delete()
        XCTAssertNil(Keychain.load())
        XCTAssertGreaterThanOrEqual(c.key.count, 43)
    }

    func testSearchAndFilters() {
        let (store, defaults) = temporary()
        let l = AppModel(store: store, defaults: defaults, arguments: ["-sample", "-today", "2026-12-22"]).ledger
        func found(_ edit: (inout TransactionFilter) -> Void) -> [Transaction] {
            var f = TransactionFilter()
            edit(&f)
            return l.transactions.filter { f.matches($0, l) }
        }
        XCTAssertEqual(Set(found { $0.search = "1,785" }.map(\.title)), ["Alderwood Apartments"])
        XCTAssertTrue(found { $0.search = "grocer" }.allSatisfy { l.category($0) == .groceries })
        XCTAssertFalse(found { $0.search = "harbor" }.isEmpty)
        XCTAssertTrue(found { $0.kind = .moneyIn }.allSatisfy { $0.amount > 0 && l.category($0) != .transfer })
        XCTAssertTrue(found { $0.kind = .moneyIn }.allSatisfy { l.isEveryday($0) })
        XCTAssertFalse(found { $0.kind = .moneyIn; $0.accountID = "brokerage" }.isEmpty)
        XCTAssertTrue(found { $0.kind = .purchases }.allSatisfy { $0.amount < 0 && l.category($0).isSpending })
        XCTAssertTrue(found { $0.kind = .pending }.allSatisfy(\.pending))
        XCTAssertTrue(found { $0.accountID = "savings" }.allSatisfy { $0.accountID == "savings" })
    }
}
