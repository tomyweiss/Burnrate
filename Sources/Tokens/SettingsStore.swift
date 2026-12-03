import Foundation
import Security
import ServiceManagement
import TokensCore

@Observable
final class SettingsStore {
    private enum Keys {
        static let refreshIntervalSeconds = "refreshIntervalSeconds"
        static let anomalyThresholdDollars = "anomalyThresholdDollars"
        static let anomalyWindowMinutes = "anomalyWindowMinutes"
        static let anomalyCooldownMinutes = "anomalyCooldownMinutes"
        static let hideAmountInMenuBar = "hideAmountInMenuBar"
        static let statusBarShowsWindowSpend = "statusBarShowsWindowSpend"
        static let statusBarShowsCursorModels = "statusBarShowsCursorModels"
        static let statusBarShowsOtherModels = "statusBarShowsOtherModels"
        static let statusBarShowsGrokBot = "statusBarShowsGrokBot"
        static let statusBarShowsClaudeSpend = "statusBarShowsClaudeSpend"
        static let statusBarShowsClaudeFiveHour = "statusBarShowsClaudeFiveHour"
        static let statusBarShowsClaudeWeekly = "statusBarShowsClaudeWeekly"
        static let claudeCodeHintDismissed = "claudeCodeHintDismissed"
        static let awakeIntroDismissed = "awakeIntroDismissed"
        static let claudeLimitsEnabled = "claudeLimitsEnabled"
        static let autoCheckForUpdates = "autoCheckForUpdates"
        static let usageTimelinePreset = "usageTimelinePreset"
        static let billingDayOfMonth = "billingDayOfMonth"
        static let customRangeStart = "customRangeStart"
        static let customRangeEnd = "customRangeEnd"
        static let usageTimezoneIdentifier = "usageTimezoneIdentifier"
        static let showLocationSubtitle = "showLocationSubtitle"
        static let hideArchivedSessions = "hideArchivedSessions"
        static let blurSensitiveContent = "blurSensitiveContent"
        static let cursorEnabled = "cursorEnabled"
        static let claudeCodeEnabled = "claudeCodeEnabled"
        static let shareCommunityUsage = "shareCommunityUsage"
        static let communityParticipantId = "communityParticipantId"
        static let communityMembershipSecret = "communityMembershipSecret"
        static let keychainMembershipSecretAccount = "communityMembershipSecret"
        static let communityPendingPreviousNickname = "communityPendingPreviousNickname"
        static let communitySupersededParticipantId = "communitySupersededParticipantId"
        static let communityFallbackNickname = "communityFallbackNickname"
        static let communityCursorNicknameApplied = "communityCursorNicknameApplied"
        static let communitySettledNickname = "communitySettledNickname"
        /// Legacy keys cleared on load (random/anonymous nicknames removed).
        static let communityNickname = "communityNickname"
        static let communityNicknameSource = "communityNicknameSource"
        static let communityNicknameMigratedToCursorDefault = "communityNicknameMigratedToCursorDefault"
        static let visibleUsageTabs = "visibleUsageTabs"
    }

    /// Tabs shown in the main usage panel picker. Bench is off by default.
    static let defaultVisibleUsageTabs: [UsageTab] = UsageTab.allCases.filter { $0 != .bench }

    static let refreshIntervalOptions: [Double] = [15, 30, 60, 120, 300, 600]

    var refreshIntervalSeconds: Double {
        didSet {
            let nearest = Self.nearestInterval(refreshIntervalSeconds)
            if nearest != refreshIntervalSeconds {
                refreshIntervalSeconds = nearest
                return
            }
            defaults.set(refreshIntervalSeconds, forKey: Keys.refreshIntervalSeconds)
        }
    }

    var anomalyThresholdDollars: Double {
        didSet {
            let clamped = min(max(anomalyThresholdDollars, 1), 100)
            if clamped != anomalyThresholdDollars {
                anomalyThresholdDollars = clamped
                return
            }
            defaults.set(anomalyThresholdDollars, forKey: Keys.anomalyThresholdDollars)
        }
    }

