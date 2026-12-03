import Foundation
import Testing
@testable import Tokens
@testable import TokensCore

@Test func displayTextStripsNerdFontGlyphs() {
    let apple = String(UnicodeScalar(0xF8FF)!)
    let powerline = String(UnicodeScalar(0xE0B0)!)
    let raw = "\(apple) \(powerline) ~/wo/tokens on main bash scripts/release.sh --yes"
    let cleaned = DisplayText.sanitize(raw, collapseWhitespace: true)
    #expect(!cleaned.contains("?"))
    #expect(cleaned == "~/wo/tokens on main bash scripts/release.sh --yes")
}

@Test func communityModelLabelUsesPrefixForLongNames() {
    #expect(CommunityModelLabel.leaderboard("cursor-grok-4.6-high") == "cursor-grok-4.6-high")
    #expect(CommunityModelLabel.leaderboard("claude-sonnet-4-20250514-thinking") == "sonnet-4-20250514…")
    #expect(CommunityModelLabel.leaderboard("claude-opus-4") == "opus-4")
    #expect(CommunityModelLabel.leaderboard("  gpt-4.1-long-variant-name  ") == "gpt-4.1-long…")
}

@Test func nicknameGeneratorFormat() {
    let nickname = NicknameGenerator.random()
    #expect(nickname.contains("-"))
    #expect(NicknameGenerator.isValidFormat(nickname))
}

@Test func competitionRankTies() {
    let values = [100, 80, 80, 50]
    let ranks = CompetitionRank.ranks(spendCentsDescending: values)
    #expect(ranks == [1, 2, 2, 4])
}

@Test func competitionRankSingle() {
    let ranks = CompetitionRank.ranks(spendCentsDescending: [42])
    #expect(ranks == [1])
}

@Test func competitionRankOfParticipant() {
    let all = [100, 80, 80, 50]
    #expect(CompetitionRank.rank(of: 80, among: all) == 2)
    #expect(CompetitionRank.rank(of: 50, among: all) == 4)
}

@Test func eventFetchStartExpandsTodayWindow() {
    let now = Date(timeIntervalSince1970: 1_700_010_000)
    let todayStart = Calendar.current.startOfDay(for: now)
    let fetchStart = CommunityPayloadBuilder.eventFetchStart(displayWindowStart: todayStart, now: now)
    let rollingStart = now.addingTimeInterval(-48 * 3600)
    #expect(fetchStart == rollingStart)
}

@Test func eventFetchStartKeepsLongerWindows() {
    let now = Date(timeIntervalSince1970: 1_700_010_000)
    let weekStart = now.addingTimeInterval(-7 * 24 * 3600)
    let fetchStart = CommunityPayloadBuilder.eventFetchStart(displayWindowStart: weekStart, now: now)
    #expect(fetchStart == weekStart)
}

@Test func payloadBuilderRolling24h() {
    let now = Date(timeIntervalSince1970: 1_700_000_000)
    let start = now.addingTimeInterval(-12 * 3600)
    let old = now.addingTimeInterval(-30 * 3600)

    let events = [
        CommunityCostEvent(timestampMs: start.timeIntervalSince1970 * 1000, model: "claude-4-sonnet", costCents: 800),
        CommunityCostEvent(timestampMs: start.timeIntervalSince1970 * 1000 + 1000, model: "gpt-4.1", costCents: 440),
        CommunityCostEvent(timestampMs: old.timeIntervalSince1970 * 1000, model: "claude-4-sonnet", costCents: 9999)
    ]

    let payload = CommunityPayloadBuilder.build(
        participantId: "test-uuid",
        membershipSecret: String(repeating: "s", count: 32),
        nickname: "cobalt-fox",
        events: events,
        now: now
    )

    #expect(payload.participantId == "test-uuid")
    #expect(payload.nickname == "cobalt-fox")
    #expect(payload.windowHours == 24)
    #expect(payload.spendCents == 1240)
    #expect(payload.models.count == 2)
    #expect(payload.models[0].name == "claude-4-sonnet")
    #expect(payload.models[0].spendCents == 800)
}

@Test func payloadBuilderExcludesSessionFields() {
    // CommunityCostEvent has no session/prompt fields by design.
    let event = CommunityCostEvent(timestampMs: 1_700_000_000_000, model: "m", costCents: 1)
    #expect(event.model == "m")
    #expect(event.costCents == 1)
}

