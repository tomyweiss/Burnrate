import Foundation
import os
import TokensCore

/// Keeps Grok Bot's automation run history on disk so automation runs can be
/// named and listed under their agent. Grok Bot's server only returns each
/// automation's latest runs, so the saved history outlives what it returns.
enum GrokBotAutomationSync {
    private static let minimumInterval: TimeInterval = 10 * 60
    private static let retention: TimeInterval = 60 * 86_400
    private static let fileName = "grok-bot-automation-runs.json"
    private static let endpoint = URL(string: "https://api2.cursor.sh/aiserver.v1.GrokBotService/ListGrokBotAccountAutomations")!

    private static let lastAttempt = OSAllocatedUnfairLock<Date?>(initialState: nil)

    /// `sand-subagent-<run id>` → run, as last saved.
    static func savedRuns() -> [String: GrokBotAutomationRuns.Run] {
        guard let data = try? Data(contentsOf: fileURL) else { return [:] }
        return (try? JSONDecoder().decode([String: GrokBotAutomationRuns.Run].self, from: data)) ?? [:]
    }

    /// Fetches and saves the run history, at most every ten minutes. Does
    /// nothing unless Grok Bot has agents on this Mac.
    static func refreshIfDue(credentials: SessionCredentials, now: Date = Date()) async {
        let due = lastAttempt.withLock { last -> Bool in
            if let last, now.timeIntervalSince(last) < minimumInterval { return false }
            last = now
            return true
        }
        guard due else { return }
        let agentIds = GrokBotStore.agentIds()
        guard !agentIds.isEmpty,
              let reply = await fetch(token: credentials.accessToken, agentIds: agentIds)
        else { return }

        let fetched = GrokBotAutomationRuns.runs(fromListReply: reply)
        guard !fetched.isEmpty else { return }
        let cutoffMs = (now.timeIntervalSince1970 - retention) * 1000
        let merged = savedRuns()
            .merging(fetched) { _, new in new }
            .filter { $0.value.startedAtMs >= cutoffMs }
        save(merged)
    }

    private static func fetch(token: String, agentIds: [String]) async -> Data? {
        var request = URLRequest(url: endpoint, timeoutInterval: 30)
        request.httpMethod = "POST"
        let headers = [
            "Authorization": "Bearer \(token)",
            "Content-Type": "application/json",
            "Connect-Protocol-Version": "1",
            "x-cursor-client-type": "sand",
            "x-cursor-client-app": "grok-bot-desktop",
            "x-cursor-client-source": "sand-desktop",
            "x-ghost-mode": "false"
        ]
        for (field, value) in headers {
            request.setValue(value, forHTTPHeaderField: field)
        }
        let body: [String: Any] = ["timeZone": TimeZone.current.identifier, "agentIds": agentIds]
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)

        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200
        else { return nil }
        return data
    }

    private static var fileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent("Burnrate", isDirectory: true).appendingPathComponent(fileName)
    }

    private static func save(_ runs: [String: GrokBotAutomationRuns.Run]) {
        guard let data = try? JSONEncoder().encode(runs) else { return }
        let directory = fileURL.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(
                at: directory,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: NSNumber(value: 0o700)]
            )
            try data.write(to: fileURL, options: [.atomic, .completeFileProtection])
            try FileManager.default.setAttributes([.posixPermissions: NSNumber(value: 0o600)], ofItemAtPath: fileURL.path)
        } catch {
            // Best effort: runs stay grouped until the next save works.
        }
    }
}
