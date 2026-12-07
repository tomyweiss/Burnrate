import Foundation
import SQLite3
import TokensCore

struct SessionMeta: Sendable, Hashable {
    let conversationId: String
    let name: String?
    let workspaceName: String?
    let workspaceFSPath: String?
    let isCloud: Bool
    let isArchived: Bool
    /// A Grok Build Project: the agent that assigns tasks to worker agents.
    let isProject: Bool
    let repoName: String?
    let branchName: String?
    /// Started by a Cursor Automation rather than by someone on this Mac.
    let isAutomation: Bool

    init(
        conversationId: String,
        name: String? = nil,
        workspaceName: String? = nil,
        workspaceFSPath: String? = nil,
        isCloud: Bool = false,
        isArchived: Bool = false,
        isProject: Bool = false,
        repoName: String? = nil,
        branchName: String? = nil,
        isAutomation: Bool = false
    ) {
        self.conversationId = conversationId
        self.name = name
        self.workspaceName = workspaceName
        self.workspaceFSPath = workspaceFSPath
        self.isCloud = isCloud || conversationId.hasPrefix("bc-")
        self.isArchived = isArchived
        self.isProject = isProject
        self.repoName = repoName
        self.branchName = branchName
        self.isAutomation = isAutomation
    }

    var displayName: String {
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !trimmed.isEmpty { return trimmed }
        if conversationId.hasPrefix("sand-subagent-") { return "Grok Bot task" }
        let short = conversationId.count > 8
            ? String(conversationId.prefix(8))
            : conversationId
        return "Session \(short)"
    }

    /// Extra subtitle: workspace for local, or `repo · branch` for cloud.
    var locationSubtitle: String? {
        if isCloud {
            var parts: [String] = []
            if let repoName, !repoName.isEmpty { parts.append(repoName) }
            if let branchName, !branchName.isEmpty { parts.append(branchName) }
            return parts.isEmpty ? nil : parts.joined(separator: " · ")
        }
        let workspace = workspaceName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return workspace.isEmpty ? nil : workspace
    }

    static func shortRepoName(from repoURL: String?) -> String? {
        guard var text = repoURL?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty
        else { return nil }
        for prefix in ["https://", "http://", "ssh://"] {
            if text.lowercased().hasPrefix(prefix) {
                text = String(text.dropFirst(prefix.count))
            }
        }
        if text.lowercased().hasPrefix("git@") {
            // git@github.com:org/repo.git
            if let colon = text.firstIndex(of: ":") {
                text = String(text[text.index(after: colon)...])
            }
        }
        if text.lowercased().hasPrefix("github.com/") {
            text = String(text.dropFirst("github.com/".count))
        }
        if text.hasSuffix(".git") {
            text = String(text.dropLast(4))
        }
        text = text.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return text.isEmpty ? nil : text
    }
}

struct LocalComposer: Sendable, Hashable {
    let meta: SessionMeta
    let updatedAtMs: Double
}

