import Foundation

/// Scheduled Grok Bot automations. Each run bills as its own `sand-subagent-…`
/// id on the `grok-bot-automation` model. Runs saved from Grok Bot's run
/// history link to their agent by id. Otherwise a run that posts a message
/// also bills its agent, so the time join links it, and the rest are grouped.
enum GrokBotAutomations {
    static let model = "grok-bot-automation"
    /// Synthetic parent for runs that no agent claims.
    static let groupId = "grok-bot-automations"

    struct Owned: Sendable, Hashable {
        let agentId: String
        let agentName: String?
        let name: String
    }

    static func isRun(conversationId: String, models: [String]) -> Bool {
        conversationId.hasPrefix("sand-subagent-") && models.contains(model)
    }

    /// Each agent's nightly memory pass bills as `dream-<agent id>-<n>`.
    static func dreamAgentId(_ conversationId: String) -> String? {
        guard let match = conversationId.wholeMatch(
            of: /dream-([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})-\d+/
        ) else { return nil }
        return String(match.1)
    }
}
