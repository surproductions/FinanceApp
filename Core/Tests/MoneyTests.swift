import XCTest
#if canImport(GlidepathCore)
@testable import GlidepathCore
#else
@testable import FinanceApp
#endif

final class TransferTests: XCTestCase {
    private func book() -> Book {
        var b = Book()
        b.account("chk", .checking, 1_000_00); b.account("sav", .savings, 0); b.account("card", .credit, 200_00)
        return b
    }

    func testMovingMoneyBetweenAccountsIsNeitherSpendingNorIncome() {
        var b = book()
        b.add("chk", "2026-11-03", -500_00, "Online Transfer to SAV 123")
        b.add("sav", "2026-11-05", 500_00, "DEPOSIT")
        let s = b.ledger("2026-11-10").summary(Month(2026, 11))
        XCTAssertEqual(s.spent, 0)
        XCTAssertEqual(s.moneyIn, 0)
    }

    func testCardPaymentCountsOnceAsPurchases() {
        var b = book()
        b.add("card", "2026-11-02", -80_00, "Harbor Market", "FOOD_AND_DRINK", "FOOD_AND_DRINK_GROCERIES")
        b.add("chk", "2026-11-06", -80_00, "SUMMIT CRD EPAY", "LOAN_PAYMENTS", "LOAN_PAYMENTS_CREDIT_CARD_PAYMENT")
        b.add("card", "2026-11-07", 80_00, "Payment Thank You")
        let s = b.ledger("2026-11-10").summary(Month(2026, 11))
        XCTAssertEqual(s.spent, 80_00)
        XCTAssertEqual(s.byCategory, [.groceries: 80_00])
    }

    func testCardPaymentToUnconnectedCard() {
        var b = book()
        let id = b.add("chk", "2026-11-06", -300_00, "OTHER BANK CREDIT CARD AUTOPAY", "LOAN_PAYMENTS", "LOAN_PAYMENTS_CREDIT_CARD_PAYMENT")
        XCTAssertEqual(b.ledger("2026-11-10").categories[id], .transfer)
    }

    func testRefundLowersSpending() {
        var b = book()
        b.add("card", "2026-11-02", -80_00, "Field Thread", "GENERAL_MERCHANDISE")
        b.add("card", "2026-11-09", 30_00, "Field Thread", "GENERAL_MERCHANDISE")
        let s = b.ledger("2026-11-10").summary(Month(2026, 11))
        XCTAssertEqual(s.byCategory[.shopping], 50_00)
        XCTAssertEqual(s.moneyIn, 0)
    }

    func testEqualAmountsWithoutATransferLabelDoNotMatch() {
        var b = book()
        b.add("chk", "2026-11-03", -50_00, "Noodle House", "FOOD_AND_DRINK", "FOOD_AND_DRINK_RESTAURANT")
        b.add("sav", "2026-11-03", 50_00, "ACME PAYROLL", "INCOME", "INCOME_WAGES")
        let s = b.ledger("2026-11-10").summary(Month(2026, 11))
        XCTAssertEqual(s.spent, 50_00)
        XCTAssertEqual(s.moneyIn, 50_00)
    }

    func testTransferDoesNotSwallowAPaycheckOfTheSameSize() {
        var b = book()
        b.add("chk", "2026-11-03", -500_00, "Transfer to Ally", "TRANSFER_OUT", "TRANSFER_OUT_SAVINGS")
        let pay = b.add("sav", "2026-11-04", 500_00, "SKYWARD AIR", "TRAVEL", "TRAVEL_FLIGHTS")
        XCTAssertFalse(b.ledger("2026-11-10").transfers.contains(pay))
    }

    func testZelleToAPersonIsSpendingButBetweenOwnAccountsIsNot() {
        var b = book()
        b.add("chk", "2026-11-03", -45_00, "Zelle to Sam", "TRANSFER_OUT", "TRANSFER_OUT_ACCOUNT_TRANSFER")
        b.add("chk", "2026-11-04", -75_00, "Zelle to me", "TRANSFER_OUT", "TRANSFER_OUT_ACCOUNT_TRANSFER")
        b.add("sav", "2026-11-04", 75_00, "Zelle from me", "TRANSFER_IN", "TRANSFER_IN_ACCOUNT_TRANSFER")
        XCTAssertEqual(b.ledger("2026-11-10").summary(Month(2026, 11)).spent, 45_00)
    }

