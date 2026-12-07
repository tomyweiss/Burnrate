import Foundation
import os
import SQLite3
import TokensCore

/// Reads the Grok Build desktop app's session index and Project task boards.
///
/// Best effort and read-only. The app keeps cloud agents and Projects here
/// instead of the IDE `cloudAgentRepository` rows.
enum GrokBuildStore {
    static var searchIndexURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(
                "Library/Application Support/Cursor/molten/molten-search-index.sqlite"
            )
    }

    static var trackedTasksURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".grok/build-desktop/tracked-tasks.json")
    }

    struct IndexedSession: Sendable, Equatable {
        let title: String?
        let isCloud: Bool
        let isProject: Bool
        /// Repository slug (`org/repo`) for cloud rows, folder path for local rows.
        let workspace: String?
        let branchName: String?
    }

    static func sessions(
        conversationIds: Set<String>,
        indexURL: URL = searchIndexURL
    ) -> [String: IndexedSession] {
        guard !conversationIds.isEmpty,
              FileManager.default.fileExists(atPath: indexURL.path)
        else { return [:] }

        var database: OpaquePointer?
        guard sqlite3_open_v2(indexURL.path, &database, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            return [:]
        }
        defer { sqlite3_close(database) }

        let query = """
        SELECT host, title, project, workspace, branches
        FROM sessions
        WHERE session_id = ?
        """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, query, -1, &statement, nil) == SQLITE_OK else {
            return [:]
        }
        defer { sqlite3_finalize(statement) }

        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        var result: [String: IndexedSession] = [:]
        for id in conversationIds {
            sqlite3_reset(statement)
            sqlite3_bind_text(statement, 1, id, -1, transient)
            guard sqlite3_step(statement) == SQLITE_ROW else { continue }
            result[id] = IndexedSession(
                title: text(statement, 1),
                isCloud: text(statement, 0) == "cloud",
                isProject: sqlite3_column_int(statement, 2) != 0,
                workspace: text(statement, 3),
                branchName: GrokBuildProjects.firstBranch(text(statement, 4))
            )
        }
        return result
    }

    /// Worker agent id to the Project that assigned it and the task it ran.
    ///
    /// Task links come first. Workers whose task has no link are still found
    /// through the result each one sends back to its Project.
    static func projectWorkers(
        tasksURL: URL = trackedTasksURL,
        indexURL: URL = searchIndexURL
    ) -> [String: GrokBuildProjects.Worker] {
        var workers: [String: GrokBuildProjects.Worker] = [:]
        if let data = try? Data(contentsOf: tasksURL) {
            workers = GrokBuildProjects.workers(fromTrackedTasks: data)
        }
        for (projectId, texts) in userTurnTexts(indexURL: indexURL, projectsOnly: true) {
            for text in texts {
                for message in GrokBuildTurns.workerMessages(inText: text)
                where message.agentId != projectId && workers[message.agentId] == nil {
                    workers[message.agentId] = GrokBuildProjects.Worker(
                        projectId: projectId,
                        taskTitle: message.title
                    )
                }
            }
        }
        return workers
    }

    /// Prompts typed into Grok Build cloud sessions, keyed by session id.
    static func prompts(
        conversationIds: Set<String>,
        indexURL: URL = searchIndexURL
    ) -> [String: [PromptRecord]] {
        guard !conversationIds.isEmpty else { return [:] }
        var result: [String: [PromptRecord]] = [:]
        for (sessionId, turns) in userTurnBlobs(indexURL: indexURL, sessionIds: conversationIds) {
            let prompts = turns.compactMap { turn -> PromptRecord? in
                guard let prompt = GrokBuildTurns.userPrompt(fromBlob: turn.data) else { return nil }
                return PromptRecord(
                    conversationId: sessionId,
                    bubbleId: String(format: "turn-%06d", turn.index),
                    text: prompt.text,
                    createdAtMs: prompt.createdAtMs,
                    skills: PromptCatalog.skillMentions(in: prompt.text),
                    turnIndex: turn.index
                )
            }
            if !prompts.isEmpty { result[sessionId] = prompts }
        }

        let workerIds = conversationIds.subtracting(result.keys)
        if !workerIds.isEmpty, let blobsRoot = blobsRoot(indexURL: indexURL) {
            var briefs: [String: Set<GrokBuildTurns.WorkerPrompt>] = [:]
            for prompt in workerPrompts(blobsRoot: blobsRoot) where workerIds.contains(prompt.agentId) {
                briefs[prompt.agentId, default: []].insert(prompt)
            }
            for (agentId, prompts) in briefs {
                result[agentId] = prompts
                    .sorted { ($0.createdAtMs, $0.text) < ($1.createdAtMs, $1.text) }
                    .enumerated()
                    .map { index, prompt in
                        PromptRecord(
                            conversationId: agentId,
                            bubbleId: String(format: "brief-%06d", index),
                            text: prompt.text,
                            createdAtMs: prompt.createdAtMs,
                            skills: PromptCatalog.skillMentions(in: prompt.text),
                            turnIndex: index
                        )
                    }
            }
        }
        return result
    }

    /// Blobs are named by their SHA-256, so each one is parsed once.
    private static let parsedWorkerPrompts = OSAllocatedUnfairLock<[String: [GrokBuildTurns.WorkerPrompt]]>(initialState: [:])

    /// What Projects asked their workers, from the Project's cached tool calls.
    /// Workers' own turns are not cached on this Mac.
    private static func workerPrompts(blobsRoot: URL) -> [GrokBuildTurns.WorkerPrompt] {
        let fileManager = FileManager.default
        var hashes: [String: URL] = [:]
        for shard in (try? fileManager.contentsOfDirectory(atPath: blobsRoot.path)) ?? [] where shard.count == 2 {
            let shardURL = blobsRoot.appendingPathComponent(shard, isDirectory: true)
            for name in (try? fileManager.contentsOfDirectory(atPath: shardURL.path)) ?? [] where name.hasPrefix(shard) {
                hashes[name] = shardURL.appendingPathComponent(name)
            }
        }

        let cached = parsedWorkerPrompts.withLock { $0 }
        var parsed: [String: [GrokBuildTurns.WorkerPrompt]] = [:]
        for (hash, url) in hashes where cached[hash] == nil {
            guard let data = try? Data(contentsOf: url) else { continue }
            parsed[hash] = GrokBuildTurns.workerPrompts(fromStepBlob: data)
        }
        if !parsed.isEmpty {
            let fresh = parsed
            parsedWorkerPrompts.withLock { $0.merge(fresh) { current, _ in current } }
        }
        return hashes.keys.flatMap { cached[$0] ?? parsed[$0] ?? [] }
    }

    private static func blobsRoot(indexURL: URL) -> URL? {
        guard FileManager.default.fileExists(atPath: indexURL.path) else { return nil }
        var database: OpaquePointer?
        guard sqlite3_open_v2(indexURL.path, &database, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            return nil
        }
        defer { sqlite3_close(database) }
        guard let scope = metaValue(database: database, key: "cloud_scope") else { return nil }
        return indexURL.deletingLastPathComponent()
            .appendingPathComponent("cloud-blobs", isDirectory: true)
            .appendingPathComponent(scope, isDirectory: true)
    }

    private struct TurnBlob {
        let index: Int
        let data: Data
    }

    private static func userTurnTexts(indexURL: URL, projectsOnly: Bool) -> [String: [String]] {
        userTurnBlobs(indexURL: indexURL, projectsOnly: projectsOnly).mapValues { turns in
            turns.compactMap { GrokBuildTurns.userText(fromBlob: $0.data)?.text }
        }
    }

    /// User-turn blobs of cloud sessions, in turn order. Blobs live next to the
    /// index under `cloud-blobs/<cloud_scope>/<first two hex>/<sha256>`.
    private static func userTurnBlobs(
        indexURL: URL,
        sessionIds: Set<String>? = nil,
        projectsOnly: Bool = false
    ) -> [String: [TurnBlob]] {
        guard FileManager.default.fileExists(atPath: indexURL.path) else { return [:] }

        var database: OpaquePointer?
        guard sqlite3_open_v2(indexURL.path, &database, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            return [:]
        }
        defer { sqlite3_close(database) }

        guard let scope = metaValue(database: database, key: "cloud_scope") else { return [:] }
        let blobsRoot = indexURL.deletingLastPathComponent()
            .appendingPathComponent("cloud-blobs", isDirectory: true)
            .appendingPathComponent(scope, isDirectory: true)

        let query = """
        SELECT s.session_id, t.turn, t.user
        FROM sessions s JOIN turns t ON t.session = s.id
        WHERE s.host = 'cloud' AND (? = 0 OR s.project != 0)
        ORDER BY s.session_id, t.turn
        """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, query, -1, &statement, nil) == SQLITE_OK else {
            return [:]
        }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_int(statement, 1, projectsOnly ? 1 : 0)

        var result: [String: [TurnBlob]] = [:]
        while sqlite3_step(statement) == SQLITE_ROW {
            guard let sessionId = text(statement, 0),
                  sessionIds?.contains(sessionId) ?? true,
                  let hash = text(statement, 2),
                  hash.count == 64,
                  hash.allSatisfy(\.isHexDigit)
            else { continue }
            let url = blobsRoot
                .appendingPathComponent(String(hash.prefix(2)), isDirectory: true)
                .appendingPathComponent(hash)
            guard let data = try? Data(contentsOf: url) else { continue }
            result[sessionId, default: []].append(
                TurnBlob(index: Int(sqlite3_column_int(statement, 1)), data: data)
            )
        }
        return result
    }

    private static func metaValue(database: OpaquePointer?, key: String) -> String? {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, "SELECT value FROM meta WHERE key = ?", -1, &statement, nil) == SQLITE_OK else {
            return nil
        }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, key, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
        return text(statement, 0)
    }

    private static func text(_ statement: OpaquePointer?, _ column: Int32) -> String? {
        guard let cString = sqlite3_column_text(statement, column) else { return nil }
        let value = String(cString: cString).trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }
}