    var anomalyWindowMinutes: Int {
        didSet {
            let clamped = min(max(anomalyWindowMinutes, 1), 60)
            if clamped != anomalyWindowMinutes {
                anomalyWindowMinutes = clamped
                return
            }
            defaults.set(anomalyWindowMinutes, forKey: Keys.anomalyWindowMinutes)
        }
    }

    var anomalyCooldownMinutes: Int {
        didSet {
            let clamped = min(max(anomalyCooldownMinutes, 1), 120)
            if clamped != anomalyCooldownMinutes {
                anomalyCooldownMinutes = clamped
                return
            }
            defaults.set(anomalyCooldownMinutes, forKey: Keys.anomalyCooldownMinutes)
        }
    }

    var statusBarShowsWindowSpend: Bool {
        didSet { defaults.set(statusBarShowsWindowSpend, forKey: Keys.statusBarShowsWindowSpend) }
    }

    var statusBarShowsCursorModels: Bool {
        didSet { defaults.set(statusBarShowsCursorModels, forKey: Keys.statusBarShowsCursorModels) }
    }

    var statusBarShowsOtherModels: Bool {
        didSet { defaults.set(statusBarShowsOtherModels, forKey: Keys.statusBarShowsOtherModels) }
    }

    var statusBarShowsGrokBot: Bool {
        didSet { defaults.set(statusBarShowsGrokBot, forKey: Keys.statusBarShowsGrokBot) }
    }

    /// Nil while `statusBarShowsClaudeSpend` has never been written. The menu bar
    /// reads this on every effective-value check, so the first write — including
    /// an explicit off from the implicit default — is an observable change.
    private(set) var statusBarClaudeSpendPreference: Bool? {
        didSet {
            if let statusBarClaudeSpendPreference {
                defaults.set(statusBarClaudeSpendPreference, forKey: Keys.statusBarShowsClaudeSpend)
            } else {
                defaults.removeObject(forKey: Keys.statusBarShowsClaudeSpend)
            }
        }
    }

    /// Stored Claude spend toggle. False when the key has never been written.
    /// Setting it records that choice and writes the key.
    var statusBarShowsClaudeSpend: Bool {
        get { statusBarClaudeSpendPreference ?? false }
        set { statusBarClaudeSpendPreference = newValue }
    }

    var statusBarShowsClaudeFiveHour: Bool {
        didSet { defaults.set(statusBarShowsClaudeFiveHour, forKey: Keys.statusBarShowsClaudeFiveHour) }
    }

    var statusBarShowsClaudeWeekly: Bool {
        didSet { defaults.set(statusBarShowsClaudeWeekly, forKey: Keys.statusBarShowsClaudeWeekly) }
    }

    /// Opt-in plan limits. Off until Task 6 wires the fetch. The 5h and weekly
    /// status-bar toggles stay hidden while this is false.
    var claudeLimitsEnabled: Bool {
        didSet { defaults.set(claudeLimitsEnabled, forKey: Keys.claudeLimitsEnabled) }
    }

    var claudeCodeHintDismissed: Bool {
        didSet { defaults.set(claudeCodeHintDismissed, forKey: Keys.claudeCodeHintDismissed) }
    }

    /// One-time Keep awake note. False until the user dismisses the card or starts a trip.
    var awakeIntroDismissed: Bool {
        didSet { defaults.set(awakeIntroDismissed, forKey: Keys.awakeIntroDismissed) }
    }

    /// Claude spend for the menu bar. The stored default is off, but a key that
    /// has never been written reads as on when Cursor is unavailable and Claude
    /// Code is installed. Reading that case does not store `true`, so a later
    /// Cursor sign-in falls back to off instead of keeping a launch-time write.
    func showsClaudeSpend(cursorAvailable: Bool, claudeInstalled: Bool) -> Bool {
        if let statusBarClaudeSpendPreference {
            return statusBarClaudeSpendPreference
        }
        return !cursorAvailable && claudeInstalled
    }

    func showClaudeCodeInMenuBar() {
        statusBarClaudeSpendPreference = true
        claudeCodeHintDismissed = true
    }

    func dismissClaudeCodeHint() {
        claudeCodeHintDismissed = true
    }

