import Foundation

/// Grok Build Projects: one `bc-` cloud agent that hands tasks to worker agents.
///
/// The desktop app caches each Project's task board in `tracked-tasks.json`,
/// under `accounts.<id>.slots.<project id>.value.view.tasks`. A task's `links`
/// name the worker agents that ran it, each billed under its own id.
public enum GrokBuildProjects {
    public struct Worker: Sendable, Equatable {
        public let projectId: String
        /// Task key and title, e.g. `REL-5 Gather local context`.
        public let taskTitle: String?

        public init(projectId: String, taskTitle: String?) {
            self.projectId = projectId
            self.taskTitle = taskTitle
        }
    }

    /// Worker agent id to the Project that assigned it. A worker linked from
    /// several tasks takes the lowest-numbered one.
    public static func workers(fromTrackedTasks data: Data) -> [String: Worker] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let accounts = root["accounts"] as? [String: Any]
        else { return [:] }

        var result: [String: (worker: Worker, number: Int)] = [:]
        for case let account as [String: Any] in accounts.values {
            guard let slots = account["slots"] as? [String: Any] else { continue }
            for (projectId, slot) in slots {
                guard let slot = slot as? [String: Any],
                      let value = slot["value"] as? [String: Any],
                      let view = value["view"] as? [String: Any],
                      let tasks = view["tasks"] as? [[String: Any]]
                else { continue }
                let keyPrefix = trimmed(view["keyPrefix"])
                for task in tasks {
                    let number = (task["number"] as? NSNumber)?.intValue ?? Int.max
                    let title = taskTitle(task, number: number, keyPrefix: keyPrefix)
                    for link in task["links"] as? [[String: Any]] ?? [] {
                        guard (link["kind"] as? String) == "agent",
                              let agentId = trimmed(link["agentId"]),
                              agentId != projectId
                        else { continue }
                        if let existing = result[agentId], existing.number <= number { continue }
                        result[agentId] = (Worker(projectId: projectId, taskTitle: title), number)
                    }
                }
            }
        }
        return result.mapValues(\.worker)
    }

    /// The first branch in the search index's newline-separated `branches` column.
    public static func firstBranch(_ branches: String?) -> String? {
        guard let branches else { return nil }
        return branches
            .split(whereSeparator: \.isNewline)
            .lazy
            .compactMap { trimmed(String($0)) }
            .first
    }

    private static func taskTitle(_ task: [String: Any], number: Int, keyPrefix: String?) -> String? {
        let title = trimmed(task["title"])
        guard let keyPrefix, number != Int.max else { return title }
        let key = "\(keyPrefix)-\(number)"
        return title.map { "\(key) \($0)" } ?? key
    }

    private static func trimmed(_ value: Any?) -> String? {
        guard let text = value as? String else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
