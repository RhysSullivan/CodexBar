import CodexBarCore
import Foundation
import Testing

struct CodexBarConfigStoreTests {
    @Test
    func `load drops unknown provider ids and preserves valid provider settings`() throws {
        let store = testConfigStore(suiteName: "CodexBarConfigStoreTests-unknown-provider-\(UUID().uuidString)")
        let directory = store.fileURL.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: directory) }

        let json = """
        {
          "version": 1,
          "providers": [
            {
              "id": "vibeproxy",
              "enabled": true,
              "enterpriseHost": "https://mac-mini.tail5665af.ts.net:8318",
              "apiKey": "stale-vibeproxy-key"
            },
            {
              "id": "codex",
              "enabled": true,
              "source": "api",
              "enterpriseHost": "https://codex.example.com",
              "apiKey": "codex-api-key"
            }
          ]
        }
        """
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data(json.utf8).write(to: store.fileURL)

        let loaded = try #require(try store.load())
        let codex = try #require(loaded.providerConfig(for: .codex))

        #expect(loaded.providers.count == UsageProvider.allCases.count)
        #expect(codex.enabled == true)
        #expect(codex.source == .api)
        #expect(codex.enterpriseHost == "https://codex.example.com")
        #expect(codex.apiKey == "codex-api-key")
    }
}
