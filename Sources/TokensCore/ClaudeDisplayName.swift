import Foundation

/// Parses the Claude account display name from `~/.claude.json` (no network).
public enum ClaudeDisplayName {
    /// `displayName` when Claude has one, otherwise `fullName`. Email is never used.
    public static func parseConfigJSON(_ data: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let account = object["oauthAccount"] as? [String: Any]
        else { return nil }
        let displayName = account["displayName"] as? String
        let fullName = account["fullName"] as? String
        return CursorDisplayName.sanitize(displayName) ?? CursorDisplayName.sanitize(fullName)
    }
}