    func dismissAwakeIntro() {
        awakeIntroDismissed = true
    }

    /// True when the menu bar would show no figures. Uses the same Cursor
    /// suppression and implicit Claude spend default as `MenuBarState`.
    /// Defaults match a signed-in Cursor with Claude Code not installed, which
    /// is what community uploads used before source visibility existed.
    func hideAmountInMenuBar(cursorAvailable: Bool = true, claudeInstalled: Bool = false) -> Bool {
        MenuBarState.presentation(
            cursor: MenuBarState.Cursor(
                enabled: cursorEnabled,
                available: cursorAvailable,
                burnLevel: .calm,
                showsWindowSpend: statusBarShowsWindowSpend,
                showsCursorModels: statusBarShowsCursorModels,
                showsOtherModels: statusBarShowsOtherModels,
                showsGrokBot: statusBarShowsGrokBot,
                windowDollars: 0,
                spendIsPlaceholder: false,
                cursorModelsPercent: nil,
                otherModelsPercent: nil,
                grokBotPercent: nil
            ),
            claude: MenuBarState.Claude(
                installed: claudeInstalled,
                enabled: claudeCodeEnabled,
                burnLevel: .calm,
                showsSpend: showsClaudeSpend(
                    cursorAvailable: cursorAvailable,
                    claudeInstalled: claudeInstalled
                ),
                dollars: nil,
                spendIsPlaceholder: false,
                showsFiveHour: statusBarShowsClaudeFiveHour,
                fiveHourPercent: nil,
                showsWeekly: statusBarShowsClaudeWeekly,
                weeklyPercent: nil,
                limitsEnabled: claudeLimitsEnabled
            )
        ).statusText == nil
    }

    var showLocationSubtitle: Bool {
        didSet { defaults.set(showLocationSubtitle, forKey: Keys.showLocationSubtitle) }
    }

    var hideArchivedSessions: Bool {
        didSet { defaults.set(hideArchivedSessions, forKey: Keys.hideArchivedSessions) }
    }

    /// Blur session titles and prompt text (for screen recordings / demos).
    var blurSensitiveContent: Bool {
        didSet { defaults.set(blurSensitiveContent, forKey: Keys.blurSensitiveContent) }
    }

    /// Cursor usage is fetched when this is on. Defaults on.
    var cursorEnabled: Bool {
        didSet { defaults.set(cursorEnabled, forKey: Keys.cursorEnabled) }
    }

    /// Claude Code transcripts are read when this is on. Defaults on.
    var claudeCodeEnabled: Bool {
        didSet { defaults.set(claudeCodeEnabled, forKey: Keys.claudeCodeEnabled) }
    }

    var autoCheckForUpdates: Bool {
        didSet { defaults.set(autoCheckForUpdates, forKey: Keys.autoCheckForUpdates) }
    }

    var usageTimelinePreset: UsageTimelinePreset {
        didSet {
            defaults.set(usageTimelinePreset.rawValue, forKey: Keys.usageTimelinePreset)
            if usageTimelinePreset == .custom, oldValue != .custom {
                resetCustomRangeToLastSevenDays()
            }
        }
    }

    /// Start of the custom date range (day granularity, inclusive).
    /// Never in the future; never after `customRangeEnd`.
    var customRangeStart: Date {
        didSet {
            let clamped = Self.clampDayToToday(customRangeStart)
            if clamped != customRangeStart {
                customRangeStart = clamped
                return
            }
            defaults.set(customRangeStart, forKey: Keys.customRangeStart)
            if customRangeEnd < customRangeStart {
                customRangeEnd = customRangeStart
            }
        }
    }

    /// End of the custom date range (day granularity, inclusive).
    /// Never in the future; never before `customRangeStart`.
    var customRangeEnd: Date {
        didSet {
            let clamped = Self.clampDayToToday(customRangeEnd)
            if clamped != customRangeEnd {
                customRangeEnd = clamped
                return
            }
            defaults.set(customRangeEnd, forKey: Keys.customRangeEnd)
            if customRangeStart > customRangeEnd {
                customRangeStart = customRangeEnd
            }
        }
    }

