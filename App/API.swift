import Foundation

struct APIError: LocalizedError, Equatable {
    var code: String
    var message: String
    var errorDescription: String? { message }
}

/// Talks to the Edge Function. It holds the server's access key and never sees a Plaid token.
struct API {
    var credentials: ServerCredentials
    var session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 90
        c.urlCache = nil
        return URLSession(configuration: c)
    }()

    /// Accepts "abc.supabase.co", the project address or the full function address.
    static func functionURL(from text: String) -> URL? {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { return nil }
        if !s.contains("://") { s = s.contains(".") ? "https://" + s : "https://\(s).supabase.co" }
        while s.hasSuffix("/") { s.removeLast() }
        guard let url = URL(string: s), url.scheme == "https", let host = url.host(), host.contains(".") else { return nil }
        if url.path().isEmpty { return url.appending(path: "functions/v1/finance-api") }
        return url
    }

    struct Status: Decodable { var environment: String }
    struct Link: Decodable { var session_id: String; var url: URL }
    private struct Failure: Decodable {
        struct Detail: Decodable { var code: String; var message: String }
        var error: Detail
    }
    struct LinkResult: Decodable { var status: String; var message: String? }

    func status() async throws -> Status { try await post("status") }
    func startLink(kind: String) async throws -> Link { try await post("link/start", ["kind": kind]) }
    func startRepair(connectionID: String, chooseAccounts: Bool) async throws -> Link {
        try await post("link/start", ["item_id": connectionID, "choose_accounts": chooseAccounts])
    }
    func finishLink(_ id: String) async throws -> LinkResult { try await post("link/finish", ["session_id": id]) }
    func sync(today: Day) async throws -> Snapshot {
        let dto: SnapshotDTO = try await post("sync", ["today": today.iso])
        return dto.snapshot(at: Date())
    }
    func disconnect(_ id: String) async throws {
        struct Done: Decodable { var status: String }
        let _: Done = try await post("disconnect", ["item_id": id])
    }

    private func post<T: Decodable>(_ path: String, _ body: [String: Any] = [:]) async throws -> T {
        var request = URLRequest(url: credentials.url.appending(path: path))
        request.httpMethod = "POST"
        request.setValue("Bearer " + credentials.key, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let data: Data, response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw APIError(code: "OFFLINE", message: "Could not reach your server. Check your connection and the server address.")
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            if let f = try? JSONDecoder().decode(Failure.self, from: data) {
                throw APIError(code: f.error.code, message: f.error.message)
            }
            throw APIError(code: "HTTP_\(status)", message: status == 404
                ? "The server answered, but finance-api was not found there." : "The server returned an error (\(status)).")
        }
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw APIError(code: "BAD_REPLY", message: "The server sent something this version of the app cannot read.")
        }
    }
}

/// The server's JSON. Amounts are already whole cents with money in as positive.
struct SnapshotDTO: Decodable {
    struct ConnectionDTO: Decodable {
        var id: String, institution: String, kind: String, status: String
        var error_code: String?, last_updated: String?, consent_expires_at: String?
    }
    struct AccountDTO: Decodable {
        var id: String, item_id: String, institution: String, name: String, type: String
        var mask: String?, subtype: String?, updated_at: String?
        var balance: Double, available: Double?, credit_limit: Double?
    }
    struct TransactionDTO: Decodable {
        var id: String, account_id: String, day: Day, amount: Double, name: String, pending: Bool
        var merchant: String?, primary: String?, detailed: String?, pending_id: String?
    }
    struct HistoryDTO: Decodable { var account_id: String, day: Day, balance: Double }

    var environment: String
    var connections: [ConnectionDTO]
    var accounts: [AccountDTO]
    var transactions: [TransactionDTO]
    var history: [HistoryDTO]
    var connections_used: Int
    var connections_limit: Int?

    static func date(_ text: String?) -> Date? {
        guard let text else { return nil }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: text) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: text)
    }

    func snapshot(at now: Date) -> Snapshot {
        let cents = { (d: Double) in Cents(d.rounded()) }
        return Snapshot(
            connections: connections.map {
                Connection(id: $0.id, institution: $0.institution, kind: $0.kind, status: ConnectionStatus(rawValue: $0.status) ?? .error,
                           message: $0.error_code, updatedAt: Self.date($0.last_updated), consentExpiresAt: Self.date($0.consent_expires_at))
            },
            accounts: accounts.map {
                Account(id: $0.id, name: $0.name, institution: $0.institution, mask: $0.mask,
                        kind: AccountKind(plaidType: $0.type, subtype: $0.subtype), balance: cents($0.balance),
                        available: $0.available.map(cents), creditLimit: $0.credit_limit.map(cents),
                        connectionID: $0.item_id, updatedAt: Self.date($0.updated_at))
            },
            transactions: transactions.map {
                Transaction(id: $0.id, accountID: $0.account_id, day: $0.day, amount: cents($0.amount), name: $0.name,
                            merchant: $0.merchant, primary: $0.primary, detailed: $0.detailed, pending: $0.pending, pendingID: $0.pending_id)
            },
            history: Dictionary(grouping: history, by: \.account_id).mapValues { points in
                points.map { BalancePoint(day: $0.day, balance: cents($0.balance)) }.sorted { $0.day < $1.day }
            },
            fetchedAt: now, environment: environment, connectionsUsed: connections_used, connectionsLimit: connections_limit)
    }
}
