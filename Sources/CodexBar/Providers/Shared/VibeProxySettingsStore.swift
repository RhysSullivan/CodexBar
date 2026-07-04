import CodexBarCore
import Foundation

extension SettingsStore {
    var vibeProxyAPIKey: String {
        get {
            self.configSnapshot.providerConfig(for: .claude)?.sanitizedSecretKey ??
                self.configSnapshot.providerConfig(for: .codex)?.sanitizedSecretKey ?? ""
        }
        set {
            let normalized = self.normalizedConfigValue(newValue)
            self.updateSharedVibeProxyConfig { entry in
                entry.secretKey = normalized
            }
            self.logSecretUpdate(provider: .claude, field: "vibeProxyAPIKey", value: newValue)
            self.logSecretUpdate(provider: .codex, field: "vibeProxyAPIKey", value: newValue)
        }
    }

    var vibeProxyBaseURL: String {
        get {
            self.configSnapshot.providerConfig(for: .claude)?.sanitizedEnterpriseHost ??
                self.configSnapshot.providerConfig(for: .codex)?.sanitizedEnterpriseHost ?? ""
        }
        set {
            let normalized = self.normalizedConfigValue(newValue)
            self.updateSharedVibeProxyConfig { entry in
                entry.enterpriseHost = normalized
            }
        }
    }

    private func updateSharedVibeProxyConfig(_ mutate: (inout ProviderConfig) -> Void) {
        self.updateProviderConfig(provider: .claude, mutate: mutate)
        self.updateProviderConfig(provider: .codex, mutate: mutate)
    }
}
