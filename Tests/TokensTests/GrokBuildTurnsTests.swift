import CryptoKit
import Foundation
import SQLite3
import Testing
@testable import Tokens
@testable import TokensCore

@Test func turnBlobReadsTextAndCreationTime() throws {
    let blob = turnBlob(text: "Start this Project.", createdAtMs: 1_796_591_048_196)
    let raw = try #require(GrokBuildTurns.userText(fromBlob: blob))
    #expect(raw.text == "Start this Project.")
    #expect(raw.createdAtMs == 1_796_591_048_196)

    let prompt = try #require(GrokBuildTurns.userPrompt(fromBlob: blob))
    #expect(prompt.text == "Start this Project.")

    #expect(GrokBuildTurns.userText(fromBlob: Data([0x0A, 0x40, 0x41])) == nil)
}

@Test func chatSelectionsReadAsQuotes() throws {
    let text = """
    ```chat_selection
    agent_id: bc-project
    selected_text:
    publish the template
    ```
     use the staging config.
    ```chat_selection
    agent_id: bc-project
    selected_text:
    The run is done.
    ```
     True.
    """
    let prompt = try #require(GrokBuildTurns.userPrompt(fromBlob: turnBlob(text: text, createdAtMs: 1)))
    #expect(prompt.text == "“publish the template” use the staging config.\n“The run is done.” True.")
}

@Test func questionAnswersReadAsTheChosenOptions() throws {
    let text = "User questions responses:\nQuestion decision: Selected option(s) allow\nQuestion next: Selected option(s) polish, brief"
    let prompt = try #require(GrokBuildTurns.userPrompt(fromBlob: turnBlob(text: text, createdAtMs: 1)))
    #expect(prompt.text == "Answered: allow; polish, brief")
}

@Test func workerPromptsComeFromDeliveredLaunchesAndMessages() {
    let launch = toolCallBlob(startedAtMs: 1_000, tool: 76, call: message([
        (1, message([(1, Data("call-1".utf8)), (2, Data("Summarize the current status.".utf8)), (3, Data("Status summary".utf8))])),
        (2, message([(1, message([(1, Data("bc-worker".utf8)), (2, Data("Created worker bc-worker".utf8))]))]))
    ]))
    func send(_ delivery: String) -> Data {
        toolCallBlob(startedAtMs: 2_000, tool: 74, call: message([
            (1, message([(2, Data("bc-worker".utf8)), (3, Data("Summary".utf8)), (5, Data("Use task REL-5".utf8))])),
            (2, message([(1, message([(1, Data("bc-worker".utf8)), (2, Data(delivery.utf8))]))]))
        ]))
    }
    let undelivered = toolCallBlob(startedAtMs: 500, tool: 76, call: message([
        (1, message([(2, Data("Pending brief".utf8))]))
    ]))

    #expect(GrokBuildTurns.workerPrompts(fromStepBlob: launch) == [
        .init(agentId: "bc-worker", text: "Summarize the current status.", createdAtMs: 1_000)
    ])
    #expect(GrokBuildTurns.workerPrompts(fromStepBlob: send("queue")) == [
        .init(agentId: "bc-worker", text: "Use task REL-5", createdAtMs: 2_000)
    ])
    #expect(GrokBuildTurns.workerPrompts(fromStepBlob: send("steer")).isEmpty)
    #expect(GrokBuildTurns.workerPrompts(fromStepBlob: undelivered).isEmpty)
    #expect(GrokBuildTurns.workerPrompts(fromStepBlob: Data([0xFF, 0x01, 0x02])).isEmpty)
}

@Test func workerNotificationsAreNotPromptsButNameTheirWorker() throws {
    let text = """
    <timestamp>Sunday, Dec 6, 2026, 11:12 PM (UTC+2)</timestamp>
    <system_notification>
    <task>
    kind: subagent
    status: success
    reason: worker_message
    task_id: bc-worker
    title: Message from worker: Status summary
    agent_id: bc-worker
    detail: Done.
    Source: notes
    </task>
    <task>
    kind: shell
    task_id: 42
    </task>
    </system_notification>
    """
    #expect(GrokBuildTurns.workerMessages(inText: text) == [
        .init(agentId: "bc-worker", title: "Status summary")
    ])
    #expect(GrokBuildTurns.userPrompt(fromBlob: turnBlob(text: text, createdAtMs: 1)) == nil)
    #expect(GrokBuildTurns.workerMessages(inText: "kind: subagent\ntask_id: bc-x").isEmpty)
}

