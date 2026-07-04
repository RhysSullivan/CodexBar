import Foundation

public enum VibeProxyProviderDescriptor {
    public static let descriptor: ProviderDescriptor = Self.makeDescriptor()

    static func makeDescriptor() -> ProviderDescriptor {
        ProviderDescriptor(
            id: .vibeproxy,
            metadata: ProviderMetadata(
                id: .vibeproxy,
                displayName: "VibeProxy",
                sessionLabel: "Pool 5h",
                weeklyLabel: "Pool 7d",
                opusLabel: nil,
                supportsOpus: false,
                supportsCredits: false,
                creditsHint: "Reads pooled Claude and Codex usage from VibeProxy.",
                toggleTitle: "Show VibeProxy usage",
                cliName: "vibeproxy",
                defaultEnabled: false,
                isPrimaryProvider: false,
                usesAccountFallback: false,
                dashboardURL: nil,
                statusPageURL: nil),
            branding: ProviderBranding(
                iconStyle: .vibeproxy,
                iconResourceName: "ProviderIcon-vibeproxy",
                color: ProviderColor(red: 45 / 255, green: 155 / 255, blue: 126 / 255)),
            tokenCost: ProviderTokenCostConfig(
                supportsTokenCost: false,
                noDataMessage: { "VibeProxy reports pooled rate-limit windows." }),
            fetchPlan: ProviderFetchPlan(
                sourceModes: [.auto, .api],
                pipeline: ProviderFetchPipeline(resolveStrategies: { _ in [VibeProxyAPIFetchStrategy()] })),
            cli: ProviderCLIConfig(
                name: "vibeproxy",
                aliases: [],
                versionDetector: nil))
    }
}

struct VibeProxyAPIFetchStrategy: ProviderFetchStrategy {
    let id: String = "vibeproxy.api"
    let kind: ProviderFetchKind = .apiToken

    func isAvailable(_ context: ProviderFetchContext) async -> Bool {
        VibeProxySettingsReader.baseURL(environment: context.env) != nil
    }

    func fetch(_ context: ProviderFetchContext) async throws -> ProviderFetchResult {
        guard let baseURL = VibeProxySettingsReader.baseURL(environment: context.env) else {
            throw VibeProxyUsageError.missingBaseURL
        }
        let apiKey = ProviderTokenResolver.vibeProxyToken(environment: context.env)
        let usage = try await VibeProxyUsageFetcher.fetchUsage(
            apiKey: apiKey,
            baseURL: baseURL)
        return self.makeResult(
            usage: usage.toUsageSnapshot(loginMethod: apiKey == nil ? "tailnet" : "api"),
            sourceLabel: "api")
    }

    func shouldFallback(on _: Error, context _: ProviderFetchContext) -> Bool {
        false
    }
}
