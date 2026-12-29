import SwiftUI

extension Color {
    init(light: UInt32, dark: UInt32) {
        self.init(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: dark) : UIColor(hex: light) })
    }
    static let page = Color(light: 0xEAF0F7, dark: 0x0C111D)
    static let card = Color(light: 0xFFFFFF, dark: 0x161C2A)
    static let track = Color(light: 0xE3EAF3, dark: 0x262F42)
    /// Chart colors, checked for color blindness and contrast in both modes.
    static let moneyIn = Color(light: 0x1F6FC2, dark: 0x4A94E0)
    static let spent = Color(light: 0xC8641B, dark: 0xCF7434)
    static let warning = Color(light: 0xB3261E, dark: 0xF2766B)
}

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(red: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

/// Morning just after payday, dusk just before the next one. The upper sky is always
/// deep enough for white text.
struct Sky: View {
    var progress: Double
    @Environment(\.colorScheme) private var scheme

    private static let stops: [(at: Double, colors: [UInt32])] = [
        (0.0, [0x1D5A9E, 0x2F70B4, 0x5E93C4, 0xE9B384]),
        (0.45, [0x17568F, 0x23699F, 0x3F82B4, 0x9CC3DC]),
        (0.75, [0x263A7D, 0x4A4A8E, 0x8A5C93, 0xE79A72]),
        (1.0, [0x171B45, 0x38285F, 0x71395F, 0xD9644C]),
    ]

    static func colors(_ progress: Double, dark: Bool) -> [Color] {
        let p = min(1, max(0, progress))
        let upper = stops.firstIndex { $0.at >= p } ?? stops.count - 1
        let lower = max(0, upper - 1)
        let span = stops[upper].at - stops[lower].at
        let f = span > 0 ? (p - stops[lower].at) / span : 0
        return zip(stops[lower].colors, stops[upper].colors).map { a, b in
            func channel(_ shift: UInt32) -> Double {
                let x = Double(a >> shift & 0xFF), y = Double(b >> shift & 0xFF)
                return (x + (y - x) * f) / 255 * (dark ? 0.62 : 1)
            }
            return Color(red: channel(16), green: channel(8), blue: channel(0))
        }
    }

    var body: some View {
        let c = Sky.colors(progress, dark: scheme == .dark)
        LinearGradient(stops: [.init(color: c[0], location: 0), .init(color: c[1], location: 0.45),
                               .init(color: c[2], location: 0.8), .init(color: c[3], location: 1)],
                       startPoint: .top, endPoint: .bottom)
    }
}

/// The app's mark: a glide slope down to a runway.
struct GlideMark: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addCurve(to: CGPoint(x: r.maxX * 0.72, y: r.maxY),
                   control1: CGPoint(x: r.width * 0.3, y: r.height * 0.15), control2: CGPoint(x: r.width * 0.45, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
        return p
    }
}

struct Card<Content: View>: View {
    var title: String?
    var trailing: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let title {
                SplitRow(alignment: .firstTextBaseline) {
                    Text(title).font(.headline).accessibilityAddTraits(.isHeader)
                } trailing: {
                    if let trailing { Text(trailing).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary) }
                }
            }
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

/// Words on the left, a value on the right that never wraps. Stacked at large text sizes.
struct SplitRow<Leading: View, Trailing: View>: View {
    @Environment(\.dynamicTypeSize) private var size
    var alignment: VerticalAlignment = .center
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing

    var body: some View {
        if size.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 4) {
                leading
                trailing
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            HStack(alignment: alignment, spacing: 0) {
                // Without the priority the spacer takes half the room and names wrap early.
                leading.layoutPriority(1)
                Spacer(minLength: 8)
                trailing.fixedSize()
            }
        }
    }
}

/// An amount whose digits roll when it changes.
struct Amount: View {
    var cents: Cents
    var whole = false
    var signed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Text(Money.text(cents, whole: whole, signed: signed))
            .monospacedDigit()
            .contentTransition(reduceMotion ? .identity : .numericText(value: Double(cents)))
            .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: cents)
    }
}