@Test func interactionStatsRecordPanelOpenAndTabChange() {
    var stats = CommunityInteractionStats()
    stats.recordPanelOpen()
    stats.recordPanelOpen()
    stats.recordTabChange("models")
    stats.recordTabChange("models")
    stats.recordTabChange("feed")

    #expect(stats.panelOpens == 2)
    #expect(stats.tabChanges["models"] == 2)
    #expect(stats.tabChanges["feed"] == 1)
}

@Test func payloadBuilderIncludesInteractionStats() {
    let stats = CommunityInteractionStats(panelOpens: 3, tabChanges: ["sessions": 5])
    let payload = CommunityPayloadBuilder.build(
        participantId: "test-uuid",
        membershipSecret: String(repeating: "s", count: 32),
        nickname: nil,
        events: [],
        interactionStats: stats
    )
    #expect(payload.interactionStats == stats)
}

@Test func cursorDisplayNameParsesScopedProfile() {
    let json = #"{"displayName":"Tom Weiss","pictureUrl":"https://example.com/x"}"#
    #expect(CursorDisplayName.parseScopedProfileJSON(json) == "Tom Weiss")
}

@Test func cursorDisplayNameSanitizeRejectsEmpty() {
    #expect(CursorDisplayName.sanitize("  ") == nil)
    #expect(CursorDisplayName.sanitize("Ada") == "Ada")
}

@Test func payloadBuilderIncludesPreviousNickname() {
    let payload = CommunityPayloadBuilder.build(
        participantId: "test-uuid",
        membershipSecret: String(repeating: "s", count: 32),
        nickname: "Tom Weiss",
        previousNickname: "cobalt-fox",
        events: []
    )
    #expect(payload.previousNickname == "cobalt-fox")
    #expect(payload.nickname == "Tom Weiss")
}

@Test func payloadBuilderIncludesClientVersion() {
    let payload = CommunityPayloadBuilder.build(
        participantId: "test-uuid",
        membershipSecret: String(repeating: "s", count: 32),
        nickname: nil,
        events: [],
        clientVersion: "0.0.25-dev"
    )
    #expect(payload.clientVersion == "0.0.25-dev")
}

@Test func communityRankWindowStepsWithinLookback() {
    let now = Date(timeIntervalSince1970: 1_700_000_000)
    let today = CommunityRankWindow.todayUTC(now: now)
    #expect(today.shiftedDays(by: 1, now: now) == nil)
    #expect(today.shiftedDays(by: -1, now: now)?.day == CommunityRankWindow.yesterdayUTC(now: now).day)
    #expect(CommunityRankWindow.rolling24h.apiDayParameter == nil)
    #expect(today.apiDayParameter == CommunityDayFormat.utcDayString(for: now))
}

@Test func communityRankResponseDefaultsMissingWindowFields() throws {
    let json = """
    {
      "participantCount": 3,
      "rank": 2,
      "yourSpendCents": 80,
      "medianSpendCents": 70,
      "p25SpendCents": 50,
      "p75SpendCents": 90,
      "maxSpendCents": 100,
      "leaderboardNear": [],
      "notEnoughParticipants": false
    }
  """.data(using: .utf8)!
    let response = try JSONDecoder().decode(CommunityRankResponse.self, from: json)
    #expect(response.window == "rolling24h")
    #expect(response.day == nil)
    #expect(response.isProvisional == false)
    #expect(response.rankWindow == .rolling24h)
}

@Test func payloadBuilderDailyReportsIncludeTodayAndYesterday() {
    let now = Date(timeIntervalSince1970: 1_700_000_000)
    let today = CommunityDayFormat.utcDayString(for: now)
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    let yesterdayDate = calendar.date(byAdding: .day, value: -1, to: now)!
    let yesterday = CommunityDayFormat.utcDayString(for: yesterdayDate)

    let dayStart = CommunityDayFormat.utcDayStartMs(for: today)!
    let events = [
        CommunityAnalyticsEvent(
            timestampMs: dayStart + 3_600_000,
            model: "claude-4-sonnet",
            costCents: 500,
            billingKind: .usageBased,
            tokenInput: 1000,
            tokenOutput: 200,
            tokenCacheRead: 50,
            tokenCacheWrite: 10
        ),
    ]
    let config = CommunityClientConfig(
        timelinePreset: "today",
        refreshIntervalSeconds: 60,
        anomalyThresholdDollars: 10,
        anomalyWindowMinutes: 10,
        hideAmountInMenuBar: false,
        autoCheckForUpdates: true,
        launchAtLogin: false,
        hiddenTabs: ["bench"],
        customTimezone: false,
        billingDayOfMonth: 1
    )

    let payload = CommunityPayloadBuilder.build(
        participantId: "test-uuid",
        membershipSecret: String(repeating: "s", count: 32),
        nickname: "Ada",
        events: events,
        now: now,
        dailyEngagement: { _ in
            CommunityPayloadBuilder.DailyEngagement(panelOpens: 2, tabChanges: ["models": 1])
        },
        nicknameSource: "cursor",
        clientConfig: config
    )

    #expect(payload.dailyReports?.count == 2)
    #expect(payload.dailyReports?.map(\.day).contains(today) == true)
    #expect(payload.dailyReports?.map(\.day).contains(yesterday) == true)
    let todayReport = payload.dailyReports?.first { $0.day == today }
    #expect(todayReport?.spendCents == 500)
    #expect(todayReport?.panelOpens == 2)
    #expect(todayReport?.regionBucket == CommunityDayFormat.regionBucket(now: now))
}

