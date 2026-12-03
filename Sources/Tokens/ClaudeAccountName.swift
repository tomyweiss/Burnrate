import Foundation
import TokensCore

enum ClaudeAccountName {
    /// Claude Code writes the signed-in account here, including from the Claude app.
    static var configURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".claude.json")
    }

    static func loadDisplayName(configURL: URL = configURL) -> String? {
        guard let data = try? Data(contentsOf: configURL) else { return nil }
        return ClaudeDisplayName.parseConfigJSON(data)
    }
}