enum SessionCatalog {
    private static var ideDatabasePath: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(
                "Library/Application Support/Cursor/User/globalStorage/state.vscdb"
            )
    }

    /// Conversations Cursor has open locally, including ones not billed yet.
    ///
    /// Usage events lag the chat. A session updated inside the window still
    /// belongs on the list when its spend has not arrived.
    static func composersUpdated(
        fromMs: Double,
        toMs: Double,
        databasePath: URL = ideDatabasePath,
        agentHostDirectory: URL = AgentHostStore.sessionsDirectory
    ) -> [LocalComposer] {
        let headers = composerHeadersUpdated(fromMs: fromMs, toMs: toMs, databasePath: databasePath)
        let seen = Set(headers.map(\.meta.conversationId))
        let hosted = AgentHostStore.composersUpdated(
            fromMs: fromMs,
            toMs: toMs,
            directory: agentHostDirectory
        ).filter { !seen.contains($0.meta.conversationId) }
        return (headers + hosted).sorted { $0.updatedAtMs > $1.updatedAtMs }
    }

    private static func composerHeadersUpdated(
        fromMs: Double,
        toMs: Double,
        databasePath: URL
    ) -> [LocalComposer] {
        guard FileManager.default.fileExists(atPath: databasePath.path) else { return [] }

        var database: OpaquePointer?
        guard sqlite3_open_v2(
            databasePath.path,
            &database,
            SQLITE_OPEN_READONLY,
            nil
        ) == SQLITE_OK else {
            return []
        }
        defer { sqlite3_close(database) }

        let query = """
        SELECT composerId, lastUpdatedAt, isArchived, value
        FROM composerHeaders
        WHERE lastUpdatedAt >= ? AND lastUpdatedAt <= ? AND isSubagent = 0
        ORDER BY lastUpdatedAt DESC
        """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, query, -1, &statement, nil) == SQLITE_OK else {
            return []
        }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_int64(statement, 1, Int64(fromMs))
        sqlite3_bind_int64(statement, 2, Int64(toMs))

        var result: [LocalComposer] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            guard let idC = sqlite3_column_text(statement, 0) else { continue }
            let id = String(cString: idC)
            guard !id.isEmpty else { continue }
            let updatedAtMs = Double(sqlite3_column_int64(statement, 1))
            let archivedColumn = sqlite3_column_int(statement, 2) != 0
            let json = sqlite3_column_text(statement, 3).map { String(cString: $0) }
            let root = json.flatMap { raw -> [String: Any]? in
                guard let data = raw.data(using: .utf8) else { return nil }
                return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            }
            if boolValue(root?["isDraft"]) { continue }
            result.append(LocalComposer(
                meta: SessionMeta(
                    conversationId: id,
                    name: stringValue(root?["name"]),
                    workspaceName: workspaceName(from: root?["workspaceIdentifier"]),
                    workspaceFSPath: workspaceFSPath(from: root?["workspaceIdentifier"]),
                    isCloud: id.hasPrefix("bc-"),
                    isArchived: archivedColumn || boolValue(root?["isArchived"])
                ),
                updatedAtMs: updatedAtMs
            ))
        }
        return result
    }

    /// Resolve titles/workspaces for the given conversation IDs from local Cursor state.
    /// Checks the desktop IDE database, the agent host, CLI store.db files, the cloud
    /// agent cache, the Grok Build session index, then Project task boards.
    static func lookup(
        conversationIds: Set<String>,
        grokNames: [String: String] = [:],
        agentHostDirectory: URL = AgentHostStore.sessionsDirectory,
        grokBuildIndex: URL = GrokBuildStore.searchIndexURL,
        grokBuildTasks: URL = GrokBuildStore.trackedTasksURL,
        agentHostLinks: URL = AgentHostStore.subagentLinksURL,
        cloudTitles: [String: CloudAgentInfo.Title] = CloudAgentTitleSync.savedTitles()
    ) -> [String: SessionMeta] {
        guard !conversationIds.isEmpty else { return [:] }

        var result = lookupIDE(conversationIds: conversationIds)

        let needsCLI = conversationIds.filter { result[$0]?.name == nil }
        if !needsCLI.isEmpty {
            let cliResults = lookupCLI(conversationIds: Set(needsCLI))
            for (id, meta) in cliResults {
                if meta.name != nil {
                    result[id] = meta
                }
            }
        }

        let linkedSubagents = AgentHostStore.linkedSubagents(url: agentHostLinks)
        for id in conversationIds {
            guard let host = AgentHostStore.meta(sessionId: id, directory: agentHostDirectory),
                  let title = host.title ?? linkedSubagents[id]?.title
            else { continue }
            let existing = result[id] ?? SessionMeta(conversationId: id)
            result[id] = SessionMeta(
                conversationId: id,
                name: title,
                workspaceName: host.workspaceName ?? existing.workspaceName,
                workspaceFSPath: host.workspacePath ?? existing.workspaceFSPath,
                isCloud: existing.isCloud,
                isArchived: host.isArchived || existing.isArchived,
                repoName: existing.repoName,
                branchName: existing.branchName
            )
        }

        let cloud = lookupCloudAgents(conversationIds: conversationIds)
        for (id, cloudMeta) in cloud {
            if let existing = result[id] {
                result[id] = SessionMeta(
                    conversationId: id,
                    name: cloudMeta.name ?? existing.name,
                    workspaceName: existing.workspaceName,
                    workspaceFSPath: existing.workspaceFSPath,
                    isCloud: true,
                    isArchived: cloudMeta.isArchived || existing.isArchived,
                    repoName: cloudMeta.repoName ?? existing.repoName,
                    branchName: cloudMeta.branchName ?? existing.branchName
                )
            } else {
                result[id] = cloudMeta
            }
        }

        let indexed = GrokBuildStore.sessions(conversationIds: conversationIds, indexURL: grokBuildIndex)
        for (id, entry) in indexed {
            let existing = result[id] ?? SessionMeta(conversationId: id)
            let isCloud = existing.isCloud || entry.isCloud
            let localPath = isCloud ? nil : entry.workspace
            result[id] = SessionMeta(
                conversationId: id,
                name: existing.name ?? entry.title,
                workspaceName: existing.workspaceName
                    ?? localPath.map { URL(fileURLWithPath: $0).lastPathComponent },
                workspaceFSPath: existing.workspaceFSPath ?? localPath,
                isCloud: isCloud,
                isArchived: existing.isArchived,
                isProject: existing.isProject || entry.isProject,
                repoName: existing.repoName ?? (isCloud ? entry.workspace : nil),
                branchName: existing.branchName ?? entry.branchName
            )
        }

        for (id, worker) in GrokBuildStore.projectWorkers(tasksURL: grokBuildTasks, indexURL: grokBuildIndex)
        where conversationIds.contains(id) {
            let existing = result[id] ?? SessionMeta(conversationId: id)
            guard existing.name == nil, let taskTitle = worker.taskTitle else { continue }
            result[id] = SessionMeta(
                conversationId: id,
                name: taskTitle,
                workspaceName: existing.workspaceName,
                workspaceFSPath: existing.workspaceFSPath,
                isCloud: existing.isCloud,
                isArchived: existing.isArchived,
                isProject: existing.isProject,
                repoName: existing.repoName,
                branchName: existing.branchName
            )
        }

        for id in conversationIds where result[id] == nil {
            result[id] = SessionMeta(conversationId: id)
        }

        for id in conversationIds {
            let grokName = grokNames[id]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !grokName.isEmpty else { continue }
            let existing = result[id] ?? SessionMeta(conversationId: id)
            let current = existing.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard current.isEmpty else { continue }
            result[id] = SessionMeta(
                conversationId: id,
                name: grokName,
                workspaceName: existing.workspaceName,
                workspaceFSPath: existing.workspaceFSPath,
                isCloud: existing.isCloud,
                isArchived: existing.isArchived,
                isProject: existing.isProject,
                repoName: existing.repoName,
                branchName: existing.branchName
            )
        }

        // Ensure bc-* ids are marked cloud even when Cursor has not cached metadata yet.
        for id in conversationIds where id.hasPrefix("bc-") {
            if let existing = result[id], !existing.isCloud {
                result[id] = SessionMeta(
                    conversationId: id,
                    name: existing.name,
                    workspaceName: existing.workspaceName,
                    workspaceFSPath: existing.workspaceFSPath,
                    isCloud: true,
                    isArchived: existing.isArchived,
                    isProject: existing.isProject,
                    repoName: existing.repoName,
                    branchName: existing.branchName
                )
            }
        }

        for id in conversationIds {
            guard let title = cloudTitles[id], let existing = result[id],
                  (existing.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "").isEmpty
            else { continue }
            result[id] = SessionMeta(
                conversationId: id,
                name: title.name,
                workspaceName: existing.workspaceName,
                workspaceFSPath: existing.workspaceFSPath,
                isCloud: true,
                isArchived: existing.isArchived,
                isProject: existing.isProject,
                repoName: existing.repoName,
                branchName: existing.branchName,
                isAutomation: title.isAutomation
            )
        }

        return result
    }

    // MARK: - IDE (desktop) lookup

    private static func lookupIDE(conversationIds: Set<String>) -> [String: SessionMeta] {
        guard FileManager.default.fileExists(atPath: ideDatabasePath.path) else { return [:] }

        var database: OpaquePointer?
        guard sqlite3_open_v2(
            ideDatabasePath.path,
            &database,
            SQLITE_OPEN_READONLY,
            nil
        ) == SQLITE_OK else {
            return [:]
        }
        defer { sqlite3_close(database) }

        var result: [String: SessionMeta] = [:]

        if let headersJSON = readItemValue(database: database, key: "composer.composerHeaders"),
           let data = headersJSON.data(using: .utf8),
           let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let composers = root["allComposers"] as? [[String: Any]] {
            for composer in composers {
                guard let id = composer["composerId"] as? String,
                      conversationIds.contains(id)
                else { continue }
                result[id] = SessionMeta(
                    conversationId: id,
                    name: stringValue(composer["name"]),
                    workspaceName: workspaceName(from: composer["workspaceIdentifier"]),
                    workspaceFSPath: workspaceFSPath(from: composer["workspaceIdentifier"]),
                    isCloud: id.hasPrefix("bc-"),
                    isArchived: boolValue(composer["isArchived"])
                )
            }
        }

        let missing = conversationIds.subtracting(result.keys)
        for id in missing {
            let key = "composerData:\(id)"
            guard let json = readDiskKVValue(database: database, key: key),
                  let data = json.data(using: .utf8),
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else {
                continue
            }
            result[id] = SessionMeta(
                conversationId: id,
                name: stringValue(root["name"]),
                workspaceName: workspaceName(from: root["workspaceIdentifier"]),
                workspaceFSPath: workspaceFSPath(from: root["workspaceIdentifier"]),
                isCloud: id.hasPrefix("bc-"),
                isArchived: boolValue(root["isArchived"])
            )
        }

        return result
    }

    // MARK: - Cloud agent repository

    private static func lookupCloudAgents(conversationIds: Set<String>) -> [String: SessionMeta] {
        guard FileManager.default.fileExists(atPath: ideDatabasePath.path) else { return [:] }

        var database: OpaquePointer?
        guard sqlite3_open_v2(
            ideDatabasePath.path,
            &database,
            SQLITE_OPEN_READONLY,
            nil
        ) == SQLITE_OK else {
            return [:]
        }
        defer { sqlite3_close(database) }

        let query = "SELECT value FROM ItemTable WHERE key LIKE 'cloudAgentRepository.agents.%'"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, query, -1, &statement, nil) == SQLITE_OK else {
            return [:]
        }
        defer { sqlite3_finalize(statement) }

        var result: [String: SessionMeta] = [:]
        while sqlite3_step(statement) == SQLITE_ROW {
            guard let cString = sqlite3_column_text(statement, 0) else { continue }
            let json = String(cString: cString)
            guard let data = json.data(using: .utf8),
                  let agents = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]]
            else { continue }

            for agent in agents {
                guard let bcId = stringValue(agent["bcId"]),
                      conversationIds.contains(bcId)
                else { continue }
                result[bcId] = SessionMeta(
                    conversationId: bcId,
                    name: stringValue(agent["name"]),
                    workspaceName: nil,
                    isCloud: true,
                    isArchived: boolValue(agent["isArchived"]),
                    repoName: SessionMeta.shortRepoName(from: stringValue(agent["repoUrl"])),
                    branchName: stringValue(agent["branchName"])
                )
            }
        }
        return result
    }

    // MARK: - CLI lookup

    private static func lookupCLI(conversationIds: Set<String>) -> [String: SessionMeta] {
        var result: [String: SessionMeta] = [:]
        for conversationId in conversationIds {
            guard let dbURL = CLIChatStore.storeURL(for: conversationId) else { continue }
            if let meta = readCLIStoreMeta(conversationId: conversationId, dbPath: dbURL) {
                result[conversationId] = meta
            }
        }
        return result
    }

    private static func readCLIStoreMeta(
        conversationId: String,
        dbPath: URL
    ) -> SessionMeta? {
        guard FileManager.default.fileExists(atPath: dbPath.path) else { return nil }

        var database: OpaquePointer?
        guard sqlite3_open_v2(
            dbPath.path, &database, SQLITE_OPEN_READONLY, nil
        ) == SQLITE_OK else { return nil }
        defer { sqlite3_close(database) }

        let query = "SELECT value FROM meta LIMIT 1"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, query, -1, &statement, nil) == SQLITE_OK
        else { return nil }
        defer { sqlite3_finalize(statement) }

        guard sqlite3_step(statement) == SQLITE_ROW,
              let cString = sqlite3_column_text(statement, 0)
        else { return nil }

        let hex = String(cString: cString)
        guard let jsonData = dataFromHex(hex),
              let json = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any]
        else { return nil }

        return SessionMeta(
            conversationId: conversationId,
            name: stringValue(json["name"]),
            workspaceName: nil,
            isCloud: conversationId.hasPrefix("bc-")
        )
    }

    private static func dataFromHex(_ hex: String) -> Data? {
        let chars = Array(hex)
        guard chars.count % 2 == 0 else { return nil }
        var data = Data(capacity: chars.count / 2)
        for i in stride(from: 0, to: chars.count, by: 2) {
            guard let byte = UInt8(String(chars[i ... i + 1]), radix: 16) else { return nil }
            data.append(byte)
        }
        return data
    }

    private static func stringValue(_ value: Any?) -> String? {
        guard let text = value as? String else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func boolValue(_ value: Any?) -> Bool {
        if let flag = value as? Bool { return flag }
        if let number = value as? NSNumber { return number.boolValue }
        return false
    }

    private static func workspaceFSPath(from value: Any?) -> String? {
        guard let dict = value as? [String: Any],
              let uri = dict["uri"] as? [String: Any]
        else { return nil }
        if let fsPath = uri["fsPath"] as? String, !fsPath.isEmpty {
            return fsPath
        }
        if let path = uri["path"] as? String, !path.isEmpty {
            return path
        }
        return nil
    }

    private static func workspaceName(from value: Any?) -> String? {
        guard let fsPath = workspaceFSPath(from: value) else { return nil }
        return URL(fileURLWithPath: fsPath).lastPathComponent
    }

    private static func readItemValue(database: OpaquePointer?, key: String) -> String? {
        let query = "SELECT value FROM ItemTable WHERE key = ?"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, query, -1, &statement, nil) == SQLITE_OK else {
            return nil
        }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, key, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        guard sqlite3_step(statement) == SQLITE_ROW,
              let cString = sqlite3_column_text(statement, 0)
        else {
            return nil
        }
        return String(cString: cString)
    }

    private static func readDiskKVValue(database: OpaquePointer?, key: String) -> String? {
        let query = "SELECT value FROM cursorDiskKV WHERE key = ?"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, query, -1, &statement, nil) == SQLITE_OK else {
            return nil
        }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, key, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        guard sqlite3_step(statement) == SQLITE_ROW,
              let cString = sqlite3_column_text(statement, 0)
        else {
            return nil
        }
        return String(cString: cString)
    }
}