@Test func communitySkillCapNormalizesAndMergesDuplicates() {
    let capped = CommunitySkillCap.cap([
        (name: "/Cmd-Fast-PR", invocationCount: 2, spendCents: 100),
        (name: "cmd-fast-pr", invocationCount: 1, spendCents: 50),
    ])
    #expect(capped.count == 1)
    #expect(capped[0].name == "cmd-fast-pr")
    #expect(capped[0].invocationCount == 3)
    #expect(capped[0].spendCents == 150)
}

@Test func payloadBuilderAddsCursorAndClaudeSpendForTheSameUser() {
    let now = Date(timeIntervalSince1970: 1_700_000_000)
    let recent = now.timeIntervalSince1970 * 1000 - 60_000
    let cursor = [
        CommunityAnalyticsEvent(
            timestampMs: recent,
            model: "gpt-5",
            costCents: 200,
            billingKind: .usageBased
        ),
        CommunityAnalyticsEvent(
            timestampMs: recent - 1_000,
            model: "gpt-5",
            costCents: 25,
            billingKind: .included
        ),
    ]
    let claude = [
        CommunityAnalyticsEvent(
            timestampMs: recent - 2_000,
            model: "claude-sonnet",
            costCents: 50,
            billingKind: .unknown
        ),
    ]
    let payload = CommunityPayloadBuilder.build(
        participantId: "test-uuid",
        membershipSecret: String(repeating: "s", count: 32),
        nickname: "Ada",
        events: cursor + claude,
        now: now,
        nicknameSource: "cursor",
        clientConfig: CommunityClientConfig(
            timelinePreset: "today",
            refreshIntervalSeconds: 60,
            anomalyThresholdDollars: 10,
            anomalyWindowMinutes: 10,
            hideAmountInMenuBar: false,
            autoCheckForUpdates: true,
            launchAtLogin: false,
            hiddenTabs: [],
            customTimezone: false,
            billingDayOfMonth: 1
        )
    )

    #expect(payload.spendCents == 275)
    #expect(payload.models.first { $0.name == "gpt-5" }?.spendCents == 225)
    #expect(payload.models.first { $0.name == "claude-sonnet" }?.spendCents == 50)
}

@Test func communitySkillCapFoldsOverflowIntoOther() {
    let skills = (0..<(CommunitySkillCap.maxSkills + 3)).map { index in
        (name: "skill-\(index)", invocationCount: 1, spendCents: CommunitySkillCap.maxSkills + 3 - index)
    }
    let capped = CommunitySkillCap.cap(skills)
    #expect(capped.count == CommunitySkillCap.maxSkills + 1)
    let other = capped.first { $0.name == CommunitySkillCap.otherBucketName }
    #expect(other?.invocationCount == 3)
    #expect(other?.spendCents == 6)
}

@Test func communitySkillCapMergeSumsTheSameSkillFromBothSources() {
    let merged = CommunitySkillCap.merge([
        [CommunitySkillSpend(name: "/Review", invocationCount: 1, spendCents: 10)],
        [CommunitySkillSpend(name: "review", invocationCount: 2, spendCents: 5)],
    ])
    #expect(merged.count == 1)
    #expect(merged[0].name == "review")
    #expect(merged[0].invocationCount == 3)
    #expect(merged[0].spendCents == 15)
}

@Test func payloadBuilderOmitsSkillsWithoutDailySkillsCallback() {
    let payload = CommunityPayloadBuilder.build(
        participantId: "test-uuid",
        membershipSecret: String(repeating: "s", count: 32),
        nickname: nil,
        events: []
    )
    #expect(payload.dailyReports?.allSatisfy { $0.skills == nil } == true)
}

