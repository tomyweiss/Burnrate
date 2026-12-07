import Foundation
import os
import TokensCore

/// Saves titles, and the Project that launched them, for cloud agents that
/// have no title on this Mac.
enum CloudAgentTitleSync {
    private static let maxPerRefresh = 25
    private static let fileName = "cloud-agents.json"
    private static let endpoint = URL(string: "https://api2.cursor.sh/aiserver.v1.BackgroundComposerService/GetBackgroundComposerInfo")!

    /// Ids already asked about this launch, so missing or failing agents are not retried every poll.
    private static let attempted = OSAllocatedUnfairLock<Set<String>>(initialState: [])

    /// `bc-…` id → title, as last saved.
    static func savedTitles() -> [String: CloudAgentInfo.Title] {
        guard let data = try? Data(contentsOf: fileURL) else { return [:] }
        return (try? JSONDecoder().decode([String: CloudAgentInfo.Title].self, from: data)) ?? [:]
    }

    /// Fetches and saves titles for the given untitled cloud agents.
    static func refresh(untitledIds: [String], credentials: SessionCredentials) async {
        let saved = savedTitles()
        let pending = attempted.withLock { attempted -> [String] in
            let fresh = untitledIds.filter { $0.hasPrefix("bc-") && saved[$0] == nil && !attempted.contains($0) }
            let batch = Array(fresh.sorted().prefix(maxPerRefresh))
            attempted.formUnion(batch)
            return batch
        }
        guard !pending.isEmpty else { return }

        let token = credentials.accessToken
        let fetched = await withTaskGroup(of: (String, CloudAgentInfo.Title?).self) { group in
            for id in pending {
                group.addTask { (id, await fetchTitle(id: id, token: token)) }
            }
            var titles: [String: CloudAgentInfo.Title] = [:]
            for await (id, title) in group {
                if let title { titles[id] = title }
            }
            return titles
        }
        guard !fetched.isEmpty else { return }
        save(savedTitles().merging(fetched) { _, new in new })
    }

    private static func fetchTitle(id: String, token: String) async -> CloudAgentInfo.Title? {
        var request = URLRequest(url: endpoint, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("1", forHTTPHeaderField: "Connect-Protocol-Version")
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["bcId": id, "doNotThrowIfSetupNotFinished": true])

        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200
        else { return nil }
        return CloudAgentInfo.title(fromInfoReply: data)
    }

    private static var fileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent("Burnrate", isDirectory: true).appendingPathComponent(fileName)
    }

    private static func save(_ titles: [String: CloudAgentInfo.Title]) {
        guard let data = try? JSONEncoder().encode(titles) else { return }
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
            // Best effort: the agent keeps its id until the next save works.
        }
    }
}