    func resetCustomRangeToLastSevenDays() {
        let calendar = Calendar.current
        let todayStart = calendar.startOfDay(for: Date())
        customRangeEnd = todayStart
        customRangeStart = calendar.date(byAdding: .day, value: -6, to: todayStart) ?? todayStart
    }

    private static func clampDayToToday(_ date: Date) -> Date {
        let calendar = Calendar.current
        return min(calendar.startOfDay(for: date), calendar.startOfDay(for: Date()))
    }

    var billingDayOfMonth: Int {
        didSet {
            let clamped = min(max(billingDayOfMonth, 1), 31)
            if clamped != billingDayOfMonth {
                billingDayOfMonth = clamped
                return
            }
            defaults.set(billingDayOfMonth, forKey: Keys.billingDayOfMonth)
        }
    }

    /// `nil` means use the system timezone.
    var usageTimezoneIdentifier: String? {
        didSet {
            if let usageTimezoneIdentifier,
               TimeZone(identifier: usageTimezoneIdentifier) == nil {
                self.usageTimezoneIdentifier = nil
                return
            }
            if let usageTimezoneIdentifier {
                defaults.set(usageTimezoneIdentifier, forKey: Keys.usageTimezoneIdentifier)
            } else {
                defaults.removeObject(forKey: Keys.usageTimezoneIdentifier)
            }
        }
    }

    var resolvedTimeZone: TimeZone {
        if let usageTimezoneIdentifier,
           let timeZone = TimeZone(identifier: usageTimezoneIdentifier) {
            return timeZone
        }
        return .current
    }

    var usageWindow: UsageTimeWindow {
        UsageTimeWindow(
            preset: usageTimelinePreset,
            timeZone: resolvedTimeZone,
            billingDayOfMonth: billingDayOfMonth,
            customStart: customRangeStart,
            customEnd: customRangeEnd
        )
    }

    var launchAtLogin: Bool {
        didSet { applyLaunchAtLogin() }
    }

    /// Community usage sharing is always on for Burnrate users.
    var shareCommunityUsage: Bool {
        didSet { defaults.set(shareCommunityUsage, forKey: Keys.shareCommunityUsage) }
    }

    /// Anonymous participant UUID; generated on first launch.
    var communityParticipantId: String? {
        didSet {
            if let communityParticipantId {
                defaults.set(communityParticipantId, forKey: Keys.communityParticipantId)
            } else {
                defaults.removeObject(forKey: Keys.communityParticipantId)
            }
        }
    }

    /// Per-device membership secret proving possession of the participant row.
    var communityMembershipSecret: String? {
        didSet {
            if persistMembershipSecretInKeychain {
                if let communityMembershipSecret {
                    saveMembershipSecretToKeychain(communityMembershipSecret)
                } else {
                    deleteMembershipSecretFromKeychain()
                }
            } else if let communityMembershipSecret {
                defaults.set(communityMembershipSecret, forKey: Keys.communityMembershipSecret)
            } else {
                defaults.removeObject(forKey: Keys.communityMembershipSecret)
            }
        }
    }

    /// Old random nickname awaiting server reconciliation after upgrade to Cursor display names.
    var communityPendingPreviousNickname: String? {
        didSet {
            if let communityPendingPreviousNickname {
                defaults.set(
                    communityPendingPreviousNickname,
                    forKey: Keys.communityPendingPreviousNickname
                )
            } else {
                defaults.removeObject(forKey: Keys.communityPendingPreviousNickname)
            }
        }
    }

    /// Leaderboard name used when Cursor has no display name, such as Claude Code only.
    var communityFallbackNickname: String? {
        didSet {
            if let communityFallbackNickname {
                defaults.set(communityFallbackNickname, forKey: Keys.communityFallbackNickname)
            } else {
                defaults.removeObject(forKey: Keys.communityFallbackNickname)
            }
        }
    }

    /// True after a snapshot has been uploaded with the Cursor display name.
    /// Stops the Claude Code fallback name from being sent as a rename on every launch.
    var communityCursorNicknameApplied: Bool {
        didSet {
            defaults.set(communityCursorNicknameApplied, forKey: Keys.communityCursorNicknameApplied)
        }
    }