@Test func payloadBuilderIncludesDailySkillsWhenProvided() {
    let now = Date(timeIntervalSince1970: 1_700_000_000)
    let today = CommunityDayFormat.utcDayString(for: now)
    let config = CommunityClientConfig(
        timelinePreset: "today",
        refreshIntervalSeconds: 60,
        anomalyThresholdDollars: 10,
        anomalyWindowMinutes: 10,
        hideAmountInMenuBar: false,
        autoCheckForUpdates: true,
        launchAtLogin: false,
        hiddenTabs: [],
        customTimezone: false,
        billingDayOfMonth: 1
    )
    let payload = CommunityPayloadBuilder.build(
        participantId: "test-uuid",
        membershipSecret: String(repeating: "s", count: 32),
        nickname: nil,
        events: [],
        now: now,
        dailySkills: { day in
            guard day == today else { return [] }
            return [CommunitySkillSpend(name: "cmd-fast-pr", invocationCount: 4, spendCents: 900)]
        },
        nicknameSource: "cursor",
        clientConfig: config
    )
    let todayReport = payload.dailyReports?.first { $0.day == today }
    #expect(todayReport?.skills == [
        CommunitySkillSpend(name: "cmd-fast-pr", invocationCount: 4, spendCents: 900),
    ])
}

@Test @MainActor func claudeOnlyCommunitySharesWithoutCursorSignIn() async {
    let (suite, defaults) = communityStoreDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }

    let api = RecordingCommunityAPI()
    let now = Date()
    let events = [
        CommunityAnalyticsEvent(
            timestampMs: now.timeIntervalSince1970 * 1000 - 60_000,
            model: "claude-opus-4",
            costCents: 250,
            billingKind: .unknown
        )
    ]
    let community = CommunityStore(
        settings: communityStoreSettings(defaults),
        interactionTracker: InteractionTracker(defaults: defaults),
        client: api,
        loadCursorDisplayName: { nil },
        loadClaudeDisplayName: { nil },
        analyticsEvents: { events }
    )

    await community.activateCommunity()

    let snapshots = await api.snapshots
    #expect(snapshots.count == 1)
    let nickname = snapshots.first?.nickname
    #expect(nickname.map(NicknameGenerator.isValidFormat) == true)
    #expect(snapshots.first?.dailyReports?.isEmpty == false)
    #expect(snapshots.first?.dailyReports?.allSatisfy { $0.nicknameSource == "random" } == true)
    #expect(community.needsCursorSignIn == false)
    #expect(community.displayNickname == nickname)
    #expect(community.displayNickname != "Unknown")
    #expect(community.lastError == nil)
    #expect(community.rank?.rank == 2)

    let reloaded = CommunityStore(
        settings: communityStoreSettings(defaults),
        interactionTracker: InteractionTracker(defaults: defaults),
        client: api,
        loadCursorDisplayName: { nil },
        loadClaudeDisplayName: { nil },
        analyticsEvents: { events }
    )
    #expect(reloaded.displayNickname == nickname)
    #expect(reloaded.needsCursorSignIn == false)
}

@Test @MainActor func cursorSignInRenamesClaudeOnlyNicknameOnce() async {
    let (suite, defaults) = communityStoreDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }

    let api = RecordingCommunityAPI()
    let settings = communityStoreSettings(defaults)
    let events = [
        CommunityAnalyticsEvent(
            timestampMs: Date().timeIntervalSince1970 * 1000 - 60_000,
            model: "claude-opus-4",
            costCents: 250,
            billingKind: .unknown
        )
    ]
    let claudeOnly = CommunityStore(
        settings: settings,
        interactionTracker: InteractionTracker(defaults: defaults),
        client: api,
        loadCursorDisplayName: { nil },
        loadClaudeDisplayName: { nil },
        analyticsEvents: { events }
    )
    await claudeOnly.activateCommunity()
    let fallback = claudeOnly.displayNickname

    let signedIn = CommunityStore(
        settings: settings,
        interactionTracker: InteractionTracker(defaults: defaults),
        client: api,
        loadCursorDisplayName: { "Ada Lovelace" },
        loadClaudeDisplayName: { "Tom Weiss" },
        analyticsEvents: { events }
    )
    await signedIn.activateCommunity()
    await signedIn.activateCommunity()

    let snapshots = await api.snapshots
    #expect(snapshots.count == 3)
    #expect(snapshots[0].nickname == fallback)
    #expect(snapshots[0].previousNickname == nil)
    #expect(snapshots[1].nickname == "Ada Lovelace")
    #expect(snapshots[1].previousNickname == fallback)
    #expect(snapshots[1].dailyReports?.allSatisfy { $0.nicknameSource == "cursor" } == true)
    #expect(snapshots[2].nickname == "Ada Lovelace")
    #expect(snapshots[2].previousNickname == nil)
    #expect(signedIn.needsCursorSignIn == false)
    #expect(signedIn.displayNickname == "Ada Lovelace")
}

