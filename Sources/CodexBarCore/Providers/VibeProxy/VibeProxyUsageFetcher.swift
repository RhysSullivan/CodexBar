import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum VibeProxyUsageError: LocalizedError, Sendable {
    case missingBaseURL
    case invalidURL
    case noPooledAccounts(UsageProvider)
    case apiError(String)
    case parseFailed(String)

    public var errorDescription: String? {
        switch self {
        case .missingBaseURL:
            "Missing VibeProxy base URL. Set enterpriseHost in ~/.codexbar/config.json or VIBEPROXY_BASE_URL."
        case .invalidURL:
            "VibeProxy URL is invalid."
        case let .noPooledAccounts(provider):
            "VibeProxy returned no pooled \(provider.rawValue) accounts."
        case let .apiError(message):
            "VibeProxy API error: \(message)"
        case let .parseFailed(message):
            "VibeProxy parse error: \(message)"
        }
    }
}

public struct VibeProxyUsageSnapshot: Codable, Sendable, Equatable {
    public let accounts: [Account]
    public let updatedAt: Date

    public struct Account: Codable, Sendable, Equatable {
        public enum Provider: String, Codable, Sendable {
            case claude
            case codex
        }

        public let provider: Provider
        public let email: String
        public let tier: String?
        public let ok: Bool
        public let stale: Bool
        public let fetchedAt: Date?
        public let lastError: String?
        public let fiveHourUtil: Double?
        public let fiveHourResetsAt: Date?
        public let sevenDayUtil: Double?
        public let sevenDayResetsAt: Date?
        public let scoped: [ScopedLimit]

        /// Scoped-only accounts still surface meaningful per-scope extra windows.
        public var hasUsageData: Bool {
            self.fiveHourUtil != nil || self.sevenDayUtil != nil || !self.scoped.isEmpty
        }
    }

    public struct ScopedLimit: Codable, Sendable, Equatable {
        public let name: String
        public let percent: Double
        public let resetsAt: Date?
    }

    public func toUsageSnapshot(
        for provider: Account.Provider,
        providerID: UsageProvider,
        loginMethod: String = "vibeproxy") -> UsageSnapshot
    {
        let providerAccounts = self.accounts.filter { $0.provider == provider }
        let usableAccounts = providerAccounts.filter { $0.ok && $0.hasUsageData }
        let primaryAccount = Self.minimumAccount(usableAccounts, value: \.fiveHourUtil)
        let secondaryAccount = Self.minimumAccount(usableAccounts, value: \.sevenDayUtil)
        let unavailableCount = providerAccounts.count(where: { !$0.ok })
        let staleCount = providerAccounts.count(where: \.stale)

        // The proxy fails over across pooled accounts, so the lowest utilization is the effective
        // provider headroom users experience. Hotter per-account pressure remains visible in extra windows.
        let primary = primaryAccount.flatMap { account in
            account.fiveHourUtil.map {
                RateWindow(
                    usedPercent: Self.clampedPercent($0),
                    windowMinutes: 5 * 60,
                    resetsAt: account.fiveHourResetsAt,
                    resetDescription: nil)
            }
        }
        let secondary = secondaryAccount.flatMap { account in
            account.sevenDayUtil.map {
                RateWindow(
                    usedPercent: Self.clampedPercent($0),
                    windowMinutes: 7 * 24 * 60,
                    resetsAt: account.sevenDayResetsAt,
                    resetDescription: nil)
            }
        }

        return UsageSnapshot(
            primary: primary,
            secondary: secondary,
            tertiary: nil,
            extraRateWindows: Self.extraRateWindows(from: usableAccounts),
            updatedAt: self.updatedAt,
            identity: ProviderIdentitySnapshot(
                providerID: providerID,
                accountEmail: Self.accountSummary(count: providerAccounts.count),
                accountOrganization: Self.organizationSummary(
                    unavailableCount: unavailableCount,
                    staleCount: staleCount),
                loginMethod: loginMethod),
            dataConfidence: Self.dataConfidence(
                usableCount: usableAccounts.count,
                unavailableCount: unavailableCount,
                staleCount: staleCount))
    }

