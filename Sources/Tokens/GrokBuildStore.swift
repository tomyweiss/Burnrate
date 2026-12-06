import Foundation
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
    static func projectWorkers(tasksURL: URL = trackedTasksURL) -> [String: GrokBuildProjects.Worker] {
        guard let data = try? Data(contentsOf: tasksURL) else { return [:] }
        return GrokBuildProjects.workers(fromTrackedTasks: data)
    }

    private static func text(_ statement: OpaquePointer?, _ column: Int32) -> String? {
        guard let cString = sqlite3_column_text(statement, column) else { return nil }
        let value = String(cString: cString).trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }
}
