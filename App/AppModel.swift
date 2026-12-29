import AuthenticationServices
import Observation
import SwiftUI

enum DataMode: String { case none, sample, live }

enum CategoryScope { case once, always }

@MainActor @Observable
final class AppModel {
    private(set) var mode: DataMode
    private(set) var ledger: Ledger
    private(set) var snapshot = Snapshot()
    private(set) var user = UserData()
    private(set) var isSyncing = false
    private(set) var isLinking = false
    /// Shown as an alert.
    var problem: String?
    /// The last refresh failed; saved data is still on screen.
    private(set) var syncProblem: String?
    private(set) var credentials: ServerCredentials?
    var lockEnabled: Bool { didSet { defaults.set(lockEnabled, forKey: "lock") } }

    private let store: FileStore
    private let defaults: UserDefaults
    private let fixedToday: Day?
    private var waiting: Task<Void, Never>?
    private let web = WebSignIn()

    var today: Day { fixedToday ?? .today }
    private var userFile: String { mode == .sample ? "sample-choices" : "choices" }

    init(store: FileStore = FileStore(), defaults: UserDefaults = .standard, arguments: [String] = ProcessInfo.processInfo.arguments) {
        var store = store
        var defaults = defaults
        // Launch options used by the screenshot tests, so runs are repeatable and leave nothing behind.
        if arguments.contains("-ui-testing") {
            let folder = FileManager.default.temporaryDirectory.appending(path: "ui-testing")
            if !arguments.contains("-keep-data") { try? FileManager.default.removeItem(at: folder) }
            store = FileStore(folder: folder)
            defaults = UserDefaults(suiteName: "ui-testing")!
            if !arguments.contains("-keep-data") { defaults.removePersistentDomain(forName: "ui-testing") }
        }
        if arguments.contains("-sample") { defaults.set(DataMode.sample.rawValue, forKey: "mode") }
        fixedToday = arguments.firstIndex(of: "-today").flatMap { arguments.indices.contains($0 + 1) ? Day(arguments[$0 + 1]) : nil }
        self.store = store
        self.defaults = defaults
        mode = DataMode(rawValue: defaults.string(forKey: "mode") ?? "") ?? .none
        lockEnabled = defaults.bool(forKey: "lock")
        ledger = Ledger(snapshot: Snapshot(), user: UserData(), today: .today)
        credentials = Keychain.load()
        load()
    }

    private func load() {
        switch mode {
        case .none:
            snapshot = Snapshot()
            user = UserData()
        case .sample:
            snapshot = SampleData.snapshot(today: today, now: Date())
            user = store.load(UserData.self, userFile) ?? SampleData.user(today: today, now: Date())
        case .live:
            snapshot = store.load(Snapshot.self, "snapshot") ?? Snapshot()
            user = store.load(UserData.self, userFile) ?? UserData()
        }
        rebuild()
    }

    private func rebuild() { ledger = Ledger(snapshot: snapshot, user: user, today: today) }

    func switchTo(_ new: DataMode) {
        waiting?.cancel()
        syncProblem = nil
        mode = new
        defaults.set(new.rawValue, forKey: "mode")
        load()
        if new == .live { Task { await refresh() } }
    }

    func becameActive() {
        // A new day changes everything that counts from today.
        if ledger.today != today { mode == .sample ? load() : rebuild() }
        let stale = snapshot.fetchedAt.map { Date().timeIntervalSince($0) > 15 * 60 } ?? true
        if mode == .live, stale, !isLinking { Task { await refresh() } }
    }

    // MARK: Choices, saved as soon as they are made

    private func change(_ edit: (inout UserData) -> Void) {
        edit(&user)
        if !store.save(user, userFile) { problem = "Your change could not be saved. The iPhone may be out of space." }
        rebuild()
    }

    func setCategory(_ category: Category, for t: Transaction, scope: CategoryScope) {
        change { u in
            switch scope {
            case .once:
                u.overrides[t.id] = category
            case .always:
                u.rules[UserData.ruleKey(t)] = category
                // The rule should also apply to this one.
                u.overrides[t.id] = nil
                if let p = t.pendingID { u.overrides[p] = nil }
            }
        }
    }

    func removeRule(_ key: String) { change { $0.rules[key] = nil } }
    func setLimit(_ cents: Cents?, for category: Category) { change { $0.limits[category.rawValue] = cents } }
    func setCushion(_ cents: Cents) { change { $0.cushion = max(0, cents) } }
    func setPay(_ choice: PayChoice) { change { $0.payChoice = choice } }
    func setNextPayday(_ day: Day?) { change { $0.nextPayday = day } }
    func hideBill(_ id: String) { change { $0.ignoredBills.insert(id) } }
    func restoreBills() { change { $0.ignoredBills = [] } }

    func togglePaid(_ bill: BillDue) {
        change { u in
            if u.paidBills.remove(bill.id) == nil { u.paidBills.insert(bill.id) }
        }
    }