    func testInvestmentAndLoanActivityIsNotSpending() {
        var b = book()
        b.account("inv", .brokerage, 0); b.account("auto", .loan, 0)
        b.add("inv", "2026-11-03", -500_00, "Fund", "INVESTMENT", "INVESTMENT_BUY")
        b.add("auto", "2026-11-03", 300_00, "Payment received")
        b.add("chk", "2026-11-03", -300_00, "Auto Finance", "LOAN_PAYMENTS", "LOAN_PAYMENTS_CAR_PAYMENT")
        let s = b.ledger("2026-11-10").summary(Month(2026, 11))
        XCTAssertEqual(s.byCategory, [.loans: 300_00])
        XCTAssertEqual(s.moneyIn, 0)
    }

    func testCategoryOnceAndAlways() {
        var b = book()
        let first = b.add("chk", "2026-11-01", -20_00, "Big Store", "GENERAL_MERCHANDISE")
        let second = b.add("chk", "2026-11-02", -20_00, "Big Store", "GENERAL_MERCHANDISE")
        b.user.overrides[first] = .giving
        XCTAssertEqual(b.ledger("2026-11-10").categories, [first: .giving, second: .shopping])
        b.user.rules["out:big store"] = .groceries
        XCTAssertEqual(b.ledger("2026-11-10").categories, [first: .giving, second: .groceries])
    }

    func testCategorySetWhilePendingSurvivesPosting() {
        var b = book()
        b.user.overrides["was-pending"] = .health
        let id = b.add("chk", "2026-11-02", -20_00, "Big Store", "GENERAL_MERCHANDISE", pendingID: "was-pending")
        XCTAssertEqual(b.ledger("2026-11-10").categories[id], .health)
    }
}

final class BillTests: XCTestCase {
    private func monthly(_ name: String, _ days: [String], _ amounts: [Cents], _ primary: String = "RENT_AND_UTILITIES") -> Book {
        var b = Book()
        b.account("chk", .checking, 3_000_00)
        for (d, a) in zip(days, amounts) { b.add("chk", d, -a, name, primary) }
        return b
    }

    func testFixedMonthlyBill() {
        let bill = monthly("Fiber", ["2026-08-18", "2026-09-18", "2026-10-19", "2026-11-18"], [70_00, 70_00, 70_00, 70_00])
            .ledger("2026-12-01").bills.first
        XCTAssertEqual(bill?.nextDue.iso, "2026-12-18")
        XCTAssertEqual(bill?.amount, 70_00)
        XCTAssertEqual(bill?.isEstimate, false)
    }

    func testVaryingBillIsAnEstimate() {
        let bill = monthly("Power", ["2026-09-12", "2026-10-12", "2026-11-12"], [90_00, 120_00, 105_00]).ledger("2026-12-01").bills.first
        XCTAssertEqual(bill?.amount, 105_00)
        XCTAssertEqual(bill?.isEstimate, true)
    }

    func testRaisedPriceUsesTheNewPrice() {
        let bill = monthly("Rent", ["2026-08-01", "2026-09-01", "2026-10-01", "2026-11-01"], [1000_00, 1000_00, 1100_00, 1100_00])
            .ledger("2026-11-20").bills.first
        XCTAssertEqual(bill?.amount, 1100_00)
    }

    func testRentPostedAroundTheFirst() {
        let bill = monthly("Rent", ["2026-09-01", "2026-09-30", "2026-11-01", "2026-11-30"], [1000_00, 1000_00, 1000_00, 1000_00])
            .ledger("2026-12-05").bills.first
        XCTAssertEqual(bill?.nextDue.iso, "2026-12-30")
    }

    func testTwoPaymentsAreNotEnough() {
        XCTAssertTrue(monthly("Fiber", ["2026-10-18", "2026-11-18"], [70_00, 70_00]).ledger("2026-12-01").bills.isEmpty)
    }

    func testCancelledBillDisappears() {
        let b = monthly("Fiber", ["2026-07-18", "2026-08-18", "2026-09-18"], [70_00, 70_00, 70_00])
        XCTAssertEqual(b.ledger("2026-10-25").bills.count, 1, "a week late, still expected")
        XCTAssertTrue(b.ledger("2026-10-29").bills.isEmpty)
    }