    private static func minimumAccount(
        _ accounts: [Account],
        value: (Account) -> Double?) -> Account?
    {
        accounts
            .filter { value($0) != nil }
            .min { lhs, rhs in
                let lhsValue = value(lhs) ?? .infinity
                let rhsValue = value(rhs) ?? .infinity
                if lhsValue != rhsValue { return lhsValue < rhsValue }
                if lhs.provider.rawValue != rhs.provider.rawValue {
                    return lhs.provider.rawValue < rhs.provider.rawValue
                }
                return lhs.email < rhs.email
            }
    }

    private static func extraRateWindows(from accounts: [Account]) -> [NamedRateWindow]? {
        let windows = accounts.sorted(by: Self.accountSort).flatMap { account in
            self.windows(for: account)
        }
        return windows.isEmpty ? nil : windows
    }

    private static func windows(for account: Account) -> [NamedRateWindow] {
        var windows: [NamedRateWindow] = []
        if let util = account.fiveHourUtil {
            windows.append(NamedRateWindow(
                id: self.windowID(account: account, suffix: "5h"),
                title: "\(account.email) 5h",
                window: RateWindow(
                    usedPercent: self.clampedPercent(util),
                    windowMinutes: 5 * 60,
                    resetsAt: account.fiveHourResetsAt,
                    resetDescription: self.accountDescription(account))))
        }
        if let util = account.sevenDayUtil {
            windows.append(NamedRateWindow(
                id: self.windowID(account: account, suffix: "7d"),
                title: "\(account.email) 7d",
                window: RateWindow(
                    usedPercent: self.clampedPercent(util),
                    windowMinutes: 7 * 24 * 60,
                    resetsAt: account.sevenDayResetsAt,
                    resetDescription: self.accountDescription(account))))
        }
        for scoped in account.scoped {
            windows.append(NamedRateWindow(
                id: self.windowID(account: account, suffix: "scoped-\(scoped.name)"),
                title: "\(account.email) · \(scoped.name)",
                window: RateWindow(
                    usedPercent: self.clampedPercent(scoped.percent),
                    windowMinutes: nil,
                    resetsAt: scoped.resetsAt,
                    resetDescription: self.accountDescription(account))))
        }
        return windows
    }

    private static func accountSummary(count: Int) -> String {
        count == 1 ? "1 account pooled" : "\(count) accounts pooled"
    }

    private static func organizationSummary(unavailableCount: Int, staleCount: Int) -> String? {
        var pieces: [String] = []
        if unavailableCount > 0 {
            pieces.append("\(unavailableCount) unavailable")
        }
        if staleCount > 0 {
            pieces.append("\(staleCount) stale")
        }
        return pieces.isEmpty ? nil : pieces.joined(separator: " · ")
    }

    private static func dataConfidence(
        usableCount: Int,
        unavailableCount: Int,
        staleCount: Int) -> UsageDataConfidence
    {
        if usableCount == 0 { return .unknown }
        if unavailableCount > 0 || staleCount > 0 { return .estimated }
        return .exact
    }

    private static func accountDescription(_ account: Account) -> String? {
        var pieces: [String] = []
        if let tier = account.tier, !tier.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            pieces.append(tier)
        }
        if account.stale {
            pieces.append("stale")
        }
        return pieces.isEmpty ? nil : pieces.joined(separator: " · ")
    }

    private static func accountSort(_ lhs: Account, _ rhs: Account) -> Bool {
        if lhs.provider.rawValue != rhs.provider.rawValue { return lhs.provider.rawValue < rhs.provider.rawValue }
        return lhs.email < rhs.email
    }

    private static func windowID(account: Account, suffix: String) -> String {
        let raw = "vibeproxy-\(account.provider.rawValue)-\(account.email)-\(suffix)"
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        return raw
            .lowercased()
            .unicodeScalars
            .map { allowed.contains($0) ? Character($0) : "-" }
            .reduce(into: "") { $0.append($1) }
    }

    private static func clampedPercent(_ value: Double) -> Double {
        min(100, max(0, value))
    }
}

private struct VibeProxyPoolUsageResponse: Decodable {
    private enum CodingKeys: String, CodingKey {
        case now
        case accounts
    }

    struct Account: Decodable {
        let provider: VibeProxyUsageSnapshot.Account.Provider
        let email: String?
        let tier: String?
        let ok: Bool
        let stale: Bool
        let fetchedAt: Date?
        let lastError: String?
        let fiveHourUtil: Double?
        let fiveHourResetsAt: Date?
        let sevenDayUtil: Double?
        let sevenDayResetsAt: Date?
        let scoped: [VibeProxyUsageSnapshot.ScopedLimit]

