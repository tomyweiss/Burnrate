import Foundation

/// Cloud agent details from `BackgroundComposerService/GetBackgroundComposerInfo`.
/// Agents started outside this Mac, such as by a Cursor Automation, the web,
/// or Slack, have no local title, so this is the only place to get one.
public enum CloudAgentInfo {
    public struct Title: Codable, Sendable, Equatable {
        public let name: String
        public let isAutomation: Bool
        /// The Grok Build Project that launched this agent as a worker.
        public let managerAgentId: String?

        public init(name: String, isAutomation: Bool, managerAgentId: String? = nil) {
            self.name = name
            self.isAutomation = isAutomation
            self.managerAgentId = managerAgentId
        }
    }

    public static func title(fromInfoReply data: Data) -> Title? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let composer = (root["composer"] as? [String: Any])?["composer"] as? [String: Any]
        else { return nil }
        let name = (composer["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !name.isEmpty else { return nil }
        let manager = (composer["managerAgentId"] as? String) ?? ""
        return Title(
            name: name,
            isAutomation: (composer["source"] as? String) == "BACKGROUND_COMPOSER_SOURCE_AUTOMATIONS",
            managerAgentId: manager.hasPrefix("bc-") ? manager : nil
        )
    }
}
