import Foundation

/// Whole cents. Money is never stored as floating point.
typealias Cents = Int

enum AccountKind: String, Codable, CaseIterable, Sendable, Identifiable {
    case checking, savings, credit, brokerage, retirement, loan
    var id: String { rawValue }

    var title: String {
        switch self {
        case .checking: return "Checking"
        case .savings: return "Savings"
        case .credit: return "Credit card"
        case .brokerage: return "Brokerage"
        case .retirement: return "Retirement"
        case .loan: return "Loan"
        }
    }

    /// The stored balance is what is owed, so it lowers net worth.
    var isDebt: Bool { self == .credit || self == .loan }

    /// Only these accounts count toward spending and income.
    var isEveryday: Bool { self == .checking || self == .savings || self == .credit }

    var group: AccountGroup {
        switch self {
        case .checking, .savings, .credit: return .cashAndCards
        case .brokerage: return .invested
        case .retirement: return .retirement
        case .loan: return .loans
        }
    }

    init(plaidType: String, subtype: String?) {
        let sub = (subtype ?? "").lowercased()
        switch plaidType.lowercased() {
        case "credit": self = .credit
        case "loan": self = .loan
        case "investment", "brokerage":
            let retirement = ["401", "403", "457", "ira", "roth", "keogh", "pension", "retirement",
                              "profit sharing", "thrift", "sep", "simple", "sarsep"]
            self = retirement.contains { sub.contains($0) } ? .retirement : .brokerage
        default:
            self = ["checking", "cash management", "prepaid", "paypal", "ebt"].contains { sub.contains($0) }
                || sub.isEmpty ? .checking : .savings
        }
    }
}

enum AccountGroup: String, CaseIterable, Sendable, Identifiable {
    case cashAndCards, invested, retirement, loans
    var id: String { rawValue }
    var title: String {
        switch self {
        case .cashAndCards: return "Cash and cards"
        case .invested: return "Invested"
        case .retirement: return "Retirement"
        case .loans: return "Loans"
        }
    }
}

struct Account: Identifiable, Hashable, Codable, Sendable {
    var id: String
    var name: String
    var institution: String?
    var mask: String?
    var kind: AccountKind
    /// Current balance. For cards and loans this is the amount owed.
    var balance: Cents
    /// Spendable balance, when the bank reports one.
    var available: Cents?
    var creditLimit: Cents?
    var connectionID: String?
    var updatedAt: Date?
    var isManual = false

    /// Effect on net worth.
    var net: Cents { kind.isDebt ? -balance : balance }
}

struct Transaction: Identifiable, Hashable, Codable, Sendable {
    var id: String
    var accountID: String
    var day: Day
    /// Positive is money in, negative is money out (the opposite of Plaid).
    var amount: Cents
    var name: String
    var merchant: String?
    var primary: String?
    var detailed: String?
    var pending = false
    /// The pending transaction this one replaced, so a category set while pending is kept.
    var pendingID: String?

    var title: String {
        if let merchant, !merchant.isEmpty { return merchant }
        // Banks shout. "ONLINE TRANSFER" reads better as "Online Transfer".
        return name == name.uppercased() ? name.capitalized : name
    }

    /// Stable name for the other side of the payment.
    var payerKey: String { PayerKey.make(title) }
}

enum PayerKey {
    private static let noise: Set<String> = [
        "ach", "ppd", "web", "id", "des", "co", "inc", "llc", "corp", "pos", "debit", "credit", "card",
        "purchase", "recurring", "payment", "pmt", "autopay", "online", "direct", "dep", "deposit", "dir",
        "payroll", "salary", "ref", "trace", "indn", "ccd", "the", "usa", "us", "com", "www",
    ]

    /// Lowercases and drops numbers, reference codes and bank jargon, so
    /// "SKYWARD AIR PPD ID: 88213" and "Skyward Air" share one key.
    static func make(_ raw: String) -> String {
        let tokens = raw.lowercased()
            .split { !($0.isLetter || $0.isNumber || $0 == "'") }
            .map { $0.replacingOccurrences(of: "'", with: "") }
        let kept = tokens.filter { t in
            t.count > 1 && !t.contains(where: \.isNumber) && !noise.contains(t)
        }
        let result = (kept.isEmpty ? tokens : kept).prefix(4).joined(separator: " ")
        return result.isEmpty ? raw.lowercased() : result
    }
}

enum Category: String, Codable, CaseIterable, Sendable, Identifiable {
    case income, housing, utilities, groceries, dining, transport, travel, shopping, entertainment
    case subscriptions, health, personal, loans, cash, fees, giving, other, transfer
    var id: String { rawValue }

    var title: String {
        switch self {
        case .income: return "Income"
        case .housing: return "Housing"
        case .utilities: return "Utilities"
        case .groceries: return "Groceries"
        case .dining: return "Dining"
        case .transport: return "Transport"
        case .travel: return "Travel"
        case .shopping: return "Shopping"
        case .entertainment: return "Entertainment"
        case .subscriptions: return "Subscriptions"
        case .health: return "Health"
        case .personal: return "Personal care"
        case .loans: return "Loan payments"
        case .cash: return "Cash and ATM"
        case .fees: return "Bank fees"
        case .giving: return "Giving"
        case .other: return "Other"
        case .transfer: return "Transfer"
        }
    }

