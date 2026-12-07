import Foundation
import SQLite3
import TokensCore

/// Reads Cursor's agent-host sessions (`~/.grok/agent-host-daemon/sessions`).
///
/// Best effort and read-only. A missing directory or a locked database yields
/// nothing, the same way a chat that was never cached locally does.
enum AgentHostStore {
    static var sessionsDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".grok/agent-host-daemon/sessions")
    }

    static var projectsDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".grok/agent-host-daemon/projects")
    }

    static var subagentLinksURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Cursor/molten/subagent-links.json")
    }

    static func meta(
        sessionId: String,
        directory: URL = sessionsDirectory
    ) -> AgentHostTranscript.Meta? {
        let url = directory
            .appendingPathComponent(sessionId, isDirectory: true)
            .appendingPathComponent("meta.json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        return AgentHostTranscript.parseMeta(data)
    }

    static func prompts(
        sessionId: String,
        directory: URL = sessionsDirectory
    ) -> [PromptRecord] {
        let databaseURL = directory
            .appendingPathComponent(sessionId, isDirectory: true)
            .appendingPathComponent("session.sqlite")
        guard FileManager.default.fileExists(atPath: databaseURL.path) else { return [] }

        var database: OpaquePointer?
        guard sqlite3_open_v2(databaseURL.path, &database, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            return []
        }
        defer { sqlite3_close(database) }

        let pointers = promptPointers(database: database)
        guard !pointers.isEmpty else { return [] }

        var prompts: [PromptRecord] = []
        for pointer in pointers {
            guard let blob = blobData(database: database, hex: pointer.hex),
                  let prompt = AgentHostTranscript.userPrompt(fromBlob: blob)
            else { continue }
            prompts.append(PromptRecord(
                conversationId: sessionId,
                bubbleId: pointer.index,
                text: prompt.text,
                createdAtMs: prompt.createdAtMs,
                skills: PromptCatalog.skillMentions(in: prompt.text),
                turnIndex: pointer.turnIndex
            ))
        }
        if let boundary = prompts.lastIndex(where: { AgentHostTranscript.isSideChatBoundary($0.text) }) {
            prompts.removeSubrange(...boundary)
        }
        return prompts
    }

    /// Titles and parents Grok Build keeps for Task subagents, whose own
    /// `meta.json` has neither.
    static func linkedSubagents(url: URL = subagentLinksURL) -> [String: AgentHostTranscript.SubagentLink] {
        guard let data = try? Data(contentsOf: url) else { return [:] }
        return AgentHostTranscript.subagentLinks(fromJSON: data)
    }

    /// Subagent and side chat transcripts are filed under their parent:
    /// `projects/<workspace>/agent-transcripts/<parent>/subagents/<child>.jsonl`.
    static func transcriptParents(projectsDirectory: URL = projectsDirectory) -> [String: String] {
        let fileManager = FileManager.default
        func children(_ url: URL) -> [String] {
            (try? fileManager.contentsOfDirectory(atPath: url.path)) ?? []
        }
        var parents: [String: String] = [:]
        for project in children(projectsDirectory) {
            let transcripts = projectsDirectory
                .appendingPathComponent(project, isDirectory: true)
                .appendingPathComponent("agent-transcripts", isDirectory: true)
            for parent in children(transcripts) {
                let subagents = transcripts
                    .appendingPathComponent(parent, isDirectory: true)
                    .appendingPathComponent("subagents", isDirectory: true)
                for file in children(subagents) where file.hasSuffix(".jsonl") {
                    let child = String(file.dropLast(".jsonl".count))
                    if child != parent, parents[child] == nil {
                        parents[child] = parent
                    }
                }
            }
        }
        return parents
    }

    /// Parents of agent-host subagents and side chats.
    static func subagentParents(
        linksURL: URL = subagentLinksURL,
        projectsDirectory: URL = projectsDirectory
    ) -> [String: String] {
        var parents = transcriptParents(projectsDirectory: projectsDirectory)
        for (child, link) in linkedSubagents(url: linksURL) {
            parents[child] = link.parentId
        }
        return parents
    }

    /// Sessions whose `meta.json` `updatedAtMs` falls in the window.
    /// File modification time is not used: a host migration rewrites every meta.
    static func composersUpdated(
        fromMs: Double,
        toMs: Double,
        directory: URL = sessionsDirectory
    ) -> [LocalComposer] {
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        let urls: [URL]
        do {
            urls = try FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            )
        } catch {
            return []
        }

        var result: [LocalComposer] = []
        for url in urls {
            guard let meta = meta(sessionId: url.lastPathComponent, directory: directory),
                  meta.updatedAtMs >= fromMs,
                  meta.updatedAtMs <= toMs
            else { continue }
            result.append(LocalComposer(
                meta: SessionMeta(
                    conversationId: url.lastPathComponent,
                    name: meta.title,
                    workspaceName: meta.workspaceName,
                    workspaceFSPath: meta.workspacePath,
                    isArchived: meta.isArchived
                ),
                updatedAtMs: meta.updatedAtMs
            ))
        }
        return result.sorted { $0.updatedAtMs > $1.updatedAtMs }
    }

    private struct PromptPointer {
        let index: String
        let turnIndex: Int
        let hex: String
    }

    private static func promptPointers(database: OpaquePointer?) -> [PromptPointer] {
        let query = """
        SELECT key, hex(value)
        FROM cursorDiskKV
        WHERE key >= 'agentHost:prompt:' AND key < 'agentHost:prompt;'
        ORDER BY key
        """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, query, -1, &statement, nil) == SQLITE_OK else {
            return []
        }
        defer { sqlite3_finalize(statement) }

        var pointers: [PromptPointer] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            guard let keyC = sqlite3_column_text(statement, 0),
                  let hexC = sqlite3_column_text(statement, 1)
            else { continue }
            let key = String(cString: keyC)
            let hex = String(cString: hexC).lowercased()
            guard hex.count == 64 else { continue }
            let index = String(key.dropFirst("agentHost:prompt:".count))
            pointers.append(PromptPointer(
                index: index,
                turnIndex: Int(index) ?? pointers.count,
                hex: hex
            ))
        }
        return pointers
    }

    private static func blobData(database: OpaquePointer?, hex: String) -> Data? {
        let query = "SELECT value FROM cursorDiskKV WHERE key = ?"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, query, -1, &statement, nil) == SQLITE_OK else {
            return nil
        }
        defer { sqlite3_finalize(statement) }

        let key = "agentKv:blob:\(hex)"
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(statement, 1, key, -1, transient)
        guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
        let byteCount = Int(sqlite3_column_bytes(statement, 0))
        guard byteCount > 0, let bytes = sqlite3_column_blob(statement, 0) else { return nil }
        return Data(bytes: bytes, count: byteCount)
    }
}