@Test func grokBuildStoreReadsProjectPromptsAndNotifiedWorkers() throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("burnrate-molten-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let index = root.appendingPathComponent("molten-search-index.sqlite")
    let scope = root.appendingPathComponent("cloud-blobs/scope-1", isDirectory: true)

    let turns: [Data] = [
        turnBlob(text: "Start this Project.", createdAtMs: 1_000),
        turnBlob(text: """
        <system_notification>
        <task>
        kind: subagent
        task_id: bc-unlinked
        title: Message from worker: Status summary
        </task>
        </system_notification>
        """, createdAtMs: 2_000),
        turnBlob(text: "Skip the docs task, run /loop", createdAtMs: 3_000)
    ]
    let launch = toolCallBlob(startedAtMs: 1_500, tool: 76, call: message([
        (1, message([(2, Data("Summarize recent changes.".utf8))])),
        (2, message([(1, message([(1, Data("bc-unlinked".utf8))]))]))
    ]))
    var hashes: [String] = []
    for blob in turns + [launch] {
        let hash = SHA256.hash(data: blob).map { String(format: "%02x", $0) }.joined()
        let dir = scope.appendingPathComponent(String(hash.prefix(2)), isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try blob.write(to: dir.appendingPathComponent(hash))
        hashes.append(hash)
    }
    try createTurnIndex(at: index, scope: "scope-1", projectId: "bc-project", userHashes: Array(hashes.prefix(turns.count)))

    let prompts = GrokBuildStore.prompts(conversationIds: ["bc-project", "bc-other"], indexURL: index)
    #expect(prompts["bc-project"]?.map(\.text) == [
        "Start this Project.",
        "Skip the docs task, run /loop"
    ])
    #expect(prompts["bc-project"]?.last?.skills == ["loop"])
    #expect(prompts["bc-project"]?.last?.createdAtMs == 3_000)
    #expect(prompts["bc-other"] == nil)

    let workerPrompts = GrokBuildStore.prompts(conversationIds: ["bc-unlinked"], indexURL: index)
    #expect(workerPrompts["bc-unlinked"]?.map(\.text) == ["Summarize recent changes."])
    #expect(workerPrompts["bc-unlinked"]?.first?.createdAtMs == 1_500)

    let tasks = root.appendingPathComponent("tracked-tasks.json")
    try Data("""
    {"accounts": {"1": {"slots": {"bc-project": {"value": {"view": {"keyPrefix": "REL", "tasks": [
      {"number": 5, "title": "Gather local context", "links": [{"kind": "agent", "agentId": "bc-linked"}]}
    ]}}}}}}}
    """.utf8).write(to: tasks)
    let workers = GrokBuildStore.projectWorkers(tasksURL: tasks, indexURL: index)
    #expect(workers == [
        "bc-linked": .init(projectId: "bc-project", taskTitle: "REL-5 Gather local context"),
        "bc-unlinked": .init(projectId: "bc-project", taskTitle: "Status summary")
    ])
}

private func turnBlob(text: String, createdAtMs: UInt64) -> Data {
    var data = message([
        (1, Data(text.utf8)),
        (2, Data("5b305dbc-4c25-4da3-afa4-215ec300688f".utf8))
    ])
    appendVarint(9 << 3 | 1, to: &data)
    data.append(Data(repeating: 0, count: 8))
    appendVarint(25 << 3, to: &data)
    appendVarint(createdAtMs, to: &data)
    return data
}

private func toolCallBlob(startedAtMs: UInt64, tool: UInt64, call: Data) -> Data {
    var step = message([(57, Data("call-1".utf8))])
    appendVarint(59 << 3, to: &step)
    appendVarint(startedAtMs, to: &step)
    step.append(message([(tool, call)]))
    return message([(2, step)])
}

private func message(_ fields: [(UInt64, Data)]) -> Data {
    var data = Data()
    for (number, bytes) in fields {
        appendVarint(number << 3 | 2, to: &data)
        appendVarint(UInt64(bytes.count), to: &data)
        data.append(bytes)
    }
    return data
}

private func appendVarint(_ value: UInt64, to data: inout Data) {
    var value = value
    while value >= 0x80 {
        data.append(UInt8(value & 0x7F) | 0x80)
        value >>= 7
    }
    data.append(UInt8(value))
}

private func createTurnIndex(at url: URL, scope: String, projectId: String, userHashes: [String]) throws {
    var database: OpaquePointer?
    guard sqlite3_open(url.path, &database) == SQLITE_OK else { throw TurnIndexError.failed }
    defer { sqlite3_close(database) }
    var sql = """
    CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT NOT NULL) WITHOUT ROWID;
    CREATE TABLE sessions (
      id INTEGER PRIMARY KEY, session_id TEXT NOT NULL UNIQUE, host TEXT NOT NULL,
      root TEXT NOT NULL, title TEXT NOT NULL, updated_at INTEGER NOT NULL,
      workspace TEXT NOT NULL, project INTEGER NOT NULL, pr_url TEXT NOT NULL,
      side_chat INTEGER NOT NULL, branches TEXT NOT NULL
    );
    CREATE TABLE turns (
      session INTEGER NOT NULL, turn INTEGER NOT NULL, blob TEXT NOT NULL,
      user TEXT NOT NULL, steps BLOB NOT NULL, PRIMARY KEY (session, turn)
    ) WITHOUT ROWID;
    INSERT INTO meta VALUES ('cloud_scope', '\(scope)');
    INSERT INTO sessions VALUES (1, '\(projectId)', 'cloud', '', 'Project', 0, 'o/r', 1, '', 0, '');
    INSERT INTO sessions VALUES (2, 'bc-other', 'cloud', '', 'Other', 0, 'o/r', 0, '', 0, '');
    INSERT INTO turns VALUES (2, 0, 'x', '\(String(repeating: "a", count: 64))', x'');
    """
    for (turn, hash) in userHashes.enumerated() {
        sql += "\nINSERT INTO turns VALUES (1, \(turn), 'x', '\(hash)', x'');"
    }
    guard sqlite3_exec(database, sql, nil, nil, nil) == SQLITE_OK else { throw TurnIndexError.failed }
}

private enum TurnIndexError: Error {
    case failed
}
