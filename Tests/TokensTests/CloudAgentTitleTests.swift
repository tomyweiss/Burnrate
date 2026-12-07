import Foundation
import Testing
@testable import Tokens
@testable import TokensCore

@Test func cloudAgentInfoReadsTitleAndAutomationSource() throws {
    let automation = try JSONSerialization.data(withJSONObject: [
        "composer": ["composer": ["name": " Daily summary ", "source": "BACKGROUND_COMPOSER_SOURCE_AUTOMATIONS"]]
    ])
    let manual = try JSONSerialization.data(withJSONObject: [
        "composer": ["composer": ["name": "Fix lint", "source": "BACKGROUND_COMPOSER_SOURCE_WEBSITE"]]
    ])
    let untitled = try JSONSerialization.data(withJSONObject: ["composer": ["composer": ["name": ""]]])

    #expect(CloudAgentInfo.title(fromInfoReply: automation) == .init(name: "Daily summary", isAutomation: true))
    #expect(CloudAgentInfo.title(fromInfoReply: manual) == .init(name: "Fix lint", isAutomation: false))
    #expect(CloudAgentInfo.title(fromInfoReply: untitled) == nil)
    #expect(CloudAgentInfo.title(fromInfoReply: Data("{}".utf8)) == nil)
}

@Test func savedCloudTitlesFillOnlyUntitledAgents() {
    let id = "bc-00000000-0000-4000-8000-000000000001"
    let missingHost = FileManager.default.temporaryDirectory
        .appendingPathComponent("no-agent-host-\(UUID().uuidString)", isDirectory: true)
    let catalog = SessionCatalog.lookup(
        conversationIds: [id],
        agentHostDirectory: missingHost,
        cloudTitles: [id: .init(name: "Daily summary", isAutomation: true)]
    )

    #expect(catalog[id]?.name == "Daily summary")
    #expect(catalog[id]?.isCloud == true)
    #expect(catalog[id]?.isAutomation == true)

    let session = SessionUsage(
        conversationId: id, name: nil, workspaceName: nil, isCloud: true, isArchived: false,
        repoName: nil, branchName: nil, ownCostCents: 1, costCents: 1, inputTokens: 0, outputTokens: 0,
        cacheReadTokens: 0, cacheWriteTokens: 0, eventCount: 1, lastTimestampMs: 0, models: [],
        parentConversationId: nil, childConversationIds: []
    ).enriched(with: catalog[id])
    #expect(session.displayName == "Daily summary")
    #expect(session.isAutomation)
}

@Test func sessionCredentialsExposeTheBearerToken() {
    #expect(SessionCredentials(cookieValue: "user_abc%3A%3Aheader.payload.sig").accessToken == "header.payload.sig")
}

@Test func cloudAgentInfoReadsTheProjectThatLaunchedAWorker() throws {
    let worker = try JSONSerialization.data(withJSONObject: [
        "composer": ["composer": [
            "name": "Gather local context",
            "source": "BACKGROUND_COMPOSER_SOURCE_WEBSITE",
            "managerAgentId": "bc-00000000-0000-4000-8000-0000000000aa"
        ]]
    ])
    let notAnAgent = try JSONSerialization.data(withJSONObject: [
        "composer": ["composer": ["name": "Fix lint", "managerAgentId": ""]]
    ])

    #expect(CloudAgentInfo.title(fromInfoReply: worker)?.managerAgentId == "bc-00000000-0000-4000-8000-0000000000aa")
    #expect(CloudAgentInfo.title(fromInfoReply: worker)?.isAutomation == false)
    #expect(CloudAgentInfo.title(fromInfoReply: notAnAgent)?.managerAgentId == nil)
}
