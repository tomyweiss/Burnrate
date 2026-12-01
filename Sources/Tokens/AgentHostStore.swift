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
        return prompts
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