    var isSpending: Bool { self != .income && self != .transfer }
    static var spending: [Category] { allCases.filter(\.isSpending) }

    /// Maps Plaid's personal finance category (v1 and v2) to ours.
    static func fromPlaid(primary: String?, detailed: String?) -> Category? {
        let d = detailed ?? ""
        switch primary ?? "" {
        case "INCOME": return .income
        case "TRANSFER_IN": return d.contains("DEPOSIT") ? .income : .transfer
        case "TRANSFER_OUT": return d.contains("WITHDRAWAL") ? .cash : .transfer
        case "LOAN_PAYMENTS": return d.contains("CREDIT_CARD") ? .transfer : (d.contains("MORTGAGE") ? .housing : .loans)
        case "LOAN_DISBURSEMENTS": return .transfer
        case "BANK_FEES": return .fees
        case "ENTERTAINMENT":
            return d.contains("TV_AND_MOVIES") || d.contains("MUSIC") ? .subscriptions : .entertainment
        case "FOOD_AND_DRINK": return d.contains("GROCERIES") ? .groceries : .dining
        case "GENERAL_MERCHANDISE", "HOME_IMPROVEMENT": return .shopping
        case "MEDICAL": return .health
        case "PERSONAL_CARE": return .personal
        case "GENERAL_SERVICES": return .other
        case "GOVERNMENT_AND_NON_PROFIT": return d.contains("DONATION") ? .giving : .other
        case "TRANSPORTATION": return .transport
        case "TRAVEL": return .travel
        case "RENT_AND_UTILITIES": return d.hasSuffix("_RENT") ? .housing : .utilities
        case "": return nil
        default: return .other
        }
    }
}

struct BalancePoint: Hashable, Codable, Sendable {
    var day: Day
    var balance: Cents
}

enum ConnectionStatus: String, Codable, Sendable {
    case ok, loading, loginRequired = "login_required", error
}

struct Connection: Identifiable, Hashable, Codable, Sendable {
    var id: String
    var institution: String
    var kind: String
    var status: ConnectionStatus
    var message: String?
    var updatedAt: Date?
    var consentExpiresAt: Date?
}

/// Everything the server knows, as last downloaded.
struct Snapshot: Codable, Sendable {
    var connections: [Connection] = []
    var accounts: [Account] = []
    var transactions: [Transaction] = []
    /// Balances recorded on past days, by account.
    var history: [String: [BalancePoint]] = [:]
    var fetchedAt: Date?
    var environment: String?
    var connectionsUsed: Int?
    var connectionsLimit: Int?
}

struct ManualAccount: Identifiable, Hashable, Codable, Sendable {
    var id: String
    var name: String
    var kind: AccountKind
    var history: [BalancePoint]
    var updatedAt: Date

    var balance: Cents { history.last?.balance ?? 0 }

    var account: Account {
        Account(id: id, name: name, kind: kind, balance: balance, updatedAt: updatedAt, isManual: true)
    }

    mutating func setBalance(_ cents: Cents, on day: Day, at time: Date) {
        history.removeAll { $0.day >= day }
        history.append(BalancePoint(day: day, balance: cents))
        updatedAt = time
    }
}

enum PayChoice: Hashable, Codable, Sendable {
    case automatic
    case payer(String)
}

/// Everything the user decides. Stored only on the device.
struct UserData: Codable, Sendable {
    /// Category for one transaction, by transaction id.
    var overrides: [String: Category] = [:]
    /// Category for every transaction with a payer, by `ruleKey`.
    var rules: [String: Category] = [:]
    var limits: [String: Cents] = [:]
    var manualAccounts: [ManualAccount] = []
    /// Bills marked paid by hand, as "billID|due date".
    var paidBills: Set<String> = []
    var ignoredBills: Set<String> = []
    var payChoice: PayChoice = .automatic
    var nextPayday: Day?
    var cushion: Cents = 300_00

    init() {}

    /// Tolerates missing keys so older saved files still open after an update.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        overrides = try c.decodeIfPresent([String: Category].self, forKey: .overrides) ?? [:]
        rules = try c.decodeIfPresent([String: Category].self, forKey: .rules) ?? [:]
        limits = try c.decodeIfPresent([String: Cents].self, forKey: .limits) ?? [:]
        manualAccounts = try c.decodeIfPresent([ManualAccount].self, forKey: .manualAccounts) ?? []
        paidBills = try c.decodeIfPresent(Set<String>.self, forKey: .paidBills) ?? []
        ignoredBills = try c.decodeIfPresent(Set<String>.self, forKey: .ignoredBills) ?? []
        payChoice = try c.decodeIfPresent(PayChoice.self, forKey: .payChoice) ?? .automatic
        nextPayday = try c.decodeIfPresent(Day.self, forKey: .nextPayday)
        cushion = try c.decodeIfPresent(Cents.self, forKey: .cushion) ?? 300_00
    }

    /// Money in and money out are separate rules: labelling an airline's paychecks as
    /// income must not turn a plane ticket from the same airline into income.
    static func ruleKey(_ t: Transaction) -> String { (t.amount >= 0 ? "in:" : "out:") + t.payerKey }
}