    func testMonthlyDinnerIsNotABillButASubscriptionIs() {
        XCTAssertTrue(monthly("Bistro", ["2026-09-12", "2026-10-12", "2026-11-12"], [40_00, 62_00, 51_00], "FOOD_AND_DRINK").ledger("2026-12-01").bills.isEmpty)
        var b = monthly("Big Store", ["2026-09-12", "2026-10-12", "2026-11-12"], [14_99, 14_99, 14_99], "GENERAL_MERCHANDISE")
        for (i, d) in ["2026-09-15", "2026-10-02", "2026-10-28", "2026-11-20"].enumerated() { b.add("chk", d, -(30_00 + i * 777), "Big Store", "GENERAL_MERCHANDISE") }
        let bills = b.ledger("2026-12-01").bills
        XCTAssertEqual(bills.map(\.amount), [14_99])
    }

    func testCardPaymentsAndTransfersAreNotBills() {
        let b = monthly("CREDIT CARD AUTOPAY", ["2026-09-05", "2026-10-05", "2026-11-05"], [400_00, 400_00, 400_00], "LOAN_PAYMENTS")
        XCTAssertTrue(b.ledger("2026-12-01").bills.isEmpty)
    }
}

final class SafeToSpendTests: XCTestCase {
    /// $3,000 checking, paid Nov 13 and next Nov 27, $70 fiber due Nov 18, $1,000 rent due Dec 1.
    private func book() -> Book {
        var b = Book()
        b.account("chk", .checking, 3_100_00, available: 3_000_00); b.account("sav", .savings, 9_000_00); b.account("card", .credit, 412_00)
        for d in ["2026-10-02", "2026-10-16", "2026-10-30", "2026-11-13"] { b.add("chk", d, 2_000_00, "SKYWARD AIR", "TRAVEL") }
        for d in ["2026-08-18", "2026-09-18", "2026-10-18"] { b.add("chk", d, -70_00, "Fiber", "RENT_AND_UTILITIES") }
        for d in ["2026-09-01", "2026-10-01", "2026-11-01"] { b.add("chk", d, -1_000_00, "Rent", "RENT_AND_UTILITIES", "RENT_AND_UTILITIES_RENT") }
        return b
    }

    func testFormula() {
        let safe = book().ledger("2026-11-16").safe
        XCTAssertEqual(safe, SafeToSpend(checking: 3_000_00, bills: 70_00, cards: 412_00, cushion: 300_00))
        XCTAssertEqual(safe.amount, 2_218_00)
    }

    func testSavingsAreNotSpendable() {
        var b = book()
        b.snapshot.accounts[1].balance = 0
        XCTAssertEqual(b.ledger("2026-11-16").safe.amount, 2_218_00)
    }

    func testMarkingABillPaidReleasesIt() {
        var b = book()
        b.user.paidBills = ["fiber|2026-11-18"]
        let l = b.ledger("2026-11-16")
        XCTAssertEqual(l.billsDue.map(\.isPaid), [true])
        XCTAssertEqual(l.safe.amount, 2_288_00)
    }

    func testBillDueOnPaydayWaitsForThePaycheck() {
        var b = book()
        b.user.nextPayday = Day("2026-11-18")
        XCTAssertTrue(b.ledger("2026-11-16").billsDue.isEmpty)
        b.user.nextPayday = Day("2026-12-02")
        XCTAssertEqual(b.ledger("2026-11-16").billsDue.map(\.due.iso), ["2026-11-18", "2026-12-01"])
    }

    func testOverdueBillStillCounts() {
        let l = book().ledger("2026-11-21")
        XCTAssertEqual(l.billsDue.map(\.due.iso), ["2026-11-18"])
    }

    func testCanGoNegativeAndCardCreditIsNotCash() {
        var b = book()
        b.snapshot.accounts[0].available = 100_00
        b.snapshot.accounts[2].balance = -50_00
        XCTAssertEqual(b.ledger("2026-11-16").safe.amount, 100_00 - 70_00 - 300_00)
    }

    func testPendingIsTakenOffWhenTheBankGivesNoAvailableBalance() {
        var b = book()
        b.snapshot.accounts[0].available = nil
        b.add("chk", "2026-11-16", -25_00, "Shop", pending: true)
        XCTAssertEqual(b.ledger("2026-11-16").safe.checking, 3_075_00)
    }

