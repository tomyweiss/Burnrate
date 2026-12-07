import Foundation

/// Grok Bot's automation run history, from `GrokBotService/ListGrokBotAccountAutomations`.
///
/// A run's id is the `<uuid>` in the `sand-subagent-<uuid>` id it bills as.
/// The server keeps only each automation's latest runs, so callers keep the
/// history they have seen.
public enum GrokBotAutomationRuns {
    public struct Run: Codable, Sendable, Equatable {
        public let agentId: String
        public let automationName: String
        public let startedAtMs: Double

        public init(agentId: String, automationName: String, startedAtMs: Double) {
            self.agentId = agentId
            self.automationName = automationName
            self.startedAtMs = startedAtMs
        }
    }

    /// `sand-subagent-<run id>` → run.
    public static func runs(fromListReply data: Data) -> [String: Run] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let agents = root["agents"] as? [[String: Any]]
        else { return [:] }

        var runs: [String: Run] = [:]
        for agent in agents {
            guard let agentId = agent["agentId"] as? String, !agentId.isEmpty else { continue }
            for automation in agent["automations"] as? [[String: Any]] ?? [] {
                guard let recordText = automation["recordJson"] as? String,
                      let record = try? JSONSerialization.jsonObject(with: Data(recordText.utf8)) as? [String: Any]
                else { continue }
                let name = (record["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                guard !name.isEmpty else { continue }
                for run in record["runs"] as? [[String: Any]] ?? [] {
                    guard let id = run["id"] as? String, !id.isEmpty else { continue }
                    runs["sand-subagent-\(id)"] = Run(
                        agentId: agentId,
                        automationName: name,
                        startedAtMs: (run["startedAt"] as? NSNumber)?.doubleValue ?? 0
                    )
                }
            }
        }
        return runs
    }
}
