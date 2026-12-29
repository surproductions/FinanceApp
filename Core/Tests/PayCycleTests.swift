import XCTest
#if canImport(GlidepathCore)
@testable import GlidepathCore
#else
@testable import FinanceApp
#endif

final class PayCycleTests: XCTestCase {
    private func airline(_ days: [String], amount: Cents = 2_000_00) -> Book {
        var b = Book()
        b.account("chk", .checking, 5_000_00)
        for d in days { b.add("chk", d, amount, "SKYWARD AIR PPD ID: 88\(d.suffix(2))", "TRAVEL", "TRAVEL_FLIGHTS") }
        return b
    }

    func testDayMath() {
        XCTAssertEqual(Day(1970, 1, 1).number, 0)
        XCTAssertEqual(Day("2028-02-29")!.adding(1).iso, "2028-03-01")
        XCTAssertNil(Day("2026-02-29"))
        XCTAssertNil(Day("2026-13-01"))
        XCTAssertEqual(Day("2026-12-29")!.weekday, 2, "a Tuesday")
        for n in stride(from: -5000, to: 40_000, by: 17) {
            let c = Day(number: n).components
            XCTAssertEqual(Day(c.year, c.month, c.day).number, n)
        }
        XCTAssertEqual(Month(2026, 1).adding(-1), Month(2025, 12))
        XCTAssertEqual(Month(2026, 2).day(31).iso, "2026-02-28")
    }

    func testPaycheckLabelledAsTravelIsIncome() {
        let l = airline(["2026-10-02", "2026-10-16", "2026-10-30", "2026-11-13"]).ledger("2026-11-18")
        XCTAssertEqual(l.cycle.source?.cadence, .biweekly)
        XCTAssertEqual(l.cycle.last.iso, "2026-11-13")
        XCTAssertEqual(l.cycle.next.iso, "2026-11-27")
        XCTAssertEqual(l.summary(Month(2026, 11)).moneyIn, 2_000_00)
        XCTAssertEqual(l.summary(Month(2026, 11)).byCategory[.travel] ?? 0, 0)
    }

    func testTicketFromTheSameAirlineStaysTravel() {
        var b = airline(["2026-10-02", "2026-10-16", "2026-10-30", "2026-11-13"])
        b.add("chk", "2026-11-14", -180_00, "SKYWARD AIR", "TRAVEL", "TRAVEL_FLIGHTS")
        b.user.rules["in:skyward air"] = .income
        let s = b.ledger("2026-11-18").summary(Month(2026, 11))
        XCTAssertEqual(s.moneyIn, 2_000_00)
        XCTAssertEqual(s.byCategory[.travel], 180_00)
    }

    func testSplitDepositsWithinThreeDaysAreOnePayday() {
        var b = airline(["2026-10-02", "2026-10-16", "2026-10-30"])
        for d in ["2026-10-05", "2026-10-19", "2026-11-02"] { b.add("chk", d, 400_00, "SKYWARD AIR PER 1", "TRAVEL") }
        // Same employer key even though the bank adds reference numbers.
        for i in b.snapshot.transactions.indices { b.snapshot.transactions[i].merchant = "Skyward Air" }
        let l = b.ledger("2026-11-04")
        XCTAssertEqual(l.cycle.source?.paydays.count, 3)
        XCTAssertEqual(l.cycle.source?.paydays.last, Payday(day: Day("2026-10-30")!, amount: 2_400_00, deposits: 2))
        XCTAssertEqual(l.cycle.next.iso, "2026-11-13")
    }

    func testDepositsFourDaysApartAreSeparate() {
        let t = { (d: String) in Transaction(id: d, accountID: "c", day: Day(d)!, amount: 500_00, name: "X") }
        XCTAssertEqual(PayDetector.paydays(from: [t("2026-10-02"), t("2026-10-05")]).count, 1)
        XCTAssertEqual(PayDetector.paydays(from: [t("2026-10-02"), t("2026-10-06")]).count, 2)
    }