        private enum CodingKeys: String, CodingKey {
            case provider
            case email
            case tier
            case ok
            case stale
            case fetchedAt
            case lastError
            case error
            case fiveHourUtil
            case fiveHourResetsAt
            case sevenDayUtil
            case sevenDayResetsAt
            case scoped
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.provider = (try? container.decodeIfPresent(
                VibeProxyUsageSnapshot.Account.Provider.self,
                forKey: .provider)) ?? .claude
            self.email = try container.decodeIfPresent(String.self, forKey: .email)
            self.tier = try container.decodeIfPresent(String.self, forKey: .tier)
            self.stale = try container.decodeIfPresent(Bool.self, forKey: .stale) ?? false
            self.fetchedAt = try container.decodeIfPresent(Date.self, forKey: .fetchedAt)
            self.lastError = try container.decodeIfPresent(String.self, forKey: .lastError) ??
                container.decodeIfPresent(String.self, forKey: .error)
            self.fiveHourUtil = try container.decodeIfPresent(Double.self, forKey: .fiveHourUtil)
            self.fiveHourResetsAt = try container.decodeIfPresent(Date.self, forKey: .fiveHourResetsAt)
            self.sevenDayUtil = try container.decodeIfPresent(Double.self, forKey: .sevenDayUtil)
            self.sevenDayResetsAt = try container.decodeIfPresent(Date.self, forKey: .sevenDayResetsAt)
            self.scoped = try container.decodeIfPresent(
                [VibeProxyUsageSnapshot.ScopedLimit].self,
                forKey: .scoped) ?? []
            self.ok = try container.decodeIfPresent(Bool.self, forKey: .ok) ??
                (self.fiveHourUtil != nil || self.sevenDayUtil != nil || !self.scoped.isEmpty)
        }
    }

    let now: Date?
    let accounts: [Account]

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.now = try container.decodeIfPresent(Date.self, forKey: .now)
        self.accounts = try container.decode([FailableAccount].self, forKey: .accounts).compactMap(\.value)
    }

    private struct FailableAccount: Decodable {
        let value: Account?

        init(from decoder: Decoder) throws {
            self.value = try? Account(from: decoder)
        }
    }
}

public struct VibeProxyUsageFetcher: Sendable {
    public init() {}

    public static func fetchUsage(
        apiKey: String?,
        baseURL: URL,
        transport: any ProviderHTTPTransport = ProviderHTTPClient.shared,
        updatedAt: Date = Date()) async throws -> VibeProxyUsageSnapshot
    {
        let request = self.request(
            url: self.poolUsageURL(baseURL: baseURL),
            apiKey: VibeProxySettingsReader.cleaned(apiKey))
        let response = try await transport.response(for: request)
        guard (200..<300).contains(response.statusCode) else {
            throw VibeProxyUsageError.apiError("HTTP \(response.statusCode): \(Self.responseSummary(response.data))")
        }
        return try self.parseSnapshot(data: response.data, fallbackUpdatedAt: updatedAt)
    }

    public static func _parseSnapshotForTesting(
        _ data: Data,
        updatedAt: Date = Date()) throws -> VibeProxyUsageSnapshot
    {
        try self.parseSnapshot(data: data, fallbackUpdatedAt: updatedAt)
    }

    public static func _poolUsageURLForTesting(baseURL: URL) -> URL {
        self.poolUsageURL(baseURL: baseURL)
    }

    private static func request(url: URL, apiKey: String?) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let apiKey {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        return request
    }

    private static func poolUsageURL(baseURL: URL) -> URL {
        self.managementBaseURL(baseURL)
            .appendingPathComponent("pool")
            .appendingPathComponent("usage")
    }

