import SwiftUI

struct TransactionFilter: Equatable {
    enum Kind: String, CaseIterable, Identifiable {
        case all = "All", moneyIn = "Money in", purchases = "Purchases", pending = "Pending"
        var id: String { rawValue }
    }
    var kind: Kind = .all
    var accountID: String?
    var category: Category?
    var search = ""

    func matches(_ t: Transaction, _ ledger: Ledger) -> Bool {
        let c = ledger.category(t)
        switch kind {
        case .all: break
        // A loan or brokerage account's own entries only count when that account is picked.
        case .moneyIn: if t.amount <= 0 || c == .transfer || (accountID == nil && !ledger.isEveryday(t)) { return false }
        case .purchases: if t.amount >= 0 || !c.isSpending || !ledger.isEveryday(t) { return false }
        case .pending: if !t.pending { return false }
        }
        if let accountID, t.accountID != accountID { return false }
        if let category, c != category { return false }
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        if q.isEmpty { return true }
        if t.title.lowercased().contains(q) || t.name.lowercased().contains(q) || c.title.lowercased().contains(q) { return true }
        let digits = q.filter { $0.isNumber || $0 == "." }
        // "$1,450" finds 1450.00 and "12.3" finds 12.34.
        guard !digits.isEmpty, q.allSatisfy({ $0.isNumber || "$.,-+ ".contains($0) }) else { return false }
        return Money.text(abs(t.amount)).filter { $0 != "," && $0 != "$" }.hasPrefix(digits)
    }
}

struct TransactionsView: View {
    @Environment(AppModel.self) private var model
    @State private var filter = TransactionFilter()

    var body: some View {
        let ledger = model.ledger
        let shown = ledger.transactions.filter { filter.matches($0, ledger) }
        let days = Dictionary(grouping: shown, by: \.day).sorted { $0.key > $1.key }
        NavigationStack {
            List {
                Section {
                    filters(ledger)
                        .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
                        .listRowBackground(Color.clear)
                }
                ForEach(days, id: \.key) { day, list in
                    Section {
                        ForEach(list) { t in
                            NavigationLink(value: t) { TransactionRow(transaction: t) }
                                .accessibilityIdentifier("transaction-\(t.id)")
                                .listRowBackground(Color.card)
                        }
                    } header: {
                        HStack {
                            Text(day.relative(to: model.today))
                            Spacer()
                            Text(Money.text(total(list, ledger), signed: true)).monospacedDigit()
                        }
                        .font(.subheadline.weight(.medium))
                        .textCase(nil)
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .listSectionSpacing(.compact)
            .scrollContentBackground(.hidden)
            .background(Color.page)
            .overlay {
                if shown.isEmpty {
                    ContentUnavailableView {
                        Label(ledger.transactions.isEmpty ? "No transactions yet" : "No matches", systemImage: "magnifyingglass")
                    } description: {
                        Text(ledger.transactions.isEmpty ? "Connect a bank in Accounts to see them." : "Try another search or clear the filters.")
                    }
                }
            }
            .navigationTitle("Transactions")
            .searchable(text: $filter.search, prompt: "Name, category or amount")
            .refreshable { await model.refresh() }
            .navigationDestination(for: Transaction.self) { TransactionDetail(id: $0.id) }
        }
    }

    /// Transfers would make a day look busy when nothing was earned or spent.
    private func total(_ list: [Transaction], _ ledger: Ledger) -> Cents {
        list.filter { ledger.category($0) != .transfer && (filter.accountID != nil || ledger.isEveryday($0)) }.reduce(0) { $0 + $1.amount }
    }

    private func filters(_ ledger: Ledger) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(TransactionFilter.Kind.allCases) { k in
                    Button { filter.kind = k } label: { Chip(text: k.rawValue, isOn: filter.kind == k) }
                        .accessibilityAddTraits(filter.kind == k ? .isSelected : [])
                }
                Menu {
                    Picker("Account", selection: $filter.accountID) {
                        Text("All accounts").tag(String?.none)
                        ForEach(ledger.accounts.filter { !$0.isManual }) { a in Text(a.name).tag(String?.some(a.id)) }
                    }
                } label: {
                    Chip(text: filter.accountID.flatMap { ledger.account($0)?.name } ?? "Account", isOn: filter.accountID != nil, isMenu: true)
                }
                Menu {
                    Picker("Category", selection: $filter.category) {
                        Text("All categories").tag(Category?.none)
                        ForEach(Category.allCases) { c in Label(c.title, systemImage: c.icon).tag(Category?.some(c)) }
                    }
                } label: {
                    Chip(text: filter.category?.title ?? "Category", isOn: filter.category != nil, isMenu: true)
                }
                if filter.accountID != nil || filter.category != nil || filter.kind != .all {
                    Button("Clear") { filter = TransactionFilter(search: filter.search) }.font(.subheadline)
                }
            }
            .padding(.horizontal, 4)
        }
        .buttonStyle(.plain)
    }
}