@Test func claudeDisplayNamePrefersDisplayNameOverEmail() throws {
    let json = """
    {"oauthAccount":{"emailAddress":"ada@example.com","displayName":" Ada Lovelace ","fullName":"Ada L"}}
    """.data(using: .utf8)!
    #expect(ClaudeDisplayName.parseConfigJSON(json) == "Ada Lovelace")
}

@Test func claudeDisplayNameFallsBackToFullName() throws {
    let json = """
    {"oauthAccount":{"emailAddress":"ada@example.com","displayName":" ","fullName":"Ada Lovelace"}}
    """.data(using: .utf8)!
    #expect(ClaudeDisplayName.parseConfigJSON(json) == "Ada Lovelace")
}

@Test func claudeDisplayNameIgnoresEmailOnlyAccounts() throws {
    let json = """
    {"oauthAccount":{"emailAddress":"ada@example.com"}}
    """.data(using: .utf8)!
    #expect(ClaudeDisplayName.parseConfigJSON(json) == nil)
}

@Test @MainActor func communityUsesClaudeDisplayNameWithoutCursor() async {
    let (suite, defaults) = communityStoreDefaults()
    defer { defaults.removePersistentDomain(forName: suite) }

    let api = RecordingCommunityAPI()
    let events = [
        CommunityAnalyticsEvent(
            timestampMs: Date().timeIntervalSince1970 * 1000 - 60_000,
            model: "claude-opus-4",
            costCents: 250,
            billingKind: .unknown
        )
    ]
    let settings = communityStoreSettings(defaults)
    let generated = CommunityStore(
        settings: settings,
        interactionTracker: InteractionTracker(defaults: defaults),
        client: api,
        loadCursorDisplayName: { nil },
        loadClaudeDisplayName: { nil },
        analyticsEvents: { events }
    )
    await generated.activateCommunity()
    let fallback = generated.displayNickname

    let named = CommunityStore(
        settings: settings,
        interactionTracker: InteractionTracker(defaults: defaults),
        client: api,
        loadCursorDisplayName: { nil },
        loadClaudeDisplayName: { "Tom Weiss" },
        analyticsEvents: { events }
    )
    await named.activateCommunity()
    await named.activateCommunity()

    let snapshots = await api.snapshots
    #expect(snapshots.count == 3)
    #expect(snapshots[1].nickname == "Tom Weiss")
    #expect(snapshots[1].previousNickname == fallback)
    #expect(snapshots[1].dailyReports?.allSatisfy { $0.nicknameSource == "claude" } == true)
    #expect(snapshots[2].previousNickname == nil)
    #expect(named.displayNickname == "Tom Weiss")
    #expect(NicknameGenerator.isValidFormat(named.displayNickname) == false)
}

private func communityStoreDefaults() -> (suite: String, defaults: UserDefaults) {
    let suite = "com.burnrate.community-tests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defaults.removePersistentDomain(forName: suite)
    return (suite, defaults)
}

private func communityStoreSettings(_ defaults: UserDefaults) -> SettingsStore {
    SettingsStore(defaults: defaults, persistMembershipSecretInKeychain: false)
}

private actor RecordingCommunityAPI: CommunityAPI {
    private(set) var snapshots: [CommunitySnapshotPayload] = []

    func postSnapshot(_ payload: CommunitySnapshotPayload) async throws {
        snapshots.append(payload)
    }

    func fetchRank(
        participantId: String,
        membershipSecret: String,
        window: CommunityRankWindow
    ) async throws -> CommunityRankResponse {
        CommunityRankResponse(
            window: window.kind == .utcDay ? "utcDay" : "rolling24h",
            day: window.day,
            participantCount: 6,
            rank: 2,
            yourSpendCents: 250,
            medianSpendCents: 100,
            p25SpendCents: 40,
            p75SpendCents: 200,
            maxSpendCents: 400,
            leaderboardNear: [
                CommunityLeaderboardEntry(rank: 2, nickname: "you", spendCents: 250, isYou: true)
            ]
        )
    }

    func deleteParticipant(participantId: String, membershipSecret: String) async throws {}
}
