import Foundation
import Testing
@testable import Tokens
@testable import TokensCore

@Test func grokBotTranscriptKeepsEachAutomationsLatestState() {
    let automations = GrokBotTranscript.automations(fromTranscriptJSON: Data("""
    {"value":{"entries":[
      {"kind":"event","id":"e1","timestampMs":10,"event":{"type":"automation-changed","action":"created","automationId":"inbox","automationName":"Inbox check"}},
      {"kind":"event","id":"e2","timestampMs":30,"event":{"type":"automation-changed","action":"disabled","automationId":"inbox","automationName":"Inbox check"}},
      {"kind":"event","id":"e3","timestampMs":20,"event":{"type":"automation-changed","action":"updated","automationId":"inbox","automationName":"Old name"}},
      {"kind":"event","id":"e4","timestampMs":40,"event":{"type":"automation-changed","action":"updated","automationId":"daily","automationName":"Daily check"}},
      {"kind":"event","id":"e5","timestampMs":50,"event":{"type":"name-changed"}},
      {"kind":"message","id":"m1","role":"user","content":"hi","timestampMs":60}
    ]}}
    """.utf8))

    #expect(automations == [
        .init(id: "daily", name: "Daily check", isActive: true),
        .init(id: "inbox", name: "Inbox check", isActive: false)
    ])
}

@Test func grokBotStoreListsActiveAutomationsWithTheirAgent() throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("grok-bot-automations-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }

    try Data("""
    {"value":{"rows":[{"id":"agent-checks","name":"Scout"}]}}
    """.utf8).write(to: directory.appendingPathComponent(
        GrokBotStore.blobName(for: "sand.client.slice.account.user.roster.last-roster")
    ))
    try Data("""
    {"value":{"entries":[
      {"kind":"event","id":"e1","timestampMs":10,"event":{"type":"automation-changed","action":"created","automationId":"alert","automationName":"Morning check"}},
      {"kind":"event","id":"e2","timestampMs":11,"event":{"type":"automation-changed","action":"deleted","automationId":"old","automationName":"Old digest"}}
    ]}}
    """.utf8).write(to: directory.appendingPathComponent(
        GrokBotStore.blobName(for: "sand.client.slice.account.user.transcript.replicas.agent-checks")
    ))

    let library = GrokBotStore.load(directory: directory)
    #expect(library.automations["agent-checks"]?.count == 2)
    #expect(library.activeAutomations == [
        .init(agentId: "agent-checks", agentName: "Scout", name: "Morning check")
    ])
}

@Test func unclaimedAutomationRunsShareOneGroupAndClaimedOnesStayWithTheirAgent() {
    let now = Date()
    let base = now.timeIntervalSince1970 * 1000 - 3 * 60 * 60 * 1000
    let agent = "fccb7da9-a934-4fec-99c0-73eadcccde98"
    let posted = "sand-subagent-11111111-1111-1111-1111-111111111111"
    let silentA = "sand-subagent-22222222-2222-2222-2222-222222222222"
    let silentB = "sand-subagent-33333333-3333-3333-3333-333333333333"
    let chatTask = "sand-subagent-44444444-4444-4444-4444-444444444444"
    let library = GrokBotStore.Library(
        names: [agent: "Scout"],
        prompts: [:],
        subagentParents: [:],
        automations: [agent: [.init(id: "alert", name: "Morning check", isActive: true)]]
    )
    let snapshot = Aggregator.snapshot(
        events: [
            event(agent, model: "grok-bot-default", at: base, cents: 10),
            event(posted, model: GrokBotAutomations.model, at: base - 30_000, cents: 3),
            event(silentA, model: GrokBotAutomations.model, at: base + 60 * 60 * 1000, cents: 2),
            event(silentB, model: GrokBotAutomations.model, at: base + 2 * 60 * 60 * 1000, cents: 4),
            event(chatTask, model: "grok-bot-default", at: base + 90 * 60 * 1000, cents: 1)
        ],
        now: now,
        window: UsageTimeWindow(preset: .last24Hours, timeZone: .gmt),
        recentWindowMinutes: 60,
        includeLocalComposers: false,
        grokLibrary: library,
        cursorLocalCatalogs: false
    )

    let roots = Dictionary(uniqueKeysWithValues: snapshot.rootSessions.map { ($0.conversationId, $0) })
    #expect(Set(roots.keys) == [agent, GrokBotAutomations.groupId, chatTask])

    let scout = roots[agent]
    #expect(scout?.childConversationIds == [posted])
    #expect(scout.map(snapshot.childNoun(for:)) == "run")
    #expect(scout.map(snapshot.automations(for:))?.map(\.name) == ["Morning check"])

    let group = roots[GrokBotAutomations.groupId]
    #expect(group?.displayName == "Automation runs without an agent")
    #expect(group?.costCents == 6)
    #expect(group?.childConversationIds == [silentA, silentB])
    #expect(group.map(snapshot.childNoun(for:)) == "run")
    #expect(group.map(snapshot.automations(for:))?.map(\.agentName) == ["Scout"])
    #expect(snapshot.session(id: silentA)?.displayName == "Automation run")

    #expect(roots[chatTask]?.displayName == "Grok Bot task")
}

