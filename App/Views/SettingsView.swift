import SwiftUI

struct WelcomeView: View {
    @Environment(AppModel.self) private var model
    @State private var connects = false

    var body: some View {
        ZStack {
            Sky(progress: 0.1).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 18) {
                Spacer()
                GlideMark().stroke(.white, style: StrokeStyle(lineWidth: 6, lineCap: .round)).frame(width: 120, height: 72)
                    .accessibilityHidden(true)
                Text("Glidepath").font(.largeTitle.weight(.semibold)).fontWidth(.expanded)
                Text("See how much is safe to spend before your next paycheck lands.").font(.title3)
                Spacer()
                Group {
                    Button { model.switchTo(.sample) } label: { Text("Explore with sample data").frame(maxWidth: .infinity) }
                        .tint(.white).foregroundStyle(.black).buttonStyle(.borderedProminent)
                    Button { connects = true } label: { Text("Connect my accounts").frame(maxWidth: .infinity) }
                        .tint(.white).buttonStyle(.bordered)
                }
                .controlSize(.large).fontWeight(.semibold)
                .environment(\.colorScheme, .dark)
            }
            .foregroundStyle(.white)
            .padding(28)
        }
        .sheet(isPresented: $connects) { NavigationStack { ServerSetup().toolbar { DoneButton() } } }
    }
}

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var cushion = ""
    @State private var editsCushion = false

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            Form {
                Section("Safe to spend") {
                    NavigationLink { PaySettings() } label: {
                        LabeledContent("Payday", value: model.ledger.cycle.source?.name ?? "Not found yet")
                    }
                    Button {
                        cushion = Money.text(model.user.cushion, whole: true).filter { $0 != "$" }
                        editsCushion = true
                    } label: { LabeledContent("Cushion", value: Money.text(model.user.cushion, whole: true)) }
                        .foregroundStyle(.primary)
                    if !model.user.ignoredBills.isEmpty {
                        Button("Show \(model.user.ignoredBills.count) hidden bill\(model.user.ignoredBills.count == 1 ? "" : "s") again") { model.restoreBills() }
                    }
                }
                Section("Data") {
                    NavigationLink("Connections") { ConnectionsView() }
                    NavigationLink { RulesView() } label: { LabeledContent("Category rules", value: "\(model.user.rules.count)") }
                    if model.mode == .sample {
                        Button("Leave sample data and use my accounts") { model.switchTo(.live) }
                    } else {
                        Button("Look at sample data") { model.switchTo(.sample) }
                    }
                }
                Section {
                    Toggle("Require Face ID", isOn: $model.lockEnabled)
                } footer: {
                    Text("Glidepath locks when you leave it. Your iPhone passcode works too.")
                }
                Section {
                    LabeledContent("Version", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")
                } footer: {
                    Text("Categories, limits, paid bills and accounts you add by hand are kept only on this iPhone. Deleting the app deletes them.")
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { DoneButton() }
            .alert("Cushion", isPresented: $editsCushion) {
                AmountField(title: "Amount", text: $cushion)
                Button("Save") { if let c = Money.parse(cushion) { model.setCushion(c) } }
                Button("Cancel", role: .cancel) {}
            } message: { Text("Money you never want to spend, held back from the big number.") }
        }
    }
}

struct RulesView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let rules = model.user.rules.sorted { $0.key < $1.key }
        List {
            ForEach(rules, id: \.key) { key, category in
                let parts = key.split(separator: ":", maxSplits: 1)
                LabeledContent {
                    Text(category.title)
                } label: {
                    Text(parts.last.map { $0.capitalized } ?? key)
                    Text(parts.first == "in" ? "Money received" : "Payments")
                }
            }
            .onDelete { $0.forEach { model.removeRule(rules[$0].key) } }
        }
        .overlay {
            if rules.isEmpty {
                ContentUnavailableView("No rules yet", systemImage: "tag",
                                       description: Text("Open a transaction, change its category and choose “Always”."))
            }
        }
        .navigationTitle("Category rules")
        .toolbar { if !rules.isEmpty { EditButton() } }
    }
}

struct PaySettings: View {
    @Environment(AppModel.self) private var model
    @State private var date = Date()