    func saveManualAccount(id: String?, name: String, kind: AccountKind, balance: Cents) {
        change { u in
            if let i = u.manualAccounts.firstIndex(where: { $0.id == id }) {
                u.manualAccounts[i].name = name
                u.manualAccounts[i].kind = kind
                if u.manualAccounts[i].balance != balance { u.manualAccounts[i].setBalance(balance, on: today, at: Date()) }
            } else {
                var a = ManualAccount(id: "manual-" + UUID().uuidString, name: name, kind: kind, history: [], updatedAt: Date())
                a.setBalance(balance, on: today, at: Date())
                u.manualAccounts.append(a)
            }
        }
    }

    func removeManualAccount(_ id: String) { change { $0.manualAccounts.removeAll { $0.id == id } } }

    // MARK: Server

    func connectServer(address: String, key: String) async throws {
        guard let url = API.functionURL(from: address) else {
            throw APIError(code: "BAD_URL", message: "That address does not look right. It should be like abcd1234.supabase.co.")
        }
        let new = ServerCredentials(url: url, key: key.trimmingCharacters(in: .whitespacesAndNewlines))
        _ = try await API(credentials: new).status()
        guard Keychain.save(new) else { throw APIError(code: "KEYCHAIN", message: "The key could not be saved in the Keychain.") }
        credentials = new
        lockEnabled = true
        if mode != .live { switchTo(.live) } else { await refresh() }
    }

    /// Forgets the server on this phone. Bank connections stay on the server.
    func forgetServer() {
        Keychain.delete()
        credentials = nil
        store.delete("snapshot")
        snapshot = Snapshot()
        rebuild()
    }

    func refresh() async {
        guard mode == .live, let credentials, !isSyncing else { return }
        isSyncing = true
        defer { isSyncing = false }
        do {
            let new = try await API(credentials: credentials).sync(today: today)
            guard mode == .live else { return }
            snapshot = new
            _ = store.save(new, "snapshot")
            syncProblem = nil
            rebuild()
            waitForNewData()
        } catch is CancellationError {
        } catch {
            syncProblem = error.localizedDescription
        }
    }

    /// Right after linking, Plaid needs up to a few minutes to collect transactions.
    private func waitForNewData() {
        guard waiting == nil, snapshot.connections.contains(where: { $0.status == .loading }) else { return }
        waiting = Task {
            defer { waiting = nil }
            for _ in 0..<20 {
                try? await Task.sleep(for: .seconds(9))
                if Task.isCancelled || mode != .live { return }
                await refresh()
                if !snapshot.connections.contains(where: { $0.status == .loading }) { return }
            }
        }
    }

    enum LinkTarget {
        case bank, invest
        case repair(String)
        case chooseAccounts(String)
    }

    func link(_ target: LinkTarget) async {
        guard let credentials, !isLinking else { return }
        isLinking = true
        defer { isLinking = false }
        let api = API(credentials: credentials)
        do {
            let link: API.Link
            switch target {
            case .bank: link = try await api.startLink(kind: "bank")
            case .invest: link = try await api.startLink(kind: "invest")
            case .repair(let id): link = try await api.startRepair(connectionID: id, chooseAccounts: false)
            case .chooseAccounts(let id): link = try await api.startRepair(connectionID: id, chooseAccounts: true)
            }
            let returned = try await web.open(link.url)
            // Plaid opens the return address whether the user finished or gave up, and the
            // user may finish and then close the sheet. Only the server knows which it was.
            var result = try await api.finishLink(link.session_id)
            for _ in 0..<(returned ? 8 : 2) where result.status == "pending" {
                try await Task.sleep(for: .seconds(1.5))
                result = try await api.finishLink(link.session_id)
            }
            if result.status == "cancelled", let message = result.message { problem = message }
            if result.status == "pending", returned {
                problem = "Plaid is still finishing. The connection will appear the next time you refresh."
            }
            await refresh()
        } catch {
            problem = error.localizedDescription
        }
    }

    func disconnect(_ id: String) async {
        guard let credentials else { return }
        do {
            try await API(credentials: credentials).disconnect(id)
            snapshot.connections.removeAll { $0.id == id }
            snapshot.accounts.removeAll { $0.connectionID == id }
            let left = Set(snapshot.accounts.map(\.id))
            snapshot.transactions.removeAll { !left.contains($0.accountID) }
            _ = store.save(snapshot, "snapshot")
            rebuild()
        } catch {
            problem = error.localizedDescription
        }
    }
}

/// Plaid's hosted sign-in page in the system's secure browser sheet.
@MainActor
final class WebSignIn: NSObject, ASWebAuthenticationPresentationContextProviding {
    private var session: ASWebAuthenticationSession?

    /// True if Plaid sent the user back, false if they closed the sheet.
    func open(_ url: URL) async throws -> Bool {
        defer { session = nil }
        return try await withCheckedThrowingContinuation { done in
            let s = ASWebAuthenticationSession(url: url, callbackURLScheme: "glidepath") { callback, error in
                if callback != nil {
                    done.resume(returning: true)
                } else if (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin {
                    done.resume(returning: false)
                } else {
                    done.resume(throwing: APIError(code: "WEB", message: "The sign-in page could not be opened."))
                }
            }
            s.presentationContextProvider = self
            session = s
            if !s.start() { /* The completion handler reports the failure. */ }
        }
    }

    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                .first { $0.activationState == .foregroundActive } ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
            return scene?.windows.first { $0.isKeyWindow } ?? ASPresentationAnchor()
        }
    }
}
