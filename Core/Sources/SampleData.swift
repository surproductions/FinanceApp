import Foundation

/// Made-up accounts and transactions, always ending today. Nothing here is real.
enum SampleData {
    private struct Generator {
        var state: UInt64
        mutating func next(_ range: ClosedRange<Int>) -> Int {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            z ^= z >> 31
            return range.lowerBound + Int(z % UInt64(range.count))
        }
    }

    static func user(today: Day, now: Date) -> UserData {
        var u = UserData()
        u.limits = [Category.groceries.rawValue: 550_00, Category.dining.rawValue: 300_00, Category.shopping.rawValue: 250_00]
        let start = today.monthKey.adding(-6).first
        u.manualAccounts = [ManualAccount(
            id: "manual-sample", name: "Airline 403(b)", kind: .retirement,
            history: (0...6).map { BalancePoint(day: start.monthKey.adding($0).first, balance: 41_200_00 + $0 * 735_00) },
            updatedAt: now.addingTimeInterval(-86_400 * 9))]
        return u
    }

    static func snapshot(today: Day, now: Date) -> Snapshot {
        var random = Generator(state: 20_260_704)
        let firstMonth = today.monthKey.adding(-6)
        var list: [Transaction] = []

        func add(_ account: String, _ day: Day, _ amount: Cents, _ name: String, _ merchant: String?,
                 _ primary: String, _ detailed: String) {
            guard day <= today, day >= firstMonth.first else { return }
            list.append(Transaction(id: "s\(list.count)", accountID: account, day: day, amount: amount,
                                    name: name, merchant: merchant, primary: primary, detailed: detailed,
                                    pending: account == "card" && today - day <= 1))
        }
        func weekday(_ d: Day) -> Day { d.weekday == 6 ? d.adding(-1) : d.weekday == 0 ? d.adding(-2) : d }

        var cardByMonth: [Cents] = []
        for m in 0...6 {
            let month = firstMonth.adding(m)
            // Pay arrives in two parts and is mislabelled as travel, as it is for airline staff.
            for payday in [weekday(month.day(15)), weekday(month.last)] {
                add("checking", payday, 2_148_36, "SKYWARD AIRLINES PPD ID: 4471902", "Skyward Airlines",
                    "TRAVEL", "TRAVEL_FLIGHTS")
                add("checking", payday.adding(1), random.next(240_00...410_00), "SKYWARD AIRLINES PER DIEM", "Skyward Airlines",
                    "TRAVEL", "TRAVEL_FLIGHTS")
            }
            add("checking", month.day(1), -1_785_00, "ALDERWOOD APTS RENT", "Alderwood Apartments", "RENT_AND_UTILITIES", "RENT_AND_UTILITIES_RENT")
            add("checking", month.day(8), -318_42, "CASCADE AUTO FINANCE", "Cascade Auto Finance", "LOAN_PAYMENTS", "LOAN_PAYMENTS_CAR_PAYMENT")
            add("checking", month.day(12), -random.next(82_00...138_00), "TIDEWATER POWER", "Tidewater Power", "RENT_AND_UTILITIES", "RENT_AND_UTILITIES_GAS_AND_ELECTRICITY")
            add("checking", month.day(18), -69_99, "BRIGHTLINE FIBER", "Brightline Fiber", "RENT_AND_UTILITIES", "RENT_AND_UTILITIES_INTERNET_AND_CABLE")
            add("checking", month.day(22), -64_50, "PEAK MOBILE", "Peak Mobile", "RENT_AND_UTILITIES", "RENT_AND_UTILITIES_TELEPHONE")
            add("checking", month.day(26), -142_10, "EVERGREEN INSURANCE", "Evergreen Insurance", "GENERAL_SERVICES", "GENERAL_SERVICES_INSURANCE")
            add("checking", month.day(16), -300_00, "ONLINE TRANSFER TO SAVINGS", nil, "TRANSFER_OUT", "TRANSFER_OUT_SAVINGS")
            add("savings", month.day(17), 300_00, "ONLINE TRANSFER FROM CHECKING", nil, "TRANSFER_IN", "TRANSFER_IN_SAVINGS")
            add("savings", month.last, random.next(31_00...38_00), "INTEREST PAID", nil, "INCOME", "INCOME_INTEREST_EARNED")
            add("checking", month.day(20), -200_00, "MERIDIAN INVEST TRANSFER", nil, "TRANSFER_OUT", "TRANSFER_OUT_INVESTMENT_AND_RETIREMENT_FUNDS")
            add("brokerage", month.day(21), 200_00, "Contribution", nil, "INVESTMENT", "INVESTMENT_CASH")
            add("brokerage", month.day(22), -200_00, "Total Market Fund", nil, "INVESTMENT", "INVESTMENT_BUY")
            add("auto", month.day(9), 318_42, "Payment received", nil, "LOAN_PAYMENTS", "LOAN_PAYMENTS_CAR_PAYMENT")

            // Everyday purchases go on the card, which is paid off each month.
            let before = list.count
            let places: [(String, String, String, ClosedRange<Int>, Int)] = [
                ("Harbor Market", "FOOD_AND_DRINK", "FOOD_AND_DRINK_GROCERIES", 28_00...96_00, 7),
                ("Corner Pantry", "FOOD_AND_DRINK", "FOOD_AND_DRINK_GROCERIES", 9_00...31_00, 3),
                ("Gate 12 Coffee", "FOOD_AND_DRINK", "FOOD_AND_DRINK_COFFEE", 4_25...9_80, 8),
                ("Noodle House", "FOOD_AND_DRINK", "FOOD_AND_DRINK_RESTAURANT", 16_00...38_00, 4),
                ("Taqueria Luz", "FOOD_AND_DRINK", "FOOD_AND_DRINK_RESTAURANT", 12_00...27_00, 3),
                ("Quick Fuel", "TRANSPORTATION", "TRANSPORTATION_GAS", 32_00...51_00, 3),
                ("Airport Parking", "TRANSPORTATION", "TRANSPORTATION_PARKING", 14_00...28_00, 2),
                ("Field & Thread", "GENERAL_MERCHANDISE", "GENERAL_MERCHANDISE_CLOTHING_AND_ACCESSORIES", 24_00...118_00, 2),
                ("Lumen Home", "GENERAL_MERCHANDISE", "GENERAL_MERCHANDISE_OTHER_GENERAL_MERCHANDISE", 15_00...92_00, 1),
                ("Northside Pharmacy", "MEDICAL", "MEDICAL_PHARMACIES_AND_SUPPLEMENTS", 11_00...44_00, 1),
                ("Rialto Cinema", "ENTERTAINMENT", "ENTERTAINMENT_OTHER_ENTERTAINMENT", 14_00...36_00, 1),
                ("Main Street Barber", "PERSONAL_CARE", "PERSONAL_CARE_HAIR_AND_BEAUTY", 32_00...45_00, 1),
            ]
            for (name, primary, detailed, range, visits) in places {
                for _ in 0..<visits {
                    let day = month.day(random.next(1...31))
                    let amount = random.next(range)
                    add("card", day, -amount, name.uppercased(), name, primary, detailed)
                }
            }
            add("card", month.day(6), -39_99, "IRONWORKS GYM", "Ironworks Gym", "PERSONAL_CARE", "PERSONAL_CARE_GYMS_AND_FITNESS_CENTERS")
            add("card", month.day(14), -15_99, "STREAMLINE TV", "Streamline TV", "ENTERTAINMENT", "ENTERTAINMENT_TV_AND_MOVIES")
            add("card", month.day(24), -11_99, "TEMPO MUSIC", "Tempo Music", "ENTERTAINMENT", "ENTERTAINMENT_MUSIC_AND_AUDIO")
            if m == 2 || m == 5 { add("card", month.day(11), -287_40, "BLUEBIRD HOTELS", "Bluebird Hotels", "TRAVEL", "TRAVEL_LODGING") }
            if m == 4 { add("card", month.day(19), 58_00, "FIELD & THREAD RETURN", "Field & Thread", "GENERAL_MERCHANDISE", "GENERAL_MERCHANDISE_CLOTHING_AND_ACCESSORIES") }
            cardByMonth.append(-list[before...].reduce(0) { $0 + $1.amount })

            let owed = m == 0 ? 940_00 : cardByMonth[m - 1]
            add("checking", month.day(5), -owed, "SUMMIT CARD AUTOPAY PAYMENT", nil, "LOAN_PAYMENTS", "LOAN_PAYMENTS_CREDIT_CARD_PAYMENT")
            add("card", month.day(6), owed, "AUTOPAY PAYMENT THANK YOU", nil, "LOAN_PAYMENTS", "LOAN_PAYMENTS_CREDIT_CARD_PAYMENT")
        }

        func total(_ account: String, pending: Bool = true) -> Cents {
            list.filter { $0.accountID == account && (pending || !$0.pending) }.reduce(0) { $0 + $1.amount }
        }
        let updated = now.addingTimeInterval(-60 * 47)
        let checking = 3_480_00 + total("checking")
        let accounts = [
            Account(id: "checking", name: "Everyday Checking", institution: "Harbor Bank", mask: "4021", kind: .checking,
                    balance: checking, available: checking, connectionID: "bank", updatedAt: updated),
            Account(id: "savings", name: "Rainy Day Savings", institution: "Harbor Bank", mask: "7718", kind: .savings,
                    balance: 8_460_00 + total("savings"), connectionID: "bank", updatedAt: updated),
            Account(id: "card", name: "Summit Rewards Card", institution: "Harbor Bank", mask: "9034", kind: .credit,
                    balance: 940_00 - total("card", pending: false), creditLimit: 9_000_00, connectionID: "bank", updatedAt: updated),
            Account(id: "brokerage", name: "Individual Brokerage", institution: "Meridian Invest", mask: "2260", kind: .brokerage,
                    balance: 23_918_44, connectionID: "invest", updatedAt: updated),
            Account(id: "roth", name: "Roth IRA", institution: "Meridian Invest", mask: "5583", kind: .retirement,
                    balance: 31_204_19, connectionID: "invest", updatedAt: updated),
            Account(id: "auto", name: "Auto Loan", institution: "Cascade Auto Finance", mask: "1187", kind: .loan,
                    balance: 11_872_00, connectionID: "bank", updatedAt: updated),
        ]
        var history: [String: [BalancePoint]] = ["brokerage": [], "roth": [], "auto": []]
        let days = Day.range(firstMonth.first, today)
        // Walk backwards so each line ends exactly on today's balance.
        var brokerage = 23_918_44, roth = 31_204_19
        for day in days.reversed() {
            history["brokerage"]!.insert(BalancePoint(day: day, balance: brokerage), at: 0)
            history["roth"]!.insert(BalancePoint(day: day, balance: roth), at: 0)
            brokerage -= random.next(-165_00...205_00)
            roth -= random.next(-190_00...235_00)
            history["auto"]!.insert(BalancePoint(day: day, balance: 11_872_00
                + list.filter { $0.accountID == "auto" && $0.day > day }.count * 262_00), at: 0)
        }
        return Snapshot(
            connections: [
                Connection(id: "bank", institution: "Harbor Bank", kind: "bank", status: .ok, updatedAt: updated),
                Connection(id: "invest", institution: "Meridian Invest", kind: "invest", status: .ok, updatedAt: updated),
            ],
            accounts: accounts, transactions: list, history: history, fetchedAt: updated, environment: "sample")
    }
}