    var body: some View {
        let ledger = model.ledger
        let options = ledger.payCandidates.filter { $0.paydays.last.map { $0.amount >= 50_00 } ?? false }.prefix(8)
        Form {
            Section {
                choice("Detect automatically", model.user.payChoice == .automatic ? ledger.cycle.source.map { "Using \($0.name)" } ?? "Nothing regular found yet" : "", .automatic)
                ForEach(options, id: \.payerKey) { s in
                    let last = s.paydays.last!
                    choice(s.name, [s.cadence?.title ?? "Not regular", "last \(Money.text(last.amount, whole: true)) on \(last.day.short)"].joined(separator: " · "), .payer(s.payerKey))
                }
            } header: {
                Text("Who pays you")
            } footer: {
                Text("Deposits within three days of each other count as one payday. The payer you pick is filed as income, whatever the bank calls it.")
            }
            Section {
                Toggle("Set the date myself", isOn: Binding(
                    get: { model.user.nextPayday.map { $0 > model.today } ?? false },
                    set: { model.setNextPayday($0 ? max(ledger.cycle.next, model.today.adding(1)) : nil) }))
                if let day = model.user.nextPayday, day > model.today {
                    DatePicker("Next payday", selection: Binding(get: { day.date }, set: { model.setNextPayday(Day(date: $0)) }),
                               in: model.today.adding(1).date..., displayedComponents: .date)
                } else {
                    LabeledContent("Next payday", value: ledger.cycle.next.medium)
                }
            } footer: {
                Text("A date you set is used once. After it passes, Glidepath predicts again.")
            }
            if let source = ledger.cycle.source {
                Section("Recent paydays") {
                    ForEach(source.paydays.suffix(6).reversed(), id: \.day) { p in
                        LabeledContent {
                            Text(Money.text(p.amount)).monospacedDigit()
                        } label: {
                            Text(p.day.medium)
                            if p.deposits > 1 { Text("\(p.deposits) deposits combined") }
                        }
                    }
                }
            }
        }
        .navigationTitle("Payday")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func choice(_ title: String, _ detail: String, _ value: PayChoice) -> some View {
        Button { model.setPay(value) } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                    if !detail.isEmpty { Text(detail).font(.caption).foregroundStyle(.secondary) }
                }
                Spacer()
                if model.user.payChoice == value { Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(Color.accentColor) }
            }
            .contentShape(Rectangle())
        }
        .foregroundStyle(.primary)
        .accessibilityAddTraits(model.user.payChoice == value ? .isSelected : [])
    }
}

struct ConnectionsView: View {
    @Environment(AppModel.self) private var model
    @State private var removing: Connection?

    var body: some View {
        if model.mode == .sample {
            ContentUnavailableView {
                Label("This is sample data", systemImage: "testtube.2")
            } description: {
                Text("Leave sample data to connect real accounts.")
            } actions: {
                Button("Use my accounts") { model.switchTo(.live) }.buttonStyle(.borderedProminent)
            }
            .navigationTitle("Connections")
        } else if model.credentials == nil {
            ServerSetup()
        } else {
            list
        }
    }

    private var list: some View {
        Form {
            Section {
                Button { Task { await model.link(.bank) } } label: { connect("Bank or card", "Checking, savings and credit cards", "building.columns.fill") }
                Button { Task { await model.link(.invest) } } label: { connect("Brokerage or retirement", "Investment accounts, IRAs and 401(k)s", "chart.line.uptrend.xyaxis") }
            } header: {
                Text("Connect")
            } footer: {
                Text(allowance)
            }
            .disabled(model.isLinking)
            ForEach(model.snapshot.connections) { c in
                Section(c.institution) {
                    LabeledContent("Status", value: status(c))
                    if let u = c.updatedAt { LabeledContent("Last updated", value: u.formatted(date: .abbreviated, time: .shortened)) }
                    Button(c.status == .loginRequired ? "Sign in again" : "Refresh sign-in") { Task { await model.link(.repair(c.id)) } }
                    Button("Add or remove accounts here") { Task { await model.link(.chooseAccounts(c.id)) } }
                    Button("Disconnect", role: .destructive) { removing = c }
                }
                .disabled(model.isLinking)
            }
            Section {
                NavigationLink("Server address and key") { ServerSetup() }
                Button("Forget the server on this iPhone", role: .destructive) { model.forgetServer() }
            } footer: {
                Text("Your banks stay connected on the server.")
            }
        }
        .navigationTitle("Connections")
        .navigationBarTitleDisplayMode(.inline)
        .overlay { if model.isLinking { ProgressView().controlSize(.large) } }
        .alert("Something went wrong", isPresented: Binding(get: { model.problem != nil }, set: { if !$0 { model.problem = nil } })) {
            Button("OK") {}
        } message: { Text(model.problem ?? "") }
        .confirmationDialog("Disconnect \(removing?.institution ?? "")?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                            titleVisibility: .visible, presenting: removing) { c in
            Button("Disconnect", role: .destructive) { Task { await model.disconnect(c.id) } }
        } message: { _ in
            Text("Its accounts and transactions are deleted from your server. On Plaid's Trial plan this connection is used up and is not given back. If it only stopped updating, sign in again instead.")
        }
    }

