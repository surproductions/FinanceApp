import SwiftUI

struct AccountsView: View {
    @Environment(AppModel.self) private var model
    @State private var range: ChartRange = .half
    @State private var addsManual = false
    @State private var showsConnect = false

    var body: some View {
        let ledger = model.ledger
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    ConnectionNotices()
                    Card {
                        BalanceChart(title: "Net worth", points: ledger.netWorthHistory(days: range.days), today: model.today, range: $range)
                    }
                    ForEach(AccountGroup.allCases) { g in group(g, ledger) }
                    if ledger.accounts.isEmpty {
                        Card(title: "No accounts yet") {
                            Text("Connect a bank or brokerage, or add an account by hand.").foregroundStyle(.secondary)
                            addMenu { Label("Add an account", systemImage: "plus") }.buttonStyle(.borderedProminent)
                        }
                    }
                    if model.mode == .live, model.snapshot.accounts.contains(where: { !$0.kind.isEveryday }) {
                        Text("Investment and loan history starts the day you connect. Before that, the chart holds their first known balance.")
                            .font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 4)
                    }
                }
                .padding(16)
            }
            .background(Color.page)
            .navigationTitle("Accounts")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    addMenu { Image(systemName: "plus") }.accessibilityLabel("Add an account").accessibilityIdentifier("add-account")
                }
            }
            .refreshable { await model.refresh() }
            .navigationDestination(for: Account.self) { AccountDetail(id: $0.id) }
            .navigationDestination(for: Transaction.self) { TransactionDetail(id: $0.id) }
            .sheet(isPresented: $addsManual) { ManualAccountEditor(account: nil) }
            .sheet(isPresented: $showsConnect) { NavigationStack { ConnectionsView().toolbar { DoneButton() } } }
        }
    }

    private func addMenu<L: View>(@ViewBuilder label: () -> L) -> some View {
        Menu {
            Button("Connect with Plaid", systemImage: "link") { showsConnect = true }
            Button("Add by hand", systemImage: "square.and.pencil") { addsManual = true }
        } label: { label() }
    }

    @ViewBuilder private func group(_ g: AccountGroup, _ ledger: Ledger) -> some View {
        let list = ledger.accounts.filter { $0.kind.group == g }
            .sorted { ($0.kind.order, $1.net) < ($1.kind.order, $0.net) }
        if !list.isEmpty {
            Card(title: g.title, trailing: Money.text(list.reduce(0) { $0 + $1.net })) {
                ForEach(list) { a in
                    NavigationLink(value: a) { row(a) }.buttonStyle(.plain).accessibilityIdentifier("account-\(a.id)")
                }
            }
        }
    }

    private func row(_ a: Account) -> some View {
        HStack(spacing: 12) {
            IconBadge(symbol: a.kind.icon)
            SplitRow {
                VStack(alignment: .leading, spacing: 2) {
                    Text(a.name).lineLimit(2)
                    Text(a.isManual ? "Added by hand" : [a.institution, a.mask.map { "··\($0)" }].compactMap { $0 }.joined(separator: " "))
                        .font(.caption).foregroundStyle(.secondary)
                }
            } trailing: {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(Money.text(a.net)).monospacedDigit()
                    if let updated = a.updatedAt {
                        Text(updated, format: .relative(presentation: .named)).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

extension AccountKind {
    var order: Int { AccountKind.allCases.firstIndex(of: self)! }
}

struct AccountDetail: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var id: String
    @State private var range: ChartRange = .quarter
    @State private var edits = false
    @State private var removes = false
    @State private var shown = 25

    var body: some View {
        if let a = model.ledger.account(id) {
            content(a)
        } else {
            ContentUnavailableView("This account is gone", systemImage: "building.columns")
        }
    }

    private func content(_ a: Account) -> some View {
        let ledger = model.ledger
        let start = model.today.adding(-range.days)
        let flow = ledger.flows(accountID: a.id, since: start)
        let list = ledger.transactions.filter { $0.accountID == a.id }
        return ScrollView {
            VStack(spacing: 14) {
                Card {
                    BalanceChart(title: a.kind.isDebt ? "Owed" : "Balance", points: ledger.balances(a, from: start),
                                 isDebt: a.kind.isDebt, today: model.today, range: $range)
                }
                if !a.isManual {
                    Adaptive {
                        flowTile(a.kind == .credit ? "Payments and refunds" : "Money in", flow.moneyIn, "arrow.down.left")
                        flowTile(a.kind == .credit ? "Purchases" : "Money out", flow.moneyOut, "arrow.up.right")
                    }
                }
                Card(title: "Details") {
                    detail("Type", a.kind.title)
                    if let i = a.institution { detail("Institution", i) }
                    if let m = a.mask { detail("Account number", "Ends in \(m)") }
                    if let v = a.available, !a.kind.isDebt { detail("Available now", Money.text(v)) }
                    if let limit = a.creditLimit {
                        detail("Credit limit", Money.text(limit, whole: true))
                        if limit > 0 { detail("Limit used", (Double(max(0, a.balance)) / Double(limit)).formatted(.percent.precision(.fractionLength(0)))) }
                    }
                    if let u = a.updatedAt { detail("Last updated", u.formatted(date: .abbreviated, time: .shortened)) }
                }
                if a.isManual {
                    Card(title: "Added by hand") {
                        Text("Update the balance whenever you get a statement. Each change adds a point to the chart.")
                            .font(.subheadline).foregroundStyle(.secondary)
                        HStack {
                            Button("Edit account") { edits = true }.buttonStyle(.borderedProminent)
                            Button("Remove", role: .destructive) { removes = true }.buttonStyle(.bordered)
                        }
                    }
                } else {
                    Card(title: "Transactions", trailing: list.isEmpty ? nil : "\(list.count)") {
                        if list.isEmpty { Text("No transactions from this account.").font(.subheadline).foregroundStyle(.secondary) }
                        LazyVStack(spacing: 12) {
                            ForEach(list.prefix(shown)) { t in
                                NavigationLink(value: t) { TransactionRow(transaction: t, showsDay: true) }.buttonStyle(.plain)
                            }
                        }
                        if list.count > shown { Button("Show more") { shown += 50 } }
                    }
                }
            }
            .padding(16)
        }
        .background(Color.page)
        .navigationTitle(a.name)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $edits) { ManualAccountEditor(account: a) }
        .confirmationDialog("Remove \(a.name)?", isPresented: $removes, titleVisibility: .visible) {
            Button("Remove", role: .destructive) { dismiss(); model.removeManualAccount(a.id) }
        } message: { Text("Its balance history on this iPhone is deleted.") }
    }

    private func flowTile(_ title: String, _ cents: Cents, _ icon: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(title, systemImage: icon).font(.subheadline).foregroundStyle(.secondary)
            Amount(cents: cents, whole: true).font(.title3.weight(.semibold))
            Text(range == .all ? "All time" : "Last \(range.spoken)").font(.caption).foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func detail(_ name: String, _ value: String) -> some View {
        LabeledContent(name, value: value).font(.subheadline.monospacedDigit())
    }
}

struct ManualAccountEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var account: Account?
    @State private var name = ""
    @State private var kind: AccountKind = .retirement
    @State private var balance = ""

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name, such as 403(b)", text: $name).accessibilityIdentifier("manual-name")
                Picker("Type", selection: $kind) { ForEach(AccountKind.allCases) { Text($0.title).tag($0) } }
                Section {
                    HStack {
                        Text("$").foregroundStyle(.secondary)
                        AmountField(title: kind.isDebt ? "Amount owed" : "Balance", text: $balance).accessibilityIdentifier("manual-balance")
                    }
                } footer: {
                    Text(kind.isDebt ? "Counts against your net worth." : "Counts toward your net worth."
                         + (kind == .checking ? " Checking also counts toward safe to spend." : ""))
                }
            }
            .navigationTitle(account == nil ? "Add an account" : "Edit account")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        model.saveManualAccount(id: account?.id, name: name.trimmingCharacters(in: .whitespaces), kind: kind, balance: Money.parse(balance) ?? 0)
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || Money.parse(balance) == nil)
                }
            }
            .onAppear {
                guard let account, name.isEmpty else { return }
                name = account.name
                kind = account.kind
                balance = Money.text(account.balance).filter { $0 != "$" }
            }
        }
    }
}