    /// Last real leaderboard name uploaded (Cursor or Claude). A different name is sent once as a rename.
    var communitySettledNickname: String? {
        didSet {
            if let communitySettledNickname {
                defaults.set(communitySettledNickname, forKey: Keys.communitySettledNickname)
            } else {
                defaults.removeObject(forKey: Keys.communitySettledNickname)
            }
        }
    }

    /// Participant id replaced during credential recovery; sent once so the server can retire the old row.
    var communitySupersededParticipantId: String? {
        didSet {
            if let communitySupersededParticipantId {
                defaults.set(
                    communitySupersededParticipantId,
                    forKey: Keys.communitySupersededParticipantId
                )
            } else {
                defaults.removeObject(forKey: Keys.communitySupersededParticipantId)
            }
        }
    }

    private(set) var visibleUsageTabRawValues: [String] {
        didSet {
            let validated = Self.validatedVisibleTabRawValues(visibleUsageTabRawValues)
            if validated != visibleUsageTabRawValues {
                visibleUsageTabRawValues = validated
                return
            }
            defaults.set(validated, forKey: Keys.visibleUsageTabs)
        }
    }

    var visibleUsageTabs: Set<UsageTab> {
        get { Set(visibleUsageTabRawValues.compactMap(UsageTab.init(rawValue:))) }
        set {
            visibleUsageTabRawValues = UsageTab.allCases
                .filter { newValue.contains($0) }
                .map(\.rawValue)
        }
    }

    func orderedVisibleUsageTabs() -> [UsageTab] {
        UsageTab.allCases.filter { visibleUsageTabs.contains($0) }
    }

    func isUsageTabVisible(_ tab: UsageTab) -> Bool {
        visibleUsageTabs.contains(tab)
    }

    func setUsageTabVisible(_ tab: UsageTab, visible: Bool) {
        var tabs = visibleUsageTabs
        if visible {
            tabs.insert(tab)
        } else {
            tabs.remove(tab)
        }
        visibleUsageTabs = tabs
    }

    /// Returns a tab raw value that is currently visible in the usage panel picker.
    func normalizedPanelTabSelection(_ panelTabRaw: String) -> String {
        let visible = orderedVisibleUsageTabs()
        guard let current = UsageTab(rawValue: panelTabRaw), visible.contains(current) else {
            return (visible.first ?? .models).rawValue
        }
        return panelTabRaw
    }

    private static func validatedVisibleTabRawValues(_ rawValues: [String]) -> [String] {
        let tabs = UsageTab.allCases.filter { rawValues.contains($0.rawValue) }
        if tabs.isEmpty {
            return defaultVisibleUsageTabs.map(\.rawValue)
        }
        return tabs.map(\.rawValue)
    }