    func testFlightPath() {
        var b = book()
        b.add("chk", "2026-11-15", -200_00, "Shop")
        let path = b.ledger("2026-11-16").flightPath
        XCTAssertEqual(path.first?.day.iso, "2026-11-13")
        XCTAssertEqual(path.last?.day.iso, "2026-11-27")
        XCTAssertEqual(path.count, 15)
        let by = Dictionary(uniqueKeysWithValues: path.map { ($0.day.iso, $0) })
        XCTAssertEqual(by["2026-11-14"]?.balance, 3_200_00)
        XCTAssertEqual(by["2026-11-15"]?.balance, 3_000_00)
        XCTAssertEqual(by["2026-11-16"]?.isProjected, false)
        XCTAssertEqual(by["2026-11-17"]?.balance, 3_000_00)
        XCTAssertEqual(by["2026-11-18"]?.balance, 2_930_00)
        XCTAssertEqual(path.last?.balance, 2_930_00)
    }
}

final class MonthTests: XCTestCase {
    func testSameDaysOfEachMonth() {
        var b = Book()
        b.account("chk", .checking, 0)
        b.add("chk", "2026-05-20", -1_00, "Old")
        b.add("chk", "2026-10-05", -100_00, "Market", "FOOD_AND_DRINK", "FOOD_AND_DRINK_GROCERIES")
        b.add("chk", "2026-10-20", -900_00, "Hotel", "TRAVEL")
        b.add("chk", "2026-11-05", -140_00, "Market", "FOOD_AND_DRINK", "FOOD_AND_DRINK_GROCERIES")
        b.add("chk", "2026-11-06", -15_00, "Movie", "ENTERTAINMENT")
        b.add("chk", "2026-11-07", 1_000_00, "Acme", "INCOME")
        let months = b.ledger("2026-11-10").comparison()
        XCTAssertEqual(months.map(\.month), (6...11).map { Month(2026, $0) })
        XCTAssertEqual(months[4].spent, 100_00, "October 20 is after the 10th")
        XCTAssertEqual(months[5].spent, 155_00)
        XCTAssertEqual(months[5].left, 845_00)
        let changes = Ledger.changes(from: months[4], to: months[5])
        XCTAssertEqual(changes.map(\.category), [.groceries, .entertainment])
        XCTAssertEqual(changes[0].change, 40_00)
    }

    func testDropsSortByMagnitudeToo() {
        var a = MonthSummary(month: Month(2026, 10), throughDay: 10), b = MonthSummary(month: Month(2026, 11), throughDay: 10)
        a.byCategory = [.dining: 300_00, .health: 10_00]
        b.byCategory = [.dining: 100_00, .travel: 150_00, .health: 12_00]
        XCTAssertEqual(Ledger.changes(from: a, to: b).map(\.change), [-200_00, 150_00, 2_00])
    }

    func testShortMonthsAndMissingHistory() {
        var b = Book()
        b.account("chk", .checking, 0)
        b.add("chk", "2026-02-28", -10_00, "Shop")
        b.add("chk", "2026-03-31", -20_00, "Shop")
        let months = b.ledger("2026-03-31").comparison(months: 3)
        XCTAssertEqual(months.map(\.throughDay), [31, 28, 31])
        XCTAssertEqual(months.map(\.isComplete), [false, false, true])
        XCTAssertEqual(months.map(\.spent), [0, 10_00, 20_00])
    }

    func testNetWorthAndHistory() {
        var b = Book()
        b.account("chk", .checking, 500_00); b.account("card", .credit, 200_00)
        b.add("chk", "2026-11-08", -100_00, "Shop")
        b.add("card", "2026-11-09", -50_00, "Shop")
        b.user.manualAccounts = [ManualAccount(id: "m", name: "403(b)", kind: .retirement,
            history: [BalancePoint(day: Day("2026-11-09")!, balance: 1_000_00)], updatedAt: Date(timeIntervalSince1970: 0))]
        let l = b.ledger("2026-11-10")
        XCTAssertEqual(l.netWorth, 1_300_00)
        let h = Dictionary(uniqueKeysWithValues: l.netWorthHistory(days: 30).map { ($0.day.iso, $0.balance) })
        XCTAssertEqual(h["2026-11-10"], 1_300_00)
        XCTAssertEqual(h["2026-11-08"], 1_350_00, "before the $50 card purchase")
        XCTAssertEqual(l.balances(l.accounts[0], from: Day("2026-11-01")!).first?.balance, 600_00)
        XCTAssertEqual(l.balances(l.accounts[1], from: Day("2026-11-01")!).first?.balance, 150_00)
    }

