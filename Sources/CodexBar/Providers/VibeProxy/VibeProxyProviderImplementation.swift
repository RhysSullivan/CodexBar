import CodexBarCore
import Foundation

struct VibeProxyProviderImplementation: ProviderImplementation {
    let id: UsageProvider = .vibeproxy

    @MainActor
    func presentation(context _: ProviderPresentationContext) -> ProviderPresentation {
        ProviderPresentation { _ in "api" }
    }

    @MainActor
    func observeSettings(_ settings: SettingsStore) {
        _ = settings.vibeProxyAPIKey
        _ = settings.vibeProxyBaseURL
    }

    @MainActor
    func isAvailable(context: ProviderAvailabilityContext) -> Bool {
        VibeProxySettingsReader.baseURL(environment: context.environment) != nil
    }

    @MainActor
    func settingsFields(context: ProviderSettingsContext) -> [ProviderSettingsFieldDescriptor] {
        [
            ProviderSettingsFieldDescriptor(
                id: "vibeproxy-base-url",
                title: "Base URL",
                subtitle: "VibeProxy base URL for pooled Claude and Codex usage.",
                kind: .plain,
                placeholder: "https://mac-mini.tailnet.example:8318",
                binding: context.stringBinding(\.vibeProxyBaseURL),
                actions: [],
                isVisible: nil,
                onActivate: nil),
            ProviderSettingsFieldDescriptor(
                id: "vibeproxy-api-key",
                title: "API key",
                subtitle: "Optional. Sent as Bearer auth when your proxy requires it.",
                kind: .secure,
                placeholder: "proxy key…",
                binding: context.stringBinding(\.vibeProxyAPIKey),
                actions: [],
                isVisible: nil,
                onActivate: nil),
        ]
    }
}
