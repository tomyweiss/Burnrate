import Foundation
import SQLite3
import Testing
@testable import Tokens
@testable import TokensCore

@Test func projectTaskLinksMapWorkersToTheirProject() {
    let data = Data("""
    {
      "version": 1,
      "accounts": {
        "299859608": {
          "usedAtMs": 1,
          "slots": {
            "bc-project": {
              "atMs": 1,
              "value": {
                "version": 1,
                "view": {
                  "keyPrefix": "SCB",
                  "tasks": [
                    {"number": 6, "title": "Phase 3 decisions", "links": [
                      {"kind": "pr", "url": "https://github.com/o/r/pull/1"},
                      {"kind": "agent", "agentId": "bc-worker-b"},
                      {"kind": "agent", "agentId": "bc-project"},
                      {"kind": "agent", "agentId": "bc-worker-a"}
                    ]},
                    {"number": 5, "title": " Local agent context ", "links": [{"kind": "agent", "agentId": " bc-worker-a "}]},
                    {"number": 7, "links": []}
                  ]
                }
              }
            },
            "bc-other": {"atMs": 1, "value": {"view": {"tasks": [
              {"links": [{"kind": "agent", "agentId": "bc-worker-c"}]}
            ]}}}
          }
        }
      }
    }
    """.utf8)

    let workers = GrokBuildProjects.workers(fromTrackedTasks: data)
    #expect(workers == [
        "bc-worker-a": .init(projectId: "bc-project", taskTitle: "SCB-5 Local agent context"),
        "bc-worker-b": .init(projectId: "bc-project", taskTitle: "SCB-6 Phase 3 decisions"),
        "bc-worker-c": .init(projectId: "bc-other", taskTitle: nil)
    ])
    #expect(GrokBuildProjects.workers(fromTrackedTasks: Data("[]".utf8)).isEmpty)
}

@Test func firstBranchSkipsBlankLines() {
    #expect(GrokBuildProjects.firstBranch("\nfeat-a\nfeat-b") == "feat-a")
    #expect(GrokBuildProjects.firstBranch("") == nil)
    #expect(GrokBuildProjects.firstBranch(nil) == nil)
}

@Test func grokBuildIndexNamesProjectsAndCloudAgents() throws {
    let index = FileManager.default.temporaryDirectory
        .appendingPathComponent("burnrate-grok-index-\(UUID().uuidString).sqlite")
    defer { try? FileManager.default.removeItem(at: index) }
    try createSearchIndex(at: index, rows: [
        ("bc-project", "cloud", "Single Click BYOC", 1, "drift-team/drift", ""),
        ("bc-agent", "cloud", "Fix scan vulns", 0, "drift-team/drift", "feat-scan\nfeat-other"),
        ("local-chat", "local", "Panel layout", 0, "/work/tokens", "main")
    ])

    let sessions = GrokBuildStore.sessions(
        conversationIds: ["bc-project", "bc-agent", "local-chat", "missing"],
        indexURL: index
    )
    #expect(sessions["bc-project"] == GrokBuildStore.IndexedSession(
        title: "Single Click BYOC",
        isCloud: true,
        isProject: true,
        workspace: "drift-team/drift",
        branchName: nil
    ))
    #expect(sessions["bc-agent"]?.branchName == "feat-scan")
    #expect(sessions["missing"] == nil)

    let tasks = FileManager.default.temporaryDirectory
        .appendingPathComponent("burnrate-grok-tasks-\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: tasks) }
    try Data("""
    {"accounts": {"1": {"slots": {"bc-project": {"value": {"view": {"keyPrefix": "SCB", "tasks": [
      {"number": 5, "title": "Local agent context", "links": [{"kind": "agent", "agentId": "bc-worker"}]},
      {"number": 6, "title": "Renamed", "links": [{"kind": "agent", "agentId": "bc-agent"}]}
    ]}}}}}}}
    """.utf8).write(to: tasks)

    let catalog = SessionCatalog.lookup(
        conversationIds: ["bc-project", "bc-agent", "local-chat", "bc-worker"],
        agentHostDirectory: FileManager.default.temporaryDirectory
            .appendingPathComponent("burnrate-no-agent-host-\(UUID().uuidString)"),
        grokBuildIndex: index,
        grokBuildTasks: tasks
    )
    #expect(catalog["bc-worker"]?.name == "SCB-5 Local agent context")
    #expect(catalog["bc-agent"]?.name == "Fix scan vulns")
    let project = try #require(catalog["bc-project"])
    #expect(project.name == "Single Click BYOC")
    #expect(project.isProject)
    #expect(project.isCloud)
    #expect(project.repoName == "drift-team/drift")
    #expect(project.locationSubtitle == "drift-team/drift")

    #expect(catalog["bc-agent"]?.isProject == false)
    #expect(catalog["bc-agent"]?.locationSubtitle == "drift-team/drift · feat-scan")

    let local = try #require(catalog["local-chat"])
    #expect(local.isCloud == false)
    #expect(local.repoName == nil)
    #expect(local.workspaceName == "tokens")
}