struct Chip: View {
    var text: String
    var isOn: Bool
    var isMenu = false
    var body: some View {
        HStack(spacing: 4) {
            Text(text)
            if isMenu { Image(systemName: "chevron.down").font(.caption2.weight(.bold)) }
        }
        .font(.subheadline.weight(.medium))
        .foregroundStyle(isOn ? Color.page : .primary)
        .padding(.horizontal, 14)
        .frame(minHeight: 36)
        .background(isOn ? Color.primary : Color.card, in: Capsule())
        .contentShape(Capsule())
    }
}

struct TransactionDetail: View {
    @Environment(AppModel.self) private var model
    var id: String
    @State private var picks = false

    var body: some View {
        if let t = model.ledger.transactions.first(where: { $0.id == id }) {
            content(t)
        } else {
            ContentUnavailableView("This transaction is gone", systemImage: "questionmark.circle",
                                   description: Text("Pending transactions are replaced when they post."))
        }
    }

    private func content(_ t: Transaction) -> some View {
        let ledger = model.ledger
        let category = ledger.category(t)
        let same = ledger.transactions.filter { $0.payerKey == t.payerKey && ($0.amount >= 0) == (t.amount >= 0) }
        let account = ledger.account(t.accountID)
        return List {
            Section {
                VStack(spacing: 6) {
                    IconBadge(symbol: category.icon)
                    Text(t.title).font(.title3.weight(.semibold)).multilineTextAlignment(.center)
                    Text(Money.text(t.amount, signed: true)).font(.largeTitle.monospacedDigit().weight(.semibold)).fontWidth(.expanded)
                        .lineLimit(1).minimumScaleFactor(0.5)
                    Text(t.day.long).font(.subheadline).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
                .accessibilityElement(children: .combine)
            }
            Section {
                Button { picks = true } label: {
                    SplitRow {
                        Text("Category")
                    } trailing: {
                        HStack(spacing: 6) {
                            Image(systemName: category.icon).imageScale(.small).accessibilityHidden(true)
                            Text(category.title)
                            Image(systemName: "chevron.up.chevron.down").font(.caption).accessibilityHidden(true)
                        }
                        .foregroundStyle(Color.accentColor)
                    }
                    .contentShape(Rectangle())
                }
                .foregroundStyle(.primary)
                .accessibilityIdentifier("change-category")
            } footer: {
                Text(reason(t, category))
            }
            .listRowBackground(Color.card)
            Section("Details") {
                if let account { LabeledContent("Account", value: account.mask.map { "\(account.name) ··\($0)" } ?? account.name) }
                LabeledContent("Status", value: t.pending ? "Pending" : "Posted")
                LabeledContent("Bank description") { Text(t.name).textSelection(.enabled).multilineTextAlignment(.trailing) }
            }
            .listRowBackground(Color.card)
            if same.count > 1 {
                Section("\(t.title) history") {
                    LabeledContent("Transactions", value: "\(same.count)")
                    LabeledContent("Average", value: Money.text(abs(same.reduce(0) { $0 + $1.amount }) / same.count))
                    LabeledContent("Total", value: Money.text(abs(same.reduce(0) { $0 + $1.amount })))
                    ForEach(same.filter { $0.id != t.id }.prefix(5)) { s in
                        LabeledContent(s.day.medium, value: Money.text(s.amount, signed: true))
                    }
                }
                .monospacedDigit()
                .listRowBackground(Color.card)
            }
        }
        .scrollContentBackground(.hidden)
        .background(Color.page)
        .navigationTitle("Transaction")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $picks) { CategoryPicker(transaction: t, current: category) }
    }

    private func reason(_ t: Transaction, _ c: Category) -> String {
        if model.user.overrides[t.id] != nil { return "You set this for this transaction only." }
        if model.user.rules[UserData.ruleKey(t)] != nil { return "You always file \(t.title) here." }
        if c == .transfer { return "Money moving between your own accounts, or a card payment. It is not counted as spending or income." }
        if c == .income, t.payerKey == model.ledger.cycle.source?.payerKey { return "Recognized as your paycheck." }
        return "Suggested by your bank's label."
    }
}

struct CategoryPicker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var transaction: Transaction
    var current: Category
    @State private var choice: Category?

    var body: some View {
        NavigationStack {
            List(Category.allCases) { c in
                Button { choice = c } label: {
                    HStack(spacing: 12) {
                        IconBadge(symbol: c.icon)
                        Text(c.title)
                        Spacer()
                        if c == current { Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(Color.accentColor) }
                    }
                    .contentShape(Rectangle())
                }
                .foregroundStyle(.primary)
                .accessibilityAddTraits(c == current ? .isSelected : [])
            }
            .navigationTitle("Choose a category")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .confirmationDialog(choice.map { "File as \($0.title)" } ?? "", isPresented: Binding(get: { choice != nil }, set: { if !$0 { choice = nil } }),
                                titleVisibility: .visible, presenting: choice) { c in
                Button("Only this transaction") { set(c, .once) }
                Button("Always for \(transaction.title)") { set(c, .always) }
            } message: { _ in
                Text(transaction.amount >= 0 ? "“Always” covers money you receive from this payer, past and future."
                                             : "“Always” covers payments you make here, past and future.")
            }
        }
    }

    private func set(_ c: Category, _ scope: CategoryScope) {
        model.setCategory(c, for: transaction, scope: scope)
        dismiss()
    }
}