/// Side by side normally, stacked at large text sizes.
struct Adaptive<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var size
    var spacing: CGFloat = 12
    @ViewBuilder var content: Content
    var body: some View {
        if size.isAccessibilitySize {
            VStack(alignment: .leading, spacing: spacing) { content }
        } else {
            HStack(alignment: .top, spacing: spacing) { content }
        }
    }
}

struct IconBadge: View {
    var symbol: String
    @ScaledMetric(relativeTo: .body) private var size: CGFloat = 36
    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.42, weight: .semibold))
            .foregroundStyle(Color.accentColor)
            .frame(width: size, height: size)
            .background(Color.accentColor.opacity(0.13), in: RoundedRectangle(cornerRadius: size * 0.3, style: .continuous))
            .accessibilityHidden(true)
    }
}

struct Meter: View {
    var fraction: Double
    var color: Color = .accentColor
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.track)
                Capsule().fill(color).frame(width: max(fraction > 0 ? 6 : 0, g.size.width * min(1, max(0, fraction))))
            }
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }
}

extension Category {
    var icon: String {
        switch self {
        case .income: return "arrow.down.to.line"
        case .housing: return "house.fill"
        case .utilities: return "bolt.fill"
        case .groceries: return "cart.fill"
        case .dining: return "fork.knife"
        case .transport: return "car.fill"
        case .travel: return "airplane"
        case .shopping: return "bag.fill"
        case .entertainment: return "ticket.fill"
        case .subscriptions: return "play.rectangle.fill"
        case .health: return "cross.case.fill"
        case .personal: return "figure.run"
        case .loans: return "signature"
        case .cash: return "banknote.fill"
        case .fees: return "exclamationmark.circle.fill"
        case .giving: return "gift.fill"
        case .other: return "square.grid.2x2.fill"
        case .transfer: return "arrow.left.arrow.right"
        }
    }
}

extension AccountKind {
    var icon: String {
        switch self {
        case .checking: return "dollarsign.circle.fill"
        case .savings: return "umbrella.fill"
        case .credit: return "creditcard.fill"
        case .brokerage: return "chart.line.uptrend.xyaxis"
        case .retirement: return "leaf.fill"
        case .loan: return "signature"
        }
    }
}

extension Day {
    /// "Tue, Dec 29"
    var medium: String { date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()) }
    /// "Dec 29"
    var short: String { date.formatted(.dateTime.month(.abbreviated).day()) }
    var long: String { date.formatted(.dateTime.weekday(.wide).month(.wide).day().year()) }

    func relative(to today: Day) -> String {
        switch self - today {
        case 0: return "Today"
        case -1: return "Yesterday"
        case 1: return "Tomorrow"
        default: return medium
        }
    }
}

extension Month {
    var name: String { first.date.formatted(.dateTime.month(.wide)) }
    var short: String { first.date.formatted(.dateTime.month(.abbreviated)) }
    var nameAndYear: String { first.date.formatted(.dateTime.month(.wide).year()) }
}

struct TransactionRow: View {
    @Environment(AppModel.self) private var model
    var transaction: Transaction
    var showsDay = false

    var body: some View {
        let category = model.ledger.category(transaction)
        let account = model.ledger.account(transaction.accountID)
        HStack(spacing: 12) {
            IconBadge(symbol: category.icon)
            SplitRow {
                VStack(alignment: .leading, spacing: 2) {
                    Text(transaction.title).font(.body).lineLimit(2)
                    Text(detail(category, account)).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
            } trailing: {
                Text(Money.text(transaction.amount, signed: true))
                    .font(.body.monospacedDigit().weight(transaction.amount > 0 ? .semibold : .regular))
                    .foregroundStyle(category == .transfer || transaction.pending ? .secondary : .primary)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func detail(_ category: Category, _ account: Account?) -> String {
        var parts = [category.title]
        if showsDay { parts.insert(transaction.day.relative(to: model.today), at: 0) }
        if transaction.pending { parts.append("Pending") }
        if !showsDay, let account { parts.append(account.mask.map { "\(account.name) ··\($0)" } ?? account.name) }
        return parts.joined(separator: " · ")
    }
}

/// Text field for an amount of money.
struct AmountField: View {
    var title: String
    @Binding var text: String
    var body: some View {
        TextField(title, text: $text).keyboardType(.decimalPad).monospacedDigit()
    }
}