    private static func managementBaseURL(_ baseURL: URL) -> URL {
        let path = baseURL.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard path.split(separator: "/").last == "v1" else { return baseURL }

        var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)
        let parts = path.split(separator: "/").dropLast()
        components?.path = parts.isEmpty ? "" : "/" + parts.joined(separator: "/")
        return components?.url ?? baseURL
    }

    private static func parseSnapshot(data: Data, fallbackUpdatedAt: Date) throws -> VibeProxyUsageSnapshot {
        do {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .custom(Self.decodeDate)
            let decoded = try decoder.decode(VibeProxyPoolUsageResponse.self, from: data)
            return VibeProxyUsageSnapshot(
                accounts: decoded.accounts.map { account in
                    VibeProxyUsageSnapshot.Account(
                        provider: account.provider,
                        email: self.nonEmpty(account.email) ?? "unknown",
                        tier: self.nonEmpty(account.tier),
                        ok: account.ok,
                        stale: account.stale,
                        fetchedAt: account.fetchedAt,
                        lastError: self.nonEmpty(account.lastError),
                        fiveHourUtil: account.fiveHourUtil,
                        fiveHourResetsAt: account.fiveHourResetsAt,
                        sevenDayUtil: account.sevenDayUtil,
                        sevenDayResetsAt: account.sevenDayResetsAt,
                        scoped: account.scoped)
                },
                updatedAt: decoded.now ?? fallbackUpdatedAt)
        } catch let error as VibeProxyUsageError {
            throw error
        } catch {
            throw VibeProxyUsageError.parseFailed(error.localizedDescription)
        }
    }

    private static func decodeDate(from decoder: Decoder) throws -> Date {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        if let date = self.parseDate(raw) { return date }
        throw DecodingError.dataCorruptedError(
            in: container,
            debugDescription: "Invalid ISO 8601 date: \(raw)")
    }

    private static func parseDate(_ raw: String?) -> Date? {
        guard let raw else { return nil }
        if let date = self.iso8601DateFormatter(fractionalSeconds: true).date(from: raw) {
            return date
        }
        return self.iso8601DateFormatter(fractionalSeconds: false).date(from: raw)
    }

    private static func iso8601DateFormatter(fractionalSeconds: Bool) -> ISO8601DateFormatter {
        let formatter = ISO8601DateFormatter()
        if fractionalSeconds {
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        }
        return formatter
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    private static func responseSummary(_ data: Data) -> String {
        String(bytes: data.prefix(500), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            ?? ""
    }
}

struct VibeProxyPoolFetchStrategy: ProviderFetchStrategy {
    let id: String
    let kind: ProviderFetchKind = .apiToken
    private let poolProvider: VibeProxyUsageSnapshot.Account.Provider
    private let usageProvider: UsageProvider
    private let usageFetcher: @Sendable (String?, URL) async throws -> VibeProxyUsageSnapshot

    init(
        id: String,
        poolProvider: VibeProxyUsageSnapshot.Account.Provider,
        usageProvider: UsageProvider,
        usageFetcher: @escaping @Sendable (String?, URL) async throws -> VibeProxyUsageSnapshot = Self
            .defaultFetchUsage)
    {
        self.id = id
        self.poolProvider = poolProvider
        self.usageProvider = usageProvider
        self.usageFetcher = usageFetcher
    }

    private static func defaultFetchUsage(apiKey: String?, baseURL: URL) async throws -> VibeProxyUsageSnapshot {
        try await VibeProxyUsageFetcher.fetchUsage(apiKey: apiKey, baseURL: baseURL)
    }

    func isAvailable(_ context: ProviderFetchContext) async -> Bool {
        VibeProxySettingsReader.baseURL(environment: context.env) != nil
    }

    func fetch(_ context: ProviderFetchContext) async throws -> ProviderFetchResult {
        guard let baseURL = VibeProxySettingsReader.baseURL(environment: context.env) else {
            throw VibeProxyUsageError.missingBaseURL
        }
        let snapshot = try await self.usageFetcher(
            ProviderTokenResolver.vibeProxyToken(environment: context.env),
            baseURL)
        guard snapshot.accounts.contains(where: { $0.provider == self.poolProvider }) else {
            throw VibeProxyUsageError.noPooledAccounts(self.usageProvider)
        }
        return self.makeResult(
            usage: snapshot.toUsageSnapshot(
                for: self.poolProvider,
                providerID: self.usageProvider,
                loginMethod: "vibeproxy"),
            sourceLabel: "vibeproxy")
    }

    func shouldFallback(on error: Error, context: ProviderFetchContext) -> Bool {
        context.sourceMode == .auto && !(error is CancellationError)
    }
}