@Test func projectFlagSurvivesEnrichment() {
    let session = SessionUsage(
        conversationId: "bc-project",
        name: nil,
        workspaceName: nil,
        isCloud: true,
        isArchived: false,
        repoName: nil,
        branchName: nil,
        ownCostCents: 10,
        costCents: 40,
        inputTokens: 0,
        outputTokens: 0,
        cacheReadTokens: 0,
        cacheWriteTokens: 0,
        eventCount: 2,
        lastTimestampMs: 0,
        models: [],
        parentConversationId: nil,
        childConversationIds: ["bc-worker"]
    ).enriched(with: SessionMeta(
        conversationId: "bc-project",
        name: "Single Click BYOC",
        isProject: true,
        repoName: "drift-team/drift"
    ))

    #expect(session.isProject)
    #expect(session.displayName == "Single Click BYOC")
    #expect(session.locationSubtitle == "drift-team/drift")
}

private func createSearchIndex(
    at url: URL,
    rows: [(id: String, host: String, title: String, project: Int, workspace: String, branches: String)]
) throws {
    var database: OpaquePointer?
    guard sqlite3_open(url.path, &database) == SQLITE_OK else { throw IndexTestError.openFailed }
    defer { sqlite3_close(database) }

    let schema = """
    CREATE TABLE sessions (
      id INTEGER PRIMARY KEY,
      session_id TEXT NOT NULL UNIQUE,
      host TEXT NOT NULL,
      root TEXT NOT NULL,
      title TEXT NOT NULL,
      updated_at INTEGER NOT NULL,
      workspace TEXT NOT NULL,
      project INTEGER NOT NULL,
      pr_url TEXT NOT NULL,
      side_chat INTEGER NOT NULL,
      branches TEXT NOT NULL
    );
    """
    guard sqlite3_exec(database, schema, nil, nil, nil) == SQLITE_OK else { throw IndexTestError.createFailed }

    let insert = """
    INSERT INTO sessions (session_id, host, root, title, updated_at, workspace, project, pr_url, side_chat, branches)
    VALUES (?, ?, '', ?, 0, ?, ?, '', 0, ?)
    """
    let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    for row in rows {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, insert, -1, &statement, nil) == SQLITE_OK else {
            throw IndexTestError.insertFailed
        }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, row.id, -1, transient)
        sqlite3_bind_text(statement, 2, row.host, -1, transient)
        sqlite3_bind_text(statement, 3, row.title, -1, transient)
        sqlite3_bind_text(statement, 4, row.workspace, -1, transient)
        sqlite3_bind_int(statement, 5, Int32(row.project))
        sqlite3_bind_text(statement, 6, row.branches, -1, transient)
        guard sqlite3_step(statement) == SQLITE_DONE else { throw IndexTestError.insertFailed }
    }
}

private enum IndexTestError: Error {
    case openFailed
    case createFailed
    case insertFailed
}