@Test func nightlyMemoryRunsOpenInsideTheirAgent() {
    let now = Date()
    let base = now.timeIntervalSince1970 * 1000 - 60 * 60 * 1000
    let agent = "94da59eb-ffc9-429c-a99c-3e319580c47d"
    let dream = "dream-\(agent)-1"
    let mixedRun = "sand-subagent-55555555-5555-5555-5555-555555555555"
    let snapshot = Aggregator.snapshot(
        events: [
            event(dream, model: "cursor-grok-4.5-low-fast", at: base, cents: 2),
            event(mixedRun, model: GrokBotAutomations.model, at: base + 30 * 60 * 1000, cents: 1),
            event(mixedRun, model: "jev-1.14.0", at: base + 30 * 60 * 1000 + 1, cents: 0)
        ],
        now: now,
        window: UsageTimeWindow(preset: .last24Hours, timeZone: .gmt),
        recentWindowMinutes: 60,
        includeLocalComposers: false,
        grokLibrary: GrokBotStore.Library(names: [agent: "Pilot"], prompts: [:], subagentParents: [:]),
        cursorLocalCatalogs: false
    )

    #expect(Set(snapshot.rootSessions.map(\.conversationId)) == [agent, GrokBotAutomations.groupId])
    let pilot = snapshot.session(id: agent)
    #expect(pilot?.displayName == "Pilot")
    #expect(pilot?.childConversationIds == [dream])
    #expect(pilot.map(snapshot.childNoun(for:)) == "run")
    #expect(pilot.map(SessionKind.of) == .grokBotAgents)
    #expect(snapshot.session(id: dream)?.displayName == "Nightly memory run")
    #expect(snapshot.session(id: mixedRun)?.parentConversationId == GrokBotAutomations.groupId)
    #expect(GrokBotAutomations.dreamAgentId("dream-not-an-agent-1") == nil)
}

@Test func sessionKindsSeparateChatsCloudAgentsGrokBotAndAutomations() {
    #expect(SessionKind.of(session("composer-1", models: ["claude-opus"])) == .chats)
    #expect(SessionKind.of(session("bc-123", models: ["gpt-5"], isCloud: true)) == .cloudAgents)
    #expect(SessionKind.of(session("agent-1", models: ["grok-bot-default"])) == .grokBotAgents)
    #expect(SessionKind.of(session("sand-subagent-x", models: ["grok-bot-default"])) == .grokBotAgents)
    #expect(SessionKind.of(session("sand-subagent-y", models: [GrokBotAutomations.model])) == .automationRuns)
    #expect(SessionKind.of(session(GrokBotAutomations.groupId, models: [GrokBotAutomations.model])) == .automationRuns)

}

@Test func sourceFilterSeparatesGrokBuildFromGrokBot() {
    let chat = session("composer-1", models: ["claude-opus"])
    let cloud = session("bc-123", models: ["gpt-5"], isCloud: true)
    let agent = session("agent-1", models: ["grok-bot-default"])
    let runs = session(GrokBotAutomations.groupId, models: [GrokBotAutomations.model])

    #expect([chat, cloud, agent, runs].filter(SessionSourceFilter.all.includes).count == 4)
    #expect([chat, cloud, agent, runs].filter(SessionSourceFilter.grokBuild.includes).map(\.conversationId) == ["composer-1", "bc-123"])
    #expect([chat, cloud, agent, runs].filter(SessionSourceFilter.grokBot.includes).map(\.conversationId) == ["agent-1", GrokBotAutomations.groupId])
    #expect(SessionSourceFilter(rawValue: "grokBot") == .grokBot)
}

