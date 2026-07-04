import CodexBarCore
import Foundation

extension SettingsStore {
    var vibeProxyAPIKey: String {
        get {
            self.configSnapshot.providerConfig(for: .vibeproxy)?.sanitizedAPIKey ?? ""
        }
        set {
            self.updateProviderConfig(provider: .vibeproxy) { entry in
                entry.apiKey = self.normalizedConfigValue(newValue)
            }
            self.logSecretUpdate(provider: .vibeproxy, field: "apiKey", value: newValue)
        }
    }

    var vibeProxyBaseURL: String {
        get {
            self.configSnapshot.providerConfig(for: .vibeproxy)?.sanitizedEnterpriseHost ?? ""
        }
        set {
            self.updateProviderConfig(provider: .vibeproxy) { entry in
                entry.enterpriseHost = self.normalizedConfigValue(newValue)
            }
        }
    }
}
