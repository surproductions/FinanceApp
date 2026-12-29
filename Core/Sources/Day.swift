import Foundation

/// A calendar date with no time or time zone. Bank transactions are dated this way,
/// so using it everywhere avoids off-by-one days when the phone changes time zone.
struct Day: Hashable, Comparable, Codable, Sendable {
    /// Days since 1970-01-01.
    let number: Int

    init(number: Int) { self.number = number }

    init(_ year: Int, _ month: Int, _ day: Int) {
        // Proleptic Gregorian civil-date algorithm.
        let y = month <= 2 ? year - 1 : year
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let doy = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        number = era * 146_097 + doe - 719_468
    }

    /// Parses "yyyy-MM-dd", rejecting dates that do not exist.
    init?(_ text: String) {
        let parts = text.prefix(10).split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]),
              (1...12).contains(m), d >= 1, d <= Day.length(ofMonth: m, year: y) else { return nil }
        self.init(y, m, d)
    }

    init(date: Date, calendar: Calendar = .current) {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        let c = gregorian.dateComponents([.year, .month, .day], from: date)
        self.init(c.year!, c.month!, c.day!)
    }

    static var today: Day { Day(date: Date()) }

    var components: (year: Int, month: Int, day: Int) {
        let z = number + 719_468
        let era = (z >= 0 ? z : z - 146_096) / 146_097
        let doe = z - era * 146_097
        let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let d = doy - (153 * mp + 2) / 5 + 1
        let m = mp < 10 ? mp + 3 : mp - 9
        return (yoe + era * 400 + (m <= 2 ? 1 : 0), m, d)
    }

    var year: Int { components.year }
    var month: Int { components.month }
    var day: Int { components.day }

    /// 0 = Sunday … 6 = Saturday.
    var weekday: Int { ((number + 4) % 7 + 7) % 7 }

    var iso: String {
        let c = components
        return String(format: "%04d-%02d-%02d", c.year, c.month, c.day)
    }

    var monthKey: Month { let c = components; return Month(c.year, c.month) }

    /// Noon local time, for charts and date formatting.
    var date: Date {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = Calendar.current.timeZone
        let c = components
        return gregorian.date(from: DateComponents(year: c.year, month: c.month, day: c.day, hour: 12))!
    }

    func adding(_ days: Int) -> Day { Day(number: number + days) }

    static func < (a: Day, b: Day) -> Bool { a.number < b.number }
    static func - (a: Day, b: Day) -> Int { a.number - b.number }

    static func length(ofMonth m: Int, year y: Int) -> Int {
        switch m {
        case 2: return (y % 4 == 0 && y % 100 != 0) || y % 400 == 0 ? 29 : 28
        case 4, 6, 9, 11: return 30
        default: return 31
        }
    }

    static func range(_ from: Day, _ through: Day) -> [Day] {
        from > through ? [] : (from.number...through.number).map(Day.init(number:))
    }

    init(from decoder: Decoder) throws {
        let text = try decoder.singleValueContainer().decode(String.self)
        guard let d = Day(text) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Bad date"))
        }
        self = d
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(iso)
    }
}

struct Month: Hashable, Comparable, Sendable {
    let year: Int
    let month: Int

    init(_ year: Int, _ month: Int) { self.year = year; self.month = month }

    var length: Int { Day.length(ofMonth: month, year: year) }
    var first: Day { Day(year, month, 1) }
    var last: Day { Day(year, month, length) }

    func adding(_ n: Int) -> Month {
        let i = year * 12 + (month - 1) + n
        return Month(i / 12, i % 12 + 1)
    }

    /// The given day of this month, pulled back when the month is too short.
    func day(_ d: Int) -> Day { Day(year, month, min(max(d, 1), length)) }

    static func < (a: Month, b: Month) -> Bool { (a.year, a.month) < (b.year, b.month) }
}
