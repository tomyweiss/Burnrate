import Foundation
import SQLite3
import Testing
@testable import Tokens
@testable import TokensCore

@Test func subagentLinksReadParentAndTitle() {
    let links = AgentHostTranscript.subagentLinks(fromJSON: Data("""
    {
      "child-1": {"parentId": "parent-1", "title": " Rebase the branch "},
      "child-2": {"parentId": "parent-1"},
      "loop": {"parentId": "loop"},
      "broken": {"title": "No parent"}
    }
    """.utf8))
    #expect(links == [
        "child-1": .init(parentId: "parent-1", title: "Rebase the branch"),
        "child-2": .init(parentId: "parent-1", title: nil)
    ])
    #expect(AgentHostTranscript.subagentLinks(fromJSON: Data("[]".utf8)).isEmpty)
}

@Test func sideChatsAndTaskSubagentsLinkToTheirParentChat() throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("agent-host-links-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let projects = root.appendingPathComponent("projects", isDirectory: true)
    let subagents = projects
        .appendingPathComponent("Users-tom-tokens/agent-transcripts/parent-chat/subagents", isDirectory: true)
    try FileManager.default.createDirectory(at: subagents, withIntermediateDirectories: true)
    for child in ["side-chat", "task-child", "parent-chat"] {
        try Data().write(to: subagents.appendingPathComponent("\(child).jsonl"))
    }
    try Data().write(to: subagents.appendingPathComponent("notes.txt"))

    let links = root.appendingPathComponent("subagent-links.json")
    try Data("""
    {"task-child": {"parentId": "other-parent", "title": "Fix lint"},
     "linked-only": {"parentId": "parent-chat", "title": "Update docs"}}
    """.utf8).write(to: links)

    #expect(AgentHostStore.transcriptParents(projectsDirectory: projects) == [
        "side-chat": "parent-chat",
        "task-child": "parent-chat"
    ])
    #expect(AgentHostStore.subagentParents(linksURL: links, projectsDirectory: projects) == [
        "side-chat": "parent-chat",
        "task-child": "other-parent",
        "linked-only": "parent-chat"
    ])
    #expect(PromptCatalog.subagentParents(
        conversationIds: ["side-chat", "linked-only", "unrelated"],
        agentHostLinks: links,
        agentHostProjects: projects
    ) == [
        "side-chat": "parent-chat",
        "linked-only": "parent-chat"
    ])
}

@Test func taskSubagentsTakeTheirTitleFromTheLinks() throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("agent-host-titles-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let session = root.appendingPathComponent("sessions/task-child", isDirectory: true)
    try FileManager.default.createDirectory(at: session, withIntermediateDirectories: true)
    try Data(#"{"updatedAtMs": 5000, "isArchived": false, "workspacePaths": ["/work/app"]}"#.utf8)
        .write(to: session.appendingPathComponent("meta.json"))
    let links = root.appendingPathComponent("subagent-links.json")
    try Data(#"{"task-child": {"parentId": "parent-chat", "title": "Fix lint"}}"#.utf8).write(to: links)

    let named = SessionCatalog.lookup(
        conversationIds: ["task-child"],
        agentHostDirectory: root.appendingPathComponent("sessions", isDirectory: true),
        agentHostLinks: links
    )
    #expect(named["task-child"]?.name == "Fix lint")
    #expect(named["task-child"]?.workspaceName == "app")
}

@Test func sideChatPromptsStartAfterTheInheritedHistory() throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("agent-host-side-\(UUID().uuidString)", isDirectory: true)
    let session = root.appendingPathComponent("side-chat", isDirectory: true)
    try FileManager.default.createDirectory(at: session, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }

    try createPromptDatabase(at: session.appendingPathComponent("session.sqlite"), texts: [
        "<user_query>what was the issue?</user_query>",
        "<side_chat_boundary>\\nSide chat boundary.\\n</side_chat_boundary>",
        "<user_query>Open a new PR for Grok Bot</user_query>"
    ])
    #expect(AgentHostStore.prompts(sessionId: "side-chat", directory: root).map(\.text) == [
        "Open a new PR for Grok Bot"
    ])
}

private func createPromptDatabase(at url: URL, texts: [String]) throws {
    var database: OpaquePointer?
    guard sqlite3_open(url.path, &database) == SQLITE_OK else { throw PromptDatabaseError.failed }
    defer { sqlite3_close(database) }
    guard sqlite3_exec(
        database,
        "CREATE TABLE cursorDiskKV (key TEXT UNIQUE ON CONFLICT REPLACE, value BLOB);",
        nil, nil, nil
    ) == SQLITE_OK else { throw PromptDatabaseError.failed }

    func insert(key: String, value: Data) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(
            database, "INSERT INTO cursorDiskKV (key, value) VALUES (?, ?)", -1, &statement, nil
        ) == SQLITE_OK else { throw PromptDatabaseError.failed }
        defer { sqlite3_finalize(statement) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(statement, 1, key, -1, transient)
        _ = value.withUnsafeBytes { raw in
            sqlite3_bind_blob(statement, 2, raw.baseAddress, Int32(value.count), transient)
        }
        guard sqlite3_step(statement) == SQLITE_DONE else { throw PromptDatabaseError.failed }
    }

    for (index, text) in texts.enumerated() {
        let digest = Data(repeating: UInt8(index + 1), count: 32)
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        try insert(key: String(format: "agentHost:prompt:%012d", index), value: digest)
        try insert(
            key: "agentKv:blob:\(hex)",
            value: Data(#"{"role":"user","content":[{"type":"text","text":"\#(text)"}]}"#.utf8)
        )
    }
}

private enum PromptDatabaseError: Error {
    case failed
}
