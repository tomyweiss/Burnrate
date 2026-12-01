import Foundation
import SQLite3
import Testing
@testable import Tokens
@testable import TokensCore

@Test func agentHostMetaReadsTitleWorkspaceAndUpdateTime() throws {
    let meta = try #require(AgentHostTranscript.parseMeta(Data("""
    {
      "title": " Cursor information extraction issues ",
      "isArchived": false,
      "updatedAtMs": 1796134878765,
      "workspacePaths": ["/Users/tom/workspace/tokens", "/other"]
    }
    """.utf8)))

    #expect(meta.title == "Cursor information extraction issues")
    #expect(meta.workspacePath == "/Users/tom/workspace/tokens")
    #expect(meta.workspaceName == "tokens")
    #expect(meta.isArchived == false)
    #expect(meta.updatedAtMs == 1_796_134_878_765)
}

@Test func agentHostPromptReadsUserQueryAndSkipsInjectedContext() throws {
    let wrapped = AgentHostTranscript.userPrompt(fromBlob: Data("""
    {"role":"user","content":[{"type":"text","text":"<timestamp>Tuesday, Dec 1, 2026, 4:14 PM (UTC+2)</timestamp>\\n<user_query>\\nfix the panel\\n</user_query>"}]}
    """.utf8))
    let prompt = try #require(wrapped)
    #expect(prompt.text == "fix the panel")
    #expect(prompt.createdAtMs > 0)

    let plain = AgentHostTranscript.userPrompt(fromBlob: Data("""
    {"role":"user","content":"ship the changelog"}
    """.utf8))
    #expect(plain?.text == "ship the changelog")

    let injected = AgentHostTranscript.userPrompt(fromBlob: Data("""
    {"role":"user","content":"<user_info>\\nOS Version: darwin\\n</user_info>"}
    """.utf8))
    #expect(injected == nil)

    let mixed = AgentHostTranscript.userPrompt(fromBlob: Data("""
    {"role":"user","content":[{"type":"text","text":"<open_and_recently_viewed_files>\\nx\\n</open_and_recently_viewed_files>"},{"type":"text","text":"<system_reminder>\\nstay quiet\\n</system_reminder>"},{"type":"text","text":"<user_query>\\nAdd a row\\n</user_query>"}]}
    """.utf8))
    #expect(mixed?.text == "Add a row")

    let assistant = AgentHostTranscript.userPrompt(fromBlob: Data("""
    {"role":"assistant","content":[{"type":"text","text":"<user_query>no</user_query>"}]}
    """.utf8))
    #expect(assistant == nil)
}

@Test func agentHostStoreReadsPromptsAndRecentSessions() throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("agent-host-\(UUID().uuidString)")
    let session = root.appendingPathComponent("session-1", isDirectory: true)
    try FileManager.default.createDirectory(at: session, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }

    let meta: [String: Any] = [
        "title": "Bucket calculation",
        "updatedAtMs": 5_000,
        "isArchived": false,
        "workspacePaths": ["/work/tokens"]
    ]
    try JSONSerialization.data(withJSONObject: meta).write(to: session.appendingPathComponent("meta.json"))

    let blob = Data("""
    {"role":"user","content":[{"type":"text","text":"<user_query>run /loop</user_query>"}]}
    """.utf8)
    let digest = Data(repeating: 0xAB, count: 32)
    try createAgentHostDatabase(
        at: session.appendingPathComponent("session.sqlite"),
        promptHex: digest.map { String(format: "%02x", $0) }.joined(),
        blob: blob
    )

    let prompts = AgentHostStore.prompts(sessionId: "session-1", directory: root)
    let prompt = try #require(prompts.first)
    #expect(prompt.text == "run /loop")
    #expect(prompt.skills == ["loop"])

    let recent = AgentHostStore.composersUpdated(fromMs: 1_000, toMs: 9_000, directory: root)
    #expect(recent.map(\.meta.conversationId) == ["session-1"])
    #expect(recent.first?.meta.name == "Bucket calculation")
    #expect(recent.first?.meta.workspaceName == "tokens")

    let stale = AgentHostStore.composersUpdated(fromMs: 10_000, toMs: 20_000, directory: root)
    #expect(stale.isEmpty)

    let named = SessionCatalog.lookup(
        conversationIds: ["session-1"],
        agentHostDirectory: root
    )
    #expect(named["session-1"]?.name == "Bucket calculation")
    #expect(named["session-1"]?.workspaceName == "tokens")
}

private func createAgentHostDatabase(at url: URL, promptHex: String, blob: Data) throws {
    var database: OpaquePointer?
    guard sqlite3_open(url.path, &database) == SQLITE_OK else {
        throw AgentHostTestError.openFailed
    }
    defer { sqlite3_close(database) }

    guard sqlite3_exec(
        database,
        "CREATE TABLE cursorDiskKV (key TEXT UNIQUE ON CONFLICT REPLACE, value BLOB);",
        nil, nil, nil
    ) == SQLITE_OK else {
        throw AgentHostTestError.createFailed
    }

    func insert(key: String, value: Data) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(
            database,
            "INSERT INTO cursorDiskKV (key, value) VALUES (?, ?)",
            -1, &statement, nil
        ) == SQLITE_OK else {
            throw AgentHostTestError.insertFailed
        }
        defer { sqlite3_finalize(statement) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(statement, 1, key, -1, transient)
        _ = value.withUnsafeBytes { raw in
            sqlite3_bind_blob(statement, 2, raw.baseAddress, Int32(value.count), transient)
        }
        guard sqlite3_step(statement) == SQLITE_DONE else {
            throw AgentHostTestError.insertFailed
        }
    }

    var pointer = Data()
    var remaining = promptHex
    while remaining.count >= 2 {
        let byte = remaining.prefix(2)
        pointer.append(UInt8(byte, radix: 16)!)
        remaining = String(remaining.dropFirst(2))
    }
    try insert(key: "agentHost:prompt:000000000000", value: pointer)
    try insert(key: "agentKv:blob:\(promptHex)", value: blob)
}

private enum AgentHostTestError: Error {
    case openFailed
    case createFailed
    case insertFailed
}