    /// Stable leaderboard name for someone with no Cursor display name.
    /// Reuses a pending legacy nickname so a later Cursor sign-in can rename that same row.
    func ensureCommunityFallbackNickname() -> String {
        if let communityFallbackNickname {
            let trimmed = communityFallbackNickname.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        let pending = communityPendingPreviousNickname?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let nickname = (pending?.isEmpty == false) ? pending! : NicknameGenerator.random()
        communityFallbackNickname = nickname
        return nickname
    }

    /// Ensures a participant id exists; call when enabling sharing.
    func ensureCommunityParticipantId() -> String {
        if let communityParticipantId { return communityParticipantId }
        let id = UUID().uuidString.lowercased()
        communityParticipantId = id
        return id
    }

    /// Ensures a membership secret exists (32 random bytes, base64url).
    func ensureCommunityMembershipSecret() -> String {
        if let communityMembershipSecret { return communityMembershipSecret }
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        precondition(status == errSecSuccess, "SecRandomCopyBytes failed")
        let secret = Data(bytes)
            .base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        communityMembershipSecret = secret
        return secret
    }

    /// Re-issues local community credentials when the server no longer recognizes them.
    func resetCommunityCredentials() {
        communitySupersededParticipantId = communityParticipantId
        communityParticipantId = UUID().uuidString.lowercased()
        communityMembershipSecret = nil
        communityPendingPreviousNickname = nil
    }

    /// Queue server reconciliation when upgrading from random nicknames to Cursor display names.
    private func migrateLegacyCommunityNicknameSettings() {
        if communityPendingPreviousNickname == nil,
           defaults.string(forKey: Keys.communityNicknameSource) == "random",
           let legacyNickname = defaults.string(forKey: Keys.communityNickname)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !legacyNickname.isEmpty {
            communityPendingPreviousNickname = legacyNickname
        }
        defaults.removeObject(forKey: Keys.communityNickname)
        defaults.removeObject(forKey: Keys.communityNicknameSource)
        defaults.removeObject(forKey: Keys.communityNicknameMigratedToCursorDefault)
    }

    /// One-time move from the hide-amount bool to the three status-bar toggles.
    /// Existing new keys win, including a partial set. `didSet` does not run
    /// during init, so the first migration writes the keys itself.
    private static func migratedStatusBarFigures(_ defaults: UserDefaults) -> (spend: Bool, cursor: Bool, other: Bool) {
        let spendKey = Keys.statusBarShowsWindowSpend
        let cursorKey = Keys.statusBarShowsCursorModels
        let otherKey = Keys.statusBarShowsOtherModels
        let hasNewKeys = defaults.object(forKey: spendKey) != nil
            || defaults.object(forKey: cursorKey) != nil
            || defaults.object(forKey: otherKey) != nil
        if hasNewKeys {
            return (
                defaults.bool(forKey: spendKey),
                defaults.bool(forKey: cursorKey),
                defaults.bool(forKey: otherKey)
            )
        }
        let hidden = defaults.bool(forKey: Keys.hideAmountInMenuBar)
        let migrated = (spend: !hidden, cursor: false, other: false)
        defaults.set(migrated.spend, forKey: spendKey)
        defaults.set(migrated.cursor, forKey: cursorKey)
        defaults.set(migrated.other, forKey: otherKey)
        return migrated
    }

    private let defaults: UserDefaults
    /// Release builds keep the membership secret in Keychain. Burnrate-dev and other
    /// ad-hoc/local builds use UserDefaults so rebuilds do not break community auth.
    private let persistMembershipSecretInKeychain: Bool

    init(
        defaults: UserDefaults = .standard,
        persistMembershipSecretInKeychain: Bool = AppIdentity.persistMembershipSecretInKeychain
    ) {
        self.defaults = defaults
        self.persistMembershipSecretInKeychain = persistMembershipSecretInKeychain

        let refresh = defaults.object(forKey: Keys.refreshIntervalSeconds) as? Double
        refreshIntervalSeconds = Self.nearestInterval(refresh ?? 60)

        let threshold = defaults.object(forKey: Keys.anomalyThresholdDollars) as? Double
        anomalyThresholdDollars = threshold ?? 10

        let window = defaults.object(forKey: Keys.anomalyWindowMinutes) as? Int
        anomalyWindowMinutes = window ?? 10

        let cooldown = defaults.object(forKey: Keys.anomalyCooldownMinutes) as? Int
        anomalyCooldownMinutes = cooldown ?? 15

        let statusBar = Self.migratedStatusBarFigures(defaults)
        statusBarShowsWindowSpend = statusBar.spend
        statusBarShowsCursorModels = statusBar.cursor
        statusBarShowsOtherModels = statusBar.other
        statusBarShowsGrokBot = defaults.bool(forKey: Keys.statusBarShowsGrokBot)
        if defaults.object(forKey: Keys.statusBarShowsClaudeSpend) != nil {
            statusBarClaudeSpendPreference = defaults.bool(forKey: Keys.statusBarShowsClaudeSpend)
        } else {
            statusBarClaudeSpendPreference = nil
        }
        statusBarShowsClaudeFiveHour = defaults.bool(forKey: Keys.statusBarShowsClaudeFiveHour)
        statusBarShowsClaudeWeekly = defaults.bool(forKey: Keys.statusBarShowsClaudeWeekly)
        claudeLimitsEnabled = defaults.bool(forKey: Keys.claudeLimitsEnabled)
        claudeCodeHintDismissed = defaults.bool(forKey: Keys.claudeCodeHintDismissed)
        awakeIntroDismissed = defaults.bool(forKey: Keys.awakeIntroDismissed)
        showLocationSubtitle = defaults.bool(forKey: Keys.showLocationSubtitle)
        hideArchivedSessions = defaults.bool(forKey: Keys.hideArchivedSessions)
        blurSensitiveContent = defaults.bool(forKey: Keys.blurSensitiveContent)
        if defaults.object(forKey: Keys.cursorEnabled) == nil {
            cursorEnabled = true
        } else {
            cursorEnabled = defaults.bool(forKey: Keys.cursorEnabled)
        }
        if defaults.object(forKey: Keys.claudeCodeEnabled) == nil {
            claudeCodeEnabled = true
        } else {
            claudeCodeEnabled = defaults.bool(forKey: Keys.claudeCodeEnabled)
        }

        if defaults.object(forKey: Keys.autoCheckForUpdates) == nil {
            autoCheckForUpdates = true
        } else {
            autoCheckForUpdates = defaults.bool(forKey: Keys.autoCheckForUpdates)
        }

        if let presetRaw = defaults.string(forKey: Keys.usageTimelinePreset),
           let preset = UsageTimelinePreset(rawValue: presetRaw) {
            usageTimelinePreset = preset
        } else {
            usageTimelinePreset = .today
        }

        let billingDay = defaults.object(forKey: Keys.billingDayOfMonth) as? Int
        billingDayOfMonth = billingDay ?? 1

        let calendar = Calendar.current
        let todayStart = calendar.startOfDay(for: Date())
        let endDay: Date
        if let storedEnd = defaults.object(forKey: Keys.customRangeEnd) as? Date {
            endDay = min(calendar.startOfDay(for: storedEnd), todayStart)
        } else {
            endDay = todayStart
        }
        let startDay: Date
        if let storedStart = defaults.object(forKey: Keys.customRangeStart) as? Date {
            startDay = min(calendar.startOfDay(for: storedStart), endDay)
        } else {
            startDay = calendar.date(byAdding: .day, value: -6, to: todayStart) ?? todayStart
        }
        customRangeEnd = endDay
        customRangeStart = startDay

        usageTimezoneIdentifier = defaults.string(forKey: Keys.usageTimezoneIdentifier)

        shareCommunityUsage = true
        communityParticipantId = defaults.string(forKey: Keys.communityParticipantId)
        communityMembershipSecret = Self.loadMembershipSecret(
            defaults: defaults,
            persistInKeychain: persistMembershipSecretInKeychain,
            keychainAccount: Keys.keychainMembershipSecretAccount,
            legacyDefaultsKey: Keys.communityMembershipSecret
        )
        communityPendingPreviousNickname = defaults.string(
            forKey: Keys.communityPendingPreviousNickname
        )
        communityFallbackNickname = defaults.string(forKey: Keys.communityFallbackNickname)
        communityCursorNicknameApplied = defaults.bool(forKey: Keys.communityCursorNicknameApplied)
        communitySettledNickname = defaults.string(forKey: Keys.communitySettledNickname)
        communitySupersededParticipantId = defaults.string(
            forKey: Keys.communitySupersededParticipantId
        )

        if let savedTabs = defaults.stringArray(forKey: Keys.visibleUsageTabs) {
            visibleUsageTabRawValues = Self.validatedVisibleTabRawValues(savedTabs)
        } else {
            visibleUsageTabRawValues = Self.defaultVisibleUsageTabs.map(\.rawValue)
        }

        launchAtLogin = SMAppService.mainApp.status == .enabled
        migrateLegacyCommunityNicknameSettings()
    }

    static func nearestInterval(_ value: Double) -> Double {
        Self.refreshIntervalOptions.min(by: { abs($0 - value) < abs($1 - value) }) ?? 60
    }

    static func intervalLabel(_ seconds: Double) -> String {
        if seconds < 60 { return "\(Int(seconds))s" }
        let minutes = Int(seconds / 60)
        return "\(minutes)m"
    }

    static let knownTimeZones: [(id: String, label: String)] = {
        TimeZone.knownTimeZoneIdentifiers
            .sorted()
            .map { id in
                let timeZone = TimeZone(identifier: id)!
                let abbreviation = timeZone.abbreviation() ?? timeZone.identifier
                return (id, "\(id) (\(abbreviation))")
            }
    }()

    private func applyLaunchAtLogin() {
        let enabled = SMAppService.mainApp.status == .enabled
        do {
            if launchAtLogin, !enabled {
                try SMAppService.mainApp.register()
            } else if !launchAtLogin, enabled {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            let actual = SMAppService.mainApp.status == .enabled
            if launchAtLogin != actual {
                launchAtLogin = actual
            }
        }
    }

    private static func loadMembershipSecret(
        defaults: UserDefaults,
        persistInKeychain: Bool,
        keychainAccount: String,
        legacyDefaultsKey: String
    ) -> String? {
        if persistInKeychain {
            if let fromKeychain = readMembershipSecretFromKeychain(account: keychainAccount) {
                defaults.removeObject(forKey: legacyDefaultsKey)
                return fromKeychain
            }
            if let legacy = defaults.string(forKey: legacyDefaultsKey) {
                _ = saveMembershipSecretToKeychain(legacy, account: keychainAccount)
                defaults.removeObject(forKey: legacyDefaultsKey)
                return legacy
            }
            return nil
        }
        if let fromDefaults = defaults.string(forKey: legacyDefaultsKey) {
            return fromDefaults
        }
        if let fromKeychain = readMembershipSecretFromKeychain(account: keychainAccount) {
            defaults.set(fromKeychain, forKey: legacyDefaultsKey)
            return fromKeychain
        }
        return nil
    }

    private static func keychainServiceName() -> String {
        Bundle.main.bundleIdentifier ?? "com.burnrate.tokens"
    }

    @discardableResult
    private static func saveMembershipSecretToKeychain(
        _ secret: String,
        account: String = Keys.keychainMembershipSecretAccount
    ) -> Bool {
        guard let data = secret.data(using: .utf8) else { return false }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainServiceName(),
            kSecAttrAccount as String: account,
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecSuccess { return true }
        if status == errSecItemNotFound {
            var addQuery = query
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            return SecItemAdd(addQuery as CFDictionary, nil) == errSecSuccess
        }
        return false
    }

    private func saveMembershipSecretToKeychain(_ secret: String) {
        _ = Self.saveMembershipSecretToKeychain(secret)
    }

    private static func readMembershipSecretFromKeychain(account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainServiceName(),
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess,
              let data = item as? Data,
              let secret = String(data: data, encoding: .utf8) else {
            return nil
        }
        return secret
    }

    private func deleteMembershipSecretFromKeychain() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.keychainServiceName(),
            kSecAttrAccount as String: Keys.keychainMembershipSecretAccount,
        ]
        SecItemDelete(query as CFDictionary)
    }

    /// Allow-listed settings snapshot for community analytics uploads.
    func communityClientConfig(
        cursorAvailable: Bool = true,
        claudeInstalled: Bool = false
    ) -> CommunityClientConfig {
        let hiddenTabs = UsageTab.allCases
            .filter { !visibleUsageTabs.contains($0) }
            .map(\.rawValue)
            .sorted()
        let customTimezone = usageTimezoneIdentifier != nil
        return CommunityClientConfig(
            timelinePreset: usageTimelinePreset.rawValue,
            refreshIntervalSeconds: Int(refreshIntervalSeconds),
            anomalyThresholdDollars: Int(anomalyThresholdDollars),
            anomalyWindowMinutes: anomalyWindowMinutes,
            hideAmountInMenuBar: hideAmountInMenuBar(
                cursorAvailable: cursorAvailable,
                claudeInstalled: claudeInstalled
            ),
            autoCheckForUpdates: autoCheckForUpdates,
            launchAtLogin: launchAtLogin,
            hiddenTabs: hiddenTabs,
            customTimezone: customTimezone,
            billingDayOfMonth: billingDayOfMonth
        )
    }
}
