import Foundation

/// Cursor agent-host session metadata and user prompts.
///
/// New chats are no longer written to the IDE `composerData` rows. Each one is
/// a directory of `meta.json` plus a sqlite store whose `agentHost:prompt:*`
/// rows point at JSON blobs.
public enum AgentHostTranscript {
    public struct Meta: Sendable, Equatable {
        public let title: String?
        public let workspacePath: String?
        public let isArchived: Bool
        public let updatedAtMs: Double

        public var workspaceName: String? {
            guard let workspacePath else { return nil }
            let name = URL(fileURLWithPath: workspacePath).lastPathComponent
            return name.isEmpty ? nil : name
        }

        public init(
            title: String?,
            workspacePath: String?,
            isArchived: Bool,
            updatedAtMs: Double
        ) {
            self.title = title
            self.workspacePath = workspacePath
            self.isArchived = isArchived
            self.updatedAtMs = updatedAtMs
        }
    }

    public struct UserPrompt: Sendable, Equatable {
        public let text: String
        public let createdAtMs: Double

        public init(text: String, createdAtMs: Double) {
            self.text = text
            self.createdAtMs = createdAtMs
        }
    }

    public static func parseMeta(_ data: Data) -> Meta? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        let paths = object["workspacePaths"] as? [String] ?? []
        return Meta(
            title: trimmed(object["title"]),
            workspacePath: paths.compactMap(trimmed).first,
            isArchived: (object["isArchived"] as? Bool) == true,
            updatedAtMs: number(object["updatedAtMs"]) ?? 0
        )
    }

    /// The user-visible prompt in one blob, or nil for other roles and for
    /// Cursor's injected context (`<user_info>`, reminders) when that blob has
    /// no `<user_query>`.
    public static func userPrompt(fromBlob data: Data) -> UserPrompt? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (object["role"] as? String) == "user"
        else { return nil }

        let raw = rawText(object["content"])
        let trimmedRaw = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedRaw.isEmpty else { return nil }
        if CursorPromptText.isSynthetic(text: trimmedRaw, isSimulated: false) { return nil }
        if !trimmedRaw.localizedStandardContains("<user_query>"), isInjectedContext(trimmedRaw) {
            return nil
        }

        let text = CursorPromptText.visible(trimmedRaw)
        guard !text.isEmpty else { return nil }
        return UserPrompt(
            text: text,
            createdAtMs: CursorPromptText.timestampMs(in: trimmedRaw) ?? 0
        )
    }

    public struct SubagentLink: Sendable, Equatable {
        public let parentId: String
        public let title: String?

        public init(parentId: String, title: String?) {
            self.parentId = parentId
            self.title = title
        }
    }

    /// `subagent-links.json`: `{"<child>": {"parentId": "<parent>", "title": "…"}}`.
    public static func subagentLinks(fromJSON data: Data) -> [String: SubagentLink] {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return [:]
        }
        var links: [String: SubagentLink] = [:]
        for (child, value) in object {
            guard let entry = value as? [String: Any],
                  let parentId = trimmed(entry["parentId"]),
                  parentId != child
            else { continue }
            links[child] = SubagentLink(parentId: parentId, title: trimmed(entry["title"]))
        }
        return links
    }

    /// A side chat starts with a copy of its parent's history, closed by a
    /// `<side_chat_boundary>` turn. Only what follows belongs to the side chat.
    public static func isSideChatBoundary(_ text: String) -> Bool {
        text.localizedStandardContains("<side_chat_boundary>")
    }

    private static func rawText(_ content: Any?) -> String {
        if let text = content as? String { return text }
        guard let parts = content as? [[String: Any]] else { return "" }
        return parts.compactMap { part -> String? in
            if let type = part["type"] as? String, type != "text" { return nil }
            return part["text"] as? String
        }
        .joined(separator: "\n")
    }

    /// Context Cursor prepends to a turn. A blob that is only this, with no
    /// `<user_query>`, is not a prompt the user typed.
    private static func isInjectedContext(_ text: String) -> Bool {
        let markers = ["<user_info>", "<system_reminder>", "<open_and_recently"]
        return markers.contains { text.localizedStandardContains($0) }
    }

    private static func trimmed(_ value: Any?) -> String? {
        guard let text = value as? String else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func number(_ value: Any?) -> Double? {
        if let number = value as? NSNumber {
            let double = number.doubleValue
            return double.isFinite ? double : nil
        }
        return nil
    }
}