    func testTwiceAMonthLandsOnTheFridayBeforeAWeekend() {
        // 15th and last day of the month, moved earlier for weekends.
        let l = airline(["2026-08-14", "2026-08-31", "2026-09-15", "2026-09-30", "2026-10-15", "2026-10-30",
                         "2026-11-13", "2026-11-30"]).ledger("2026-12-03")
        XCTAssertEqual(l.cycle.source?.cadence, .semimonthly)
        XCTAssertEqual(l.cycle.next.iso, "2026-12-15")
        let later = airline(["2026-08-31", "2026-09-15", "2026-09-30", "2026-10-15", "2026-10-30",
                             "2026-11-13", "2026-11-30", "2026-12-15"]).ledger("2026-12-20")
        XCTAssertEqual(later.cycle.next.iso, "2026-12-31")
    }

    func testMonthlyAndWeekly() {
        XCTAssertEqual(airline(["2026-08-31", "2026-09-30", "2026-10-30", "2026-11-30"]).ledger("2026-12-03").cycle.next.iso, "2026-12-31")
        let weekly = airline(["2026-11-06", "2026-11-13", "2026-11-20", "2026-11-27"]).ledger("2026-11-30")
        XCTAssertEqual(weekly.cycle.source?.cadence, .weekly)
        XCTAssertEqual(weekly.cycle.next.iso, "2026-12-04")
    }

    func testIrregularDepositsAreNotPay() {
        let l = airline(["2026-10-01", "2026-10-06", "2026-10-29", "2026-11-13"]).ledger("2026-11-18")
        XCTAssertNil(l.cycle.source)
        XCTAssertEqual(l.cycle.next.iso, "2026-12-02", "falls back to two weeks")
    }

    func testLatePaycheckIsExpectedTomorrow() {
        let days = ["2026-10-02", "2026-10-16", "2026-10-30", "2026-11-13"]
        let due = airline(days).ledger("2026-11-27").cycle
        XCTAssertEqual(due.next.iso, "2026-11-28")
        XCTAssertFalse(due.isLate)
        XCTAssertTrue(airline(days).ledger("2026-11-29").cycle.isLate)
        XCTAssertEqual(airline(days).ledger("2026-12-08").cycle.next.iso, "2026-12-11", "skips a missed one")
    }

    func testUserCanCorrectPay() {
        var b = airline(["2026-10-02", "2026-10-16", "2026-10-30", "2026-11-13"])
        for d in ["2026-09-20", "2026-10-20", "2026-11-20"] { b.add("chk", d, 900_00, "Side Gig") }
        XCTAssertEqual(b.ledger("2026-11-22").cycle.source?.payerKey, "skyward air")
        b.user.payChoice = .payer("side gig")
        XCTAssertEqual(b.ledger("2026-11-22").cycle.next.iso, "2026-12-18", "Dec 20 is a Sunday")
        b.user.payChoice = .automatic
        b.user.rules["in:skyward air"] = .other
        XCTAssertEqual(b.ledger("2026-11-22").cycle.source?.payerKey, "side gig")
        b.user.nextPayday = Day("2026-11-25")
        XCTAssertEqual(b.ledger("2026-11-22").cycle.next.iso, "2026-11-25")
        XCTAssertNotEqual(b.ledger("2026-11-26").cycle.next.iso, "2026-11-25", "a past correction is ignored")
    }

    func testTransferFromSavingsIsNotPay() {
        var b = Book()
        b.account("chk", .checking, 0)
        for d in ["2026-09-01", "2026-10-01", "2026-11-01"] { b.add("chk", d, 800_00, "Transfer from Ally", "TRANSFER_IN", "TRANSFER_IN_ACCOUNT_TRANSFER") }
        XCTAssertNil(b.ledger("2026-11-05").cycle.source)
    }

    func testPayerKeyIgnoresReferenceNumbers() {
        XCTAssertEqual(PayerKey.make("SKYWARD AIR PPD ID: 88213"), PayerKey.make("Skyward Air"))
        XCTAssertNotEqual(PayerKey.make("Harbor Market"), PayerKey.make("Harbor Bank"))
        XCTAssertFalse(PayerKey.make("1234 5678").isEmpty)
    }
}