    private var allowance: String {
        guard let used = model.snapshot.connectionsUsed, let limit = model.snapshot.connectionsLimit else {
            return model.snapshot.environment == "sandbox" ? "Plaid Sandbox: test banks only. Sign in as user_good with the password pass_good." : ""
        }
        return "\(used) of \(limit) Plaid connections used, counting any you disconnected. Signing in again or adding accounts at the same bank does not use another."
    }

    private func status(_ c: Connection) -> String {
        switch c.status {
        case .ok: return "Up to date"
        case .loading: return "Loading history"
        case .loginRequired: return "Needs sign-in"
        case .error: return "Could not update"
        }
    }

    private func connect(_ title: String, _ detail: String, _ icon: String) -> some View {
        HStack(spacing: 12) {
            IconBadge(symbol: icon)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundStyle(Color.primary)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

struct ServerSetup: View {
    @Environment(AppModel.self) private var model
    @State private var address = ""
    @State private var key = ""
    @State private var isWorking = false
    @State private var message: String?
    @State private var succeeded = false
    @State private var newKeys: (access: String, encryption: String)?

    var body: some View {
        Form {
            Section {
                TextField("Project address, such as abcd1234.supabase.co", text: $address)
                    .keyboardType(.URL).textContentType(.URL)
                SecureField("Access key", text: $key)
            } header: {
                Text("Your server")
            } footer: {
                Text("The access key is saved in the iPhone Keychain. Your bank logins and Plaid keys never touch this app.")
            }
            .autocorrectionDisabled().textInputAutocapitalization(.never)
            Section {
                Button {
                    isWorking = true
                    message = nil
                    Task {
                        do {
                            try await model.connectServer(address: address, key: key)
                            succeeded = true
                        } catch { message = error.localizedDescription }
                        isWorking = false
                    }
                } label: {
                    HStack { Text("Connect"); if isWorking { Spacer(); ProgressView() } }
                }
                .disabled(address.isEmpty || key.isEmpty || isWorking)
                if let message { Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Color.warning).font(.subheadline) }
                if succeeded { Label("Connected", systemImage: "checkmark.circle.fill") }
            }
            Section {
                if let k = newKeys {
                    copy("APP_ACCESS_KEY", k.access)
                    copy("TOKEN_ENCRYPTION_KEY", k.encryption)
                } else {
                    Button("Create the two server keys") {
                        newKeys = (Keychain.randomKey(), Keychain.randomKey())
                        key = newKeys!.access
                    }
                }
            } header: {
                Text("Setting up for the first time")
            } footer: {
                Text(newKeys == nil
                     ? "Makes the random keys your Supabase function needs."
                     : "Paste both into Supabase as function secrets with these exact names. They are not shown again. The access key is already filled in above.")
            }
        }
        .navigationTitle("Server")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func copy(_ name: String, _ value: String) -> some View {
        Button {
            // Stays on this iPhone and clears itself.
            UIPasteboard.general.setItems([["public.utf8-plain-text": value]], options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(300)])
        } label: {
            LabeledContent(name) { Label("Copy", systemImage: "doc.on.doc") }
        }
    }
}
