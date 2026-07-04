import Foundation
import Testing
@testable import CodexBarCore

private struct VibeProxyStubClaudeFetcher: ClaudeUsageFetching {
    func loadLatestUsage(model _: String) async throws -> ClaudeUsageSnapshot {
        throw ClaudeUsageError.parseFailed("stub")
    }

    func debugRawProbe(model _: String) async -> String {
        "stub"
    }

    func detectVersion() -> String? {
        nil
    }
}

struct VibeProxyUsageFetcherTests {
    @Test
    func `parses mixed pool and maps claude accounts only`() throws {
        let parsed = try Self.parse(Self.mixedPoolJSON)
        let snapshot = parsed.toUsageSnapshot(for: .claude, providerID: .claude)

        #expect(parsed.accounts.count == 3)
        #expect(snapshot.identity?.providerID == .claude)
        #expect(snapshot.identity?.accountEmail == "2 accounts pooled")
        #expect(snapshot.identity?.accountOrganization == nil)
        #expect(snapshot.identity?.loginMethod == "vibeproxy")
        #expect(snapshot.dataConfidence == .exact)

        let primary = try #require(snapshot.primary)
        #expect(primary.usedPercent == 30)
        #expect(primary.windowMinutes == 300)
        #expect(primary.resetsAt == Self.date("2026-07-04T23:49:59Z"))

        let secondary = try #require(snapshot.secondary)
        #expect(secondary.usedPercent == 10)
        #expect(secondary.windowMinutes == 7 * 24 * 60)
        #expect(secondary.resetsAt == Self.date("2026-07-08T00:00:00Z"))

        let extra = try #require(snapshot.extraRateWindows)
        #expect(extra.count == 5)
        #expect(Set(extra.map(\.title)) == Set([
            "me@rhys.dev 5h",
            "me@rhys.dev 7d",
            "rhys@answeroverflow.com 5h",
            "rhys@answeroverflow.com 7d",
            "rhys@answeroverflow.com · Fable",
        ]))
    }

    @Test
    func `parses mixed pool and maps codex accounts only`() throws {
        let parsed = try Self.parse(Self.mixedPoolJSON)
        let snapshot = parsed.toUsageSnapshot(for: .codex, providerID: .codex)

        #expect(snapshot.identity?.providerID == .codex)
        #expect(snapshot.identity?.accountEmail == "1 account pooled")
        #expect(snapshot.identity?.accountOrganization == nil)
        #expect(snapshot.identity?.loginMethod == "vibeproxy")
        #expect(snapshot.dataConfidence == .exact)

        #expect(snapshot.primary?.usedPercent == 12)
        #expect(snapshot.primary?.resetsAt == Self.date("2026-07-05T01:10:00Z"))
        #expect(snapshot.secondary?.usedPercent == 40)
        #expect(snapshot.secondary?.resetsAt == Self.date("2026-07-09T14:00:00Z"))
        #expect(snapshot.extraRateWindows?.map(\.title) == [
            "rhys@rhyssullivan.com 5h",
            "rhys@rhyssullivan.com 7d",
        ])
    }

    @Test
    func `legacy response defaults provider and stale fields to claude`() throws {
        let json = """
        {
          "now": "2026-07-04T20:34:07Z",
          "accounts": [
            {
              "email": "legacy-failed@example.com",
              "ok": false,
              "error": "http 429",
              "fiveHourUtil": null,
              "sevenDayUtil": null
            },
            {
              "email": "legacy-ok@example.com",
              "tier": "default_claude_pro",
              "ok": true,
              "fiveHourUtil": 51,
              "fiveHourResetsAt": "2026-07-04T23:49:59Z",
              "sevenDayUtil": 33,
              "sevenDayResetsAt": "2026-07-11T08:59:59Z",
              "scoped": []
            }
          ]
        }
        """

        let parsed = try Self.parse(json)

        #expect(parsed.accounts[0].provider == .claude)
        #expect(parsed.accounts[0].stale == false)
        #expect(parsed.accounts[0].lastError == "http 429")
        #expect(parsed.accounts[1].provider == .claude)
        #expect(parsed.accounts[1].stale == false)

        let claude = parsed.toUsageSnapshot(for: .claude, providerID: .claude)
        #expect(claude.primary?.usedPercent == 51)
        #expect(claude.identity?.accountEmail == "2 accounts pooled")
        #expect(claude.identity?.accountOrganization == "1 unavailable")
        #expect(claude.dataConfidence == .estimated)

        let codex = parsed.toUsageSnapshot(for: .codex, providerID: .codex)
        #expect(codex.primary == nil)
        #expect(codex.identity?.accountEmail == "0 accounts pooled")
        #expect(codex.dataConfidence == .unknown)
    }

    @Test
    func `malformed account entries are dropped without losing good accounts`() throws {
        let json = """
        {
          "now": "2026-07-04T20:34:07Z",
          "accounts": [
            {
              "provider": "claude",
              "email": "good-claude@example.com",
              "ok": true,
              "fiveHourUtil": 35,
              "fiveHourResetsAt": "2026-07-05T00:00:00Z",
              "sevenDayUtil": 20,
              "sevenDayResetsAt": "2026-07-11T00:00:00Z",
              "scoped": []
            },
            {
              "provider": "codex",
              "email": 123,
              "ok": true,
              "fiveHourUtil": "high",
              "sevenDayUtil": 50,
              "scoped": []
            },
            {
              "provider": "codex",
              "email": "good-codex@example.com",
              "ok": true,
              "fiveHourUtil": 12,
              "fiveHourResetsAt": "2026-07-05T01:10:00Z",
              "sevenDayUtil": 40,
              "sevenDayResetsAt": "2026-07-09T14:00:00Z",
              "scoped": []
            }
          ]
        }
        """

        let parsed = try Self.parse(json)
        let claude = parsed.toUsageSnapshot(for: .claude, providerID: .claude)
        let codex = parsed.toUsageSnapshot(for: .codex, providerID: .codex)

        #expect(parsed.accounts.map(\.email) == ["good-claude@example.com", "good-codex@example.com"])
        #expect(claude.primary?.usedPercent == 35)
        #expect(codex.primary?.usedPercent == 12)
    }

    @Test
    func `all failed accounts produce per provider unavailable snapshots`() throws {
        let json = """
        {
          "now": "2026-07-04T20:34:07Z",
          "accounts": [
            {
              "provider": "claude",
              "email": "one@example.com",
              "ok": false,
              "lastError": "http 429",
              "fiveHourUtil": null,
              "sevenDayUtil": null
            },
            {
              "provider": "codex",
              "email": "two@example.com",
              "ok": false,
              "lastError": "auth failed",
              "fiveHourUtil": null,
              "sevenDayUtil": null
            }
          ]
        }
        """

        let parsed = try Self.parse(json)
        for (provider, providerID) in [
            (VibeProxyUsageSnapshot.Account.Provider.claude, UsageProvider.claude),
            (.codex, .codex),
        ] {
            let snapshot = parsed.toUsageSnapshot(for: provider, providerID: providerID)
            #expect(snapshot.primary == nil)
            #expect(snapshot.secondary == nil)
            #expect(snapshot.extraRateWindows == nil)
            #expect(snapshot.identity?.accountEmail == "1 account pooled")
            #expect(snapshot.identity?.accountOrganization == "1 unavailable")
            #expect(snapshot.dataConfidence == .unknown)
        }
    }

    @Test
    func `failed account with usage data is counted unavailable and contributes no windows`() throws {
        let json = """
        {
          "now": "2026-07-04T20:34:07Z",
          "accounts": [
            {
              "provider": "claude",
              "email": "failed-with-cache@example.com",
              "ok": false,
              "lastError": "refresh failed",
              "fiveHourUtil": 5,
              "fiveHourResetsAt": "2026-07-05T00:00:00Z",
              "sevenDayUtil": 7,
              "sevenDayResetsAt": "2026-07-11T00:00:00Z",
              "scoped": [
                {
                  "name": "Fable",
                  "percent": 9,
                  "resetsAt": "2026-07-11T00:00:00Z"
                }
              ]
            },
            {
              "provider": "codex",
              "email": "ok@example.com",
              "ok": true,
              "fiveHourUtil": 42,
              "sevenDayUtil": 44,
              "scoped": []
            }
          ]
        }
        """

        let parsed = try Self.parse(json)
        let claude = parsed.toUsageSnapshot(for: .claude, providerID: .claude)
        let codex = parsed.toUsageSnapshot(for: .codex, providerID: .codex)

        #expect(claude.primary == nil)
        #expect(claude.secondary == nil)
        #expect(claude.extraRateWindows == nil)
        #expect(claude.identity?.accountEmail == "1 account pooled")
        #expect(claude.identity?.accountOrganization == "1 unavailable")
        #expect(claude.dataConfidence == .unknown)
        #expect(codex.extraRateWindows?.map(\.title) == ["ok@example.com 5h", "ok@example.com 7d"])
    }

    @Test
    func `stale accounts remain usable and marked estimated`() throws {
        let json = """
        {
          "now": "2026-07-04T20:34:07Z",
          "accounts": [
            {
              "provider": "claude",
              "email": "stale@example.com",
              "tier": "default_claude_max_20x",
              "ok": true,
              "stale": true,
              "fetchedAt": "2026-07-04T19:31:00Z",
              "lastError": "refresh failed",
              "fiveHourUtil": 70,
              "fiveHourResetsAt": "2026-07-04T23:49:59Z",
              "sevenDayUtil": 80,
              "sevenDayResetsAt": "2026-07-11T08:59:59Z",
              "scoped": []
            }
          ]
        }
        """

        let parsed = try Self.parse(json)
        let snapshot = parsed.toUsageSnapshot(for: .claude, providerID: .claude)

        #expect(snapshot.primary?.usedPercent == 70)
        #expect(snapshot.secondary?.usedPercent == 80)
        #expect(snapshot.identity?.accountOrganization == "1 stale")
        #expect(snapshot.dataConfidence == .estimated)
        #expect(snapshot.extraRateWindows?.first?.window.resetDescription == "default_claude_max_20x · stale")
    }

    @Test
    func `scoped limits become named extra windows`() throws {
        let json = """
        {
          "accounts": [
            {
              "provider": "claude",
              "email": "scope@example.com",
              "ok": true,
              "stale": false,
              "fiveHourUtil": 20,
              "sevenDayUtil": 30,
              "scoped": [
                {
                  "name": "Fable",
                  "percent": 45,
                  "resetsAt": "2026-07-11T08:59:59Z"
                },
                {
                  "name": "Routines",
                  "percent": 18,
                  "resetsAt": "2026-07-05T08:59:59Z"
                }
              ]
            }
          ]
        }
        """

        let parsed = try VibeProxyUsageFetcher._parseSnapshotForTesting(
            Data(json.utf8),
            updatedAt: Date(timeIntervalSince1970: 123))
        let snapshot = parsed.toUsageSnapshot(for: .claude, providerID: .claude)
        let extra = try #require(snapshot.extraRateWindows)

        let fable = try #require(extra.first { $0.title == "scope@example.com · Fable" })
        #expect(fable.window.usedPercent == 45)
        #expect(fable.window.resetsAt == Self.date("2026-07-11T08:59:59Z"))
        let routines = try #require(extra.first { $0.title == "scope@example.com · Routines" })
        #expect(routines.window.usedPercent == 18)
        #expect(parsed.updatedAt == Date(timeIntervalSince1970: 123))
    }

    @Test
    func `scoped only account is usable through extra windows`() throws {
        let json = """
        {
          "accounts": [
            {
              "provider": "claude",
              "email": "scope-only@example.com",
              "ok": true,
              "fiveHourUtil": null,
              "sevenDayUtil": null,
              "scoped": [
                {
                  "name": "Fable",
                  "percent": 45,
                  "resetsAt": "2026-07-11T08:59:59Z"
                }
              ]
            }
          ]
        }
        """

        let parsed = try Self.parse(json)
        let snapshot = parsed.toUsageSnapshot(for: .claude, providerID: .claude)
        let extra = try #require(snapshot.extraRateWindows)

        #expect(snapshot.primary == nil)
        #expect(snapshot.secondary == nil)
        #expect(snapshot.identity?.accountOrganization == nil)
        #expect(snapshot.dataConfidence == .exact)
        #expect(extra.map(\.title) == ["scope-only@example.com · Fable"])
    }

    @Test
    func `pool usage url accepts root trailing slash and v1 base urls`() throws {
        #expect(
            try VibeProxyUsageFetcher
                ._poolUsageURLForTesting(baseURL: #require(URL(string: "https://proxy.example.com")))
                .absoluteString == "https://proxy.example.com/pool/usage")
        #expect(
            try VibeProxyUsageFetcher
                ._poolUsageURLForTesting(baseURL: #require(URL(string: "https://proxy.example.com/")))
                .absoluteString == "https://proxy.example.com/pool/usage")
        #expect(
            try VibeProxyUsageFetcher
                ._poolUsageURLForTesting(baseURL: #require(URL(string: "https://proxy.example.com/v1")))
                .absoluteString == "https://proxy.example.com/pool/usage")
        #expect(
            try VibeProxyUsageFetcher
                ._poolUsageURLForTesting(baseURL: #require(URL(string: "https://proxy.example.com/v1/")))
                .absoluteString == "https://proxy.example.com/pool/usage")
        #expect(
            try VibeProxyUsageFetcher
                ._poolUsageURLForTesting(baseURL: #require(URL(string: "http://127.0.0.1:8318/v1")))
                .absoluteString == "http://127.0.0.1:8318/pool/usage")
        #expect(
            try VibeProxyUsageFetcher
                ._poolUsageURLForTesting(baseURL: #require(URL(string: "https://gateway.example.com/proxy/v1")))
                .absoluteString == "https://gateway.example.com/proxy/pool/usage")
    }

    @Test
    func `fetch sends bearer token only when configured`() async throws {
        let body = """
        {
          "accounts": [
            {
              "provider": "codex",
              "email": "codex@example.com",
              "ok": true,
              "fiveHourUtil": 12,
              "sevenDayUtil": 20,
              "scoped": []
            }
          ]
        }
        """
        let baseURL = try #require(URL(string: "https://proxy.example.com/v1"))
        let transport = ProviderHTTPTransportStub { request in
            #expect(request.url?.absoluteString == "https://proxy.example.com/pool/usage")
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer vp-test")
            let url = try #require(request.url)
            let response = try #require(HTTPURLResponse(
                url: url,
                statusCode: 200,
                httpVersion: nil,
                headerFields: nil))
            return (Data(body.utf8), response)
        }

        let parsed = try await VibeProxyUsageFetcher.fetchUsage(
            apiKey: " vp-test\n",
            baseURL: baseURL,
            transport: transport)

        #expect(parsed.toUsageSnapshot(for: .codex, providerID: .codex).identity?.loginMethod == "vibeproxy")
        let requests = await transport.requests()
        #expect(requests.count == 1)
    }

    @Test
    func `settings reader validates tailnet https and loopback http`() {
        #expect(VibeProxySettingsReader.baseURL(environment: [
            "VIBEPROXY_BASE_URL": "https://mac-mini.tail5665af.ts.net:8318",
        ])?.absoluteString == "https://mac-mini.tail5665af.ts.net:8318")
        #expect(VibeProxySettingsReader.baseURL(environment: [
            "VIBEPROXY_BASE_URL": "http://127.0.0.1:8318",
        ])?.absoluteString == "http://127.0.0.1:8318")
        #expect(VibeProxySettingsReader.baseURL(environment: [
            "VIBEPROXY_BASE_URL": "http://proxy.example.com",
        ]) == nil)
    }

    @Test
    func `vibeproxy strategy availability depends on base url`() async {
        let strategy = VibeProxyPoolFetchStrategy(
            id: "claude.vibeproxy",
            poolProvider: .claude,
            usageProvider: .claude)

        #expect(await strategy.isAvailable(Self.makeContext(env: [:])) == false)
        #expect(await strategy.isAvailable(Self.makeContext(env: [
            VibeProxySettingsReader.baseURLEnvironmentKey: "https://mac-mini.tail5665af.ts.net:8318",
        ])))
    }

    @Test
    func `vibeproxy strategy maps filtered usage with source label`() async throws {
        let strategy = VibeProxyPoolFetchStrategy(
            id: "codex.vibeproxy",
            poolProvider: .codex,
            usageProvider: .codex,
            usageFetcher: { apiKey, baseURL in
                #expect(apiKey == "vp-test")
                #expect(baseURL.absoluteString == "https://mac-mini.tail5665af.ts.net:8318")
                return try Self.parse(Self.mixedPoolJSON)
            })
        let context = Self.makeContext(env: [
            VibeProxySettingsReader.baseURLEnvironmentKey: "https://mac-mini.tail5665af.ts.net:8318",
            VibeProxySettingsReader.apiKeyEnvironmentKey: "vp-test",
        ])

        let result = try await strategy.fetch(context)

        #expect(result.strategyID == "codex.vibeproxy")
        #expect(result.sourceLabel == "vibeproxy")
        #expect(result.usage.identity?.providerID == .codex)
        #expect(result.usage.identity?.accountEmail == "1 account pooled")
        #expect(result.usage.primary?.usedPercent == 12)
    }

    @Test
    func `codex vibeproxy empty provider falls through in auto pipeline`() async throws {
        let vibeproxy = VibeProxyPoolFetchStrategy(
            id: "codex.vibeproxy",
            poolProvider: .codex,
            usageProvider: .codex,
            usageFetcher: { _, _ in try Self.parse(Self.claudeOnlyPoolJSON) })
        let fallback = VibeProxyFallbackSuccessStrategy(
            id: "codex.stub-next",
            providerID: .codex,
            accountEmail: "direct-codex@example.com")
        let pipeline = ProviderFetchPipeline { _ in [vibeproxy, fallback] }
        let context = Self.makeContext(env: [
            VibeProxySettingsReader.baseURLEnvironmentKey: "https://mac-mini.tail5665af.ts.net:8318",
        ])

        let outcome = await pipeline.fetch(context: context, provider: .codex)
        let result = try outcome.result.get()

        #expect(result.strategyID == "codex.stub-next")
        #expect(result.usage.identity?.accountEmail == "direct-codex@example.com")
        #expect(outcome.attempts.map(\.strategyID) == ["codex.vibeproxy", "codex.stub-next"])
        #expect(outcome.attempts.first?.errorDescription?.contains("no pooled codex accounts") == true)
    }

    @Test
    func `vibeproxy fetch errors fall through in auto pipeline`() async throws {
        let vibeproxy = VibeProxyPoolFetchStrategy(
            id: "claude.vibeproxy",
            poolProvider: .claude,
            usageProvider: .claude,
            usageFetcher: { _, _ in throw VibeProxyUsageError.parseFailed("bad pool payload") })
        let fallback = VibeProxyFallbackSuccessStrategy(
            id: "claude.stub-next",
            providerID: .claude,
            accountEmail: "direct-claude@example.com")
        let pipeline = ProviderFetchPipeline { _ in [vibeproxy, fallback] }
        let context = Self.makeContext(env: [
            VibeProxySettingsReader.baseURLEnvironmentKey: "https://mac-mini.tail5665af.ts.net:8318",
        ])

        let outcome = await pipeline.fetch(context: context, provider: .claude)
        let result = try outcome.result.get()

        #expect(result.strategyID == "claude.stub-next")
        #expect(result.usage.identity?.accountEmail == "direct-claude@example.com")
        #expect(outcome.attempts.map(\.strategyID) == ["claude.vibeproxy", "claude.stub-next"])
        #expect(outcome.attempts.first?.errorDescription?.contains("bad pool payload") == true)
    }

    private static let mixedPoolJSON = """
    {
      "now": "2026-07-04T20:34:07Z",
      "accounts": [
        {
          "provider": "claude",
          "email": "rhys@answeroverflow.com",
          "tier": "default_claude_max_20x",
          "ok": true,
          "stale": false,
          "fetchedAt": "2026-07-04T20:31:00Z",
          "lastError": null,
          "fiveHourUtil": 30,
          "fiveHourResetsAt": "2026-07-04T23:49:59Z",
          "sevenDayUtil": 23,
          "sevenDayResetsAt": "2026-07-11T08:59:59Z",
          "scoped": [
            {
              "name": "Fable",
              "percent": 45,
              "resetsAt": "2026-07-11T08:59:59Z"
            }
          ]
        },
        {
          "provider": "codex",
          "email": "rhys@rhyssullivan.com",
          "tier": "pro",
          "ok": true,
          "stale": false,
          "fetchedAt": "2026-07-04T20:31:02Z",
          "lastError": null,
          "fiveHourUtil": 12,
          "fiveHourResetsAt": "2026-07-05T01:10:00Z",
          "sevenDayUtil": 40,
          "sevenDayResetsAt": "2026-07-09T14:00:00Z",
          "scoped": []
        },
        {
          "provider": "claude",
          "email": "me@rhys.dev",
          "tier": "default_claude_max_5x",
          "ok": true,
          "stale": false,
          "fetchedAt": "2026-07-04T20:31:03Z",
          "lastError": null,
          "fiveHourUtil": 55,
          "fiveHourResetsAt": "2026-07-05T00:00:00Z",
          "sevenDayUtil": 10,
          "sevenDayResetsAt": "2026-07-08T00:00:00Z",
          "scoped": []
        }
      ]
    }
    """

    private static let claudeOnlyPoolJSON = """
    {
      "now": "2026-07-04T20:34:07Z",
      "accounts": [
        {
          "provider": "claude",
          "email": "claude@example.com",
          "tier": "default_claude_pro",
          "ok": true,
          "stale": false,
          "fetchedAt": "2026-07-04T20:31:00Z",
          "lastError": null,
          "fiveHourUtil": 30,
          "fiveHourResetsAt": "2026-07-04T23:49:59Z",
          "sevenDayUtil": 23,
          "sevenDayResetsAt": "2026-07-11T08:59:59Z",
          "scoped": []
        }
      ]
    }
    """

    private static func parse(_ json: String) throws -> VibeProxyUsageSnapshot {
        try VibeProxyUsageFetcher._parseSnapshotForTesting(
            Data(json.utf8),
            updatedAt: Date(timeIntervalSince1970: 1))
    }

    private static func makeContext(env: [String: String]) -> ProviderFetchContext {
        let browserDetection = BrowserDetection(cacheTTL: 0)
        return ProviderFetchContext(
            runtime: .app,
            sourceMode: .auto,
            includeCredits: false,
            webTimeout: 1,
            webDebugDumpHTML: false,
            verbose: false,
            env: env,
            settings: nil,
            fetcher: UsageFetcher(environment: env),
            claudeFetcher: VibeProxyStubClaudeFetcher(),
            browserDetection: browserDetection)
    }

    private static func date(_ raw: String) -> Date {
        let formatter = ISO8601DateFormatter()
        return formatter.date(from: raw) ?? Date(timeIntervalSince1970: -1)
    }
}

private struct VibeProxyFallbackSuccessStrategy: ProviderFetchStrategy {
    let id: String
    let kind: ProviderFetchKind = .cli
    let providerID: UsageProvider
    let accountEmail: String

    func isAvailable(_: ProviderFetchContext) async -> Bool {
        true
    }

    func fetch(_: ProviderFetchContext) async throws -> ProviderFetchResult {
        self.makeResult(
            usage: UsageSnapshot(
                primary: nil,
                secondary: nil,
                updatedAt: Date(timeIntervalSince1970: 42),
                identity: ProviderIdentitySnapshot(
                    providerID: self.providerID,
                    accountEmail: self.accountEmail,
                    accountOrganization: nil,
                    loginMethod: "stub"),
                dataConfidence: .exact),
            sourceLabel: "stub")
    }

    func shouldFallback(on _: Error, context _: ProviderFetchContext) -> Bool {
        false
    }
}