private func event(_ conversationId: String, model: String, at timestampMs: Double, cents: Double) -> UsageEvent {
    UsageEvent(
        timestamp: String(timestampMs),
        model: model,
        kind: nil,
        chargedCents: cents,
        cursorTokenFee: nil,
        isTokenBasedCall: nil,
        tokenUsage: nil,
        usageBasedCosts: nil,
        conversationId: conversationId,
        requestsCosts: nil
    )
}

private func session(_ id: String, models: [String], isCloud: Bool = false) -> SessionUsage {
    SessionUsage(
        conversationId: id,
        name: nil,
        workspaceName: nil,
        isCloud: isCloud,
        isArchived: false,
        repoName: nil,
        branchName: nil,
        ownCostCents: 1,
        costCents: 1,
        inputTokens: 0,
        outputTokens: 0,
        cacheReadTokens: 0,
        cacheWriteTokens: 0,
        eventCount: 1,
        lastTimestampMs: 1,
        models: models,
        parentConversationId: nil,
        childConversationIds: []
    )
}

@Test func automationRunHistoryKeysRunsByTheirBilledId() {
    let record = #"{"id":"alert","name":"Morning check","runs":[{"id":"aaaaaaaa-0000-0000-0000-000000000001","startedAt":1000},{"id":"aaaaaaaa-0000-0000-0000-000000000002","startedAt":2000}]}"#
    let unnamed = #"{"id":"blank","name":" ","runs":[{"id":"bbbbbbbb-0000-0000-0000-000000000001","startedAt":3000}]}"#
    let reply = try! JSONSerialization.data(withJSONObject: [
        "agents": [
            ["agentId": "agent-checks", "automations": [["automationId": "alert", "recordJson": record], ["automationId": "blank", "recordJson": unnamed]]],
            ["agentId": "agent-idle", "automations": [], "unavailable": true]
        ]
    ])

    let runs = GrokBotAutomationRuns.runs(fromListReply: reply)
    #expect(runs.count == 2)
    #expect(runs["sand-subagent-aaaaaaaa-0000-0000-0000-000000000002"] == .init(agentId: "agent-checks", automationName: "Morning check", startedAtMs: 2000))
    #expect(GrokBotAutomationRuns.runs(fromListReply: Data("{}".utf8)).isEmpty)
}


@Test func grokBotAgentIdsComeFromTranscriptBlobNames() throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("grok-bot-agent-ids-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    for key in [
        "sand.client.slice.account.user.transcript.replicas.agent-b",
        "sand.client.slice.account.user.transcript.replicas.agent-a",
        "sand.client.slice.account.user.roster.last-roster"
    ] {
        try Data("{}".utf8).write(to: directory.appendingPathComponent(GrokBotStore.blobName(for: key)))
    }

    #expect(GrokBotStore.agentIds(directory: directory) == ["agent-a", "agent-b"])
}

@Test func savedAutomationRunsAreNamedAndListedUnderTheirAgent() {
    let now = Date()
    let base = now.timeIntervalSince1970 * 1000 - 3 * 60 * 60 * 1000
    let agent = "fccb7da9-a934-4fec-99c0-73eadcccde98"
    let saved = "sand-subagent-66666666-6666-6666-6666-666666666666"
    let unsaved = "sand-subagent-77777777-7777-7777-7777-777777777777"
    var library = GrokBotStore.Library(names: [agent: "Scout"], prompts: [:], subagentParents: [:])
    library.automationRuns = [saved: .init(agentId: agent, automationName: "Morning check", startedAtMs: base)]
    let snapshot = Aggregator.snapshot(
        events: [
            event(saved, model: GrokBotAutomations.model, at: base, cents: 2),
            event(unsaved, model: GrokBotAutomations.model, at: base + 60 * 60 * 1000, cents: 1)
        ],
        now: now,
        window: UsageTimeWindow(preset: .last24Hours, timeZone: .gmt),
        recentWindowMinutes: 60,
        includeLocalComposers: false,
        grokLibrary: library,
        cursorLocalCatalogs: false
    )

    #expect(Set(snapshot.rootSessions.map(\.conversationId)) == [agent, GrokBotAutomations.groupId])
    #expect(snapshot.session(id: agent)?.displayName == "Scout")
    #expect(snapshot.session(id: agent)?.childConversationIds == [saved])
    #expect(snapshot.session(id: saved)?.displayName == "Morning check")
    #expect(snapshot.session(id: unsaved)?.displayName == "Automation run")
}