    func testManualBalanceEdits() {
        var m = ManualAccount(id: "m", name: "403(b)", kind: .retirement, history: [], updatedAt: Date())
        m.setBalance(100, on: Day("2026-11-01")!, at: Date())
        m.setBalance(150, on: Day("2026-11-03")!, at: Date())
        m.setBalance(200, on: Day("2026-11-03")!, at: Date())
        XCTAssertEqual(m.history.map(\.balance), [100, 200])
    }

    func testUserDataSurvivesARoundTripAndOldFiles() throws {
        var u = UserData()
        u.rules["in:skyward air"] = .income
        u.limits["dining"] = 200_00
        u.paidBills = ["fiber|2026-11-18"]
        u.payChoice = .payer("skyward air")
        u.nextPayday = Day("2026-11-25")
        let back = try JSONDecoder().decode(UserData.self, from: JSONEncoder().encode(u))
        XCTAssertEqual(back.rules, u.rules)
        XCTAssertEqual(back.limits, u.limits)
        XCTAssertEqual(back.paidBills, u.paidBills)
        XCTAssertEqual(back.payChoice, u.payChoice)
        XCTAssertEqual(back.nextPayday, u.nextPayday)
        XCTAssertEqual(try JSONDecoder().decode(UserData.self, from: Data("{}".utf8)).cushion, 300_00)
    }

    func testPlaidMapping() {
        XCTAssertEqual(Category.fromPlaid(primary: "RENT_AND_UTILITIES", detailed: "RENT_AND_UTILITIES_RENT"), .housing)
        XCTAssertEqual(Category.fromPlaid(primary: "RENT_AND_UTILITIES", detailed: "RENT_AND_UTILITIES_WATER"), .utilities)
        XCTAssertEqual(AccountKind(plaidType: "investment", subtype: "403B"), .retirement)
        XCTAssertEqual(AccountKind(plaidType: "investment", subtype: "brokerage"), .brokerage)
        XCTAssertEqual(AccountKind(plaidType: "depository", subtype: "money market"), .savings)
        XCTAssertEqual(AccountKind(plaidType: "depository", subtype: "checking"), .checking)
    }
}

final class SampleDataTests: XCTestCase {
    /// The sample must look right on whatever day the app is opened.
    // Split into quarters so `swift test --parallel` can run them side by side.
    func testFirstQuarter() { check(0..<92) }
    func testSecondQuarter() { check(92..<184) }
    func testThirdQuarter() { check(184..<275) }
    func testFourthQuarter() { check(275..<366) }

    private func check(_ days: Range<Int>) {
        for n in days {
            let today = Day("2026-01-01")!.adding(n)
            let now = Date(timeIntervalSince1970: 0)
            let l = Ledger(snapshot: SampleData.snapshot(today: today, now: now), user: SampleData.user(today: today, now: now), today: today)
            XCTAssertEqual(l.cycle.source?.payerKey, "skyward airlines", today.iso)
            XCTAssertEqual(l.cycle.source?.cadence, .semimonthly, today.iso)
            XCTAssertTrue((1...20).contains(l.cycle.next - today), "\(today.iso) → \(l.cycle.next.iso)")
            XCTAssertGreaterThan(l.bills.count, 7, today.iso)
            XCTAssertGreaterThan(l.safe.amount, 0, today.iso)
            XCTAssertTrue(l.flightPath.allSatisfy { $0.balance > 0 }, today.iso)
            XCTAssertEqual(l.netWorthHistory(days: 90).last?.balance, l.netWorth, today.iso)
            XCTAssertGreaterThan(l.summary(today.monthKey.adding(-1)).moneyIn, 4_000_00, today.iso)
        }
    }
}

final class MoneyFormatTests: XCTestCase {
    func testText() {
        XCTAssertEqual(Money.text(1_234_567_89), "$1,234,567.89")
        XCTAssertEqual(Money.text(-5), "\u{2212}$0.05")
        XCTAssertEqual(Money.text(999_50, whole: true), "$1,000")
        XCTAssertEqual(Money.text(-20, whole: true), "$0")
        XCTAssertEqual(Money.text(10_00, signed: true), "+$10.00")
    }

    func testParse() {
        XCTAssertEqual(Money.parse("$1,234.5"), 1234_50)
        XCTAssertEqual(Money.parse("-.75"), -75)
        XCTAssertEqual(Money.parse("80"), 80_00)
        for bad in ["", ".", "-", "abc", "1.234", "1.2.3", "9999999999999"] { XCTAssertNil(Money.parse(bad), bad) }
    }
}
