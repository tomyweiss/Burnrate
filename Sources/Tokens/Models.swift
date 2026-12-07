import Foundation
import TokensCore

struct UsageEventsResponse: Codable, Sendable {
    let totalUsageEventsCount: Int?
    let usageEventsDisplay: [UsageEvent]?
}

struct UsageEvent: Codable, Sendable, Hashable {
    let timestamp: String
    let model: String?
    let kind: String?
    let chargedCents: Double?
    let cursorTokenFee: Double?
    let isTokenBasedCall: Bool?
    let tokenUsage: TokenUsage?
    let usageBasedCosts: String?
    let conversationId: String?
    /// Billable request units. On request-based plans this is the only per-event
    /// billing signal Cursor populates; the dollar fields stay at zero.
    let requestsCosts: Double?

    var timestampMs: Double {
        Double(timestamp) ?? 0
    }

    var billingKind: BillingKind {
        BillingKind(rawKind: kind)
    }

    var requestUnits: Double {
        guard billingKind.isBillable else { return 0 }
        return requestsCosts ?? 0
    }

    var costCents: Double {
        if let chargedCents, chargedCents > 0 {
            return chargedCents
        }
        if let total = tokenUsage?.totalCents {
            return total + (cursorTokenFee ?? 0)
        }
        return 0
    }

    /// Dollar cost in cents, preferring Cursor's own per-event amount and falling
    /// back to request units priced by `rates` on request-based plans.
    func costCents(using rates: SpendRates) -> Double {
        let charged = costCents
        if charged > 0 { return charged }
        return rates.cents(forUnits: requestUnits, kind: billingKind)
    }

    var inputTokens: Int { tokenUsage?.inputTokens ?? 0 }
    var outputTokens: Int { tokenUsage?.outputTokens ?? 0 }
    var cacheReadTokens: Int { tokenUsage?.cacheReadTokens ?? 0 }
    var cacheWriteTokens: Int { tokenUsage?.cacheWriteTokens ?? 0 }

    var sessionKey: String {
        let id = conversationId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return id.isEmpty ? "unknown-session" : id
    }
}

struct TokenUsage: Codable, Sendable, Hashable {
    let inputTokens: Int?
    let outputTokens: Int?
    let cacheWriteTokens: Int?
    let cacheReadTokens: Int?
    let totalCents: Double?
    let discountPercentOff: Double?
}

/// How Cursor billed a usage event.
enum BillingKind: Sendable, Hashable {
    /// Covered by the plan's included allowance.
    case included
    /// Charged as on-demand spend beyond the included allowance.
    case usageBased
    /// Failed request; never billed.
    case errored
    case unknown

    init(rawKind: String?) {
        switch rawKind {
        case "USAGE_EVENT_KIND_INCLUDED_IN_BUSINESS", "USAGE_EVENT_KIND_INCLUDED_IN_PRO":
            self = .included
        case "USAGE_EVENT_KIND_USAGE_BASED":
            self = .usageBased
        case "USAGE_EVENT_KIND_ERRORED_NOT_CHARGED":
            self = .errored
        default:
            self = .unknown
        }
    }

    var isBillable: Bool { self != .errored }
}

/// How much of each included usage pool the plan has used.
///
/// Cursor reports these as percentages, not dollars. `totalPercentUsed` is
/// the combined allowance (`used / limit`). Cursor models is `autoPercentUsed`.
/// Other models is the API quota when that quota is real, and otherwise the
/// rest of the combined allowance. The numbers come from `usage-summary`, the
/// same billing cycle as spend. An omitted pool percent on that plan object is
/// proto3 leaving out zero, so both buckets still exist.
struct IncludedPools: Sendable, Hashable {
    /// Cursor Models pool (Grok, Composer), from `autoPercentUsed`.
    let cursorModelsPercent: Double
    /// Other Models pool (named models such as Claude).
    /// Nil only while the pools have not loaded. Zero is a real empty bucket.
    let otherModelsPercent: Double?
    /// False when a payload reports no separate Other Models bucket.
    /// The monthly summary always reports the bucket.
    let hasOtherModelsBucket: Bool

    /// Whole percent Cursor shows on the plan bars. Anything strictly between
    /// 0 and 1 is drawn as 1%, so a live pool does not read as empty.
    static func displayPercent(_ percent: Double) -> Int {
        if percent > 0, percent < 1 { return 1 }
        return Int(percent.rounded())
    }

    /// Parses `GET /api/usage-summary`. Nil for unlimited plans and for
    /// payloads that don't name both pools.
    static func parse(json: [String: Any]) -> IncludedPools? {
        if (json["isUnlimited"] as? Bool) == true {
            return nil
        }

        if let individual = dictionary(json["individualUsage"]),
           let plan = dictionary(individual["plan"]),
           let pools = pools(fromPlan: plan) {
            return pools
        }

        guard let cursor = percent(in: json["autoModelSelectedDisplayMessage"] as? String),
              let other = percent(in: json["namedModelSelectedDisplayMessage"] as? String)
        else {
            return nil
        }
        return IncludedPools(
            cursorModelsPercent: cursor,
            otherModelsPercent: other,
            hasOtherModelsBucket: true
        )
    }

    /// A present plan object is the individual-account shape. A missing
    /// percentage is proto3 omitting zero, not a missing pool.
    private static func pools(fromPlan plan: [String: Any]) -> IncludedPools? {
        let hasAuto = isPresent(plan["autoPercentUsed"])
        let hasApi = isPresent(plan["apiPercentUsed"])
        let hasAllowance = isPresent(plan["enabled"]) || isPresent(plan["limit"]) || isPresent(plan["used"])
        guard hasAuto || hasApi || hasAllowance else { return nil }

        if hasAuto, finitePercent(plan["autoPercentUsed"]) == nil { return nil }
        if hasApi, finitePercent(plan["apiPercentUsed"]) == nil { return nil }

        let auto = finitePercent(plan["autoPercentUsed"]) ?? 0
        let api = finitePercent(plan["apiPercentUsed"]) ?? 0
        return IncludedPools(
            cursorModelsPercent: auto,
            otherModelsPercent: otherModelsPercent(
                auto: auto,
                api: api,
                total: finitePercent(plan["totalPercentUsed"])
            ),
            hasOtherModelsBucket: true
        )
    }

    /// Share of the included allowance used by named models.
    ///
    /// `apiPercentUsed` is its own quota. On a shared allowance that quota
    /// stays 0 while named-model spend is inside `totalPercentUsed`
    /// (`used / limit`). That leftover, after Cursor models, is this ring.
    /// A real API quota (it can sit near 100 while the total does not) is
    /// kept as reported.
    static func otherModelsPercent(auto: Double, api: Double, total: Double?) -> Double {
        guard api == 0, let total, total > auto + 0.5 else { return api }
        return max(0, total - auto)
    }

    private static func dictionary(_ value: Any?) -> [String: Any]? {
        value as? [String: Any]
    }

    private static func isPresent(_ value: Any?) -> Bool {
        guard let value, !(value is NSNull) else { return false }
        return true
    }

    private static func finitePercent(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber else { return nil }
        let double = number.doubleValue
        guard double.isFinite, double >= 0 else { return nil }
        return double
    }

    /// Pulls `98` or `98.5` out of `"You've used 98% of your included total usage"`.
    static func percent(in message: String?) -> Double? {
        guard let message, let pctIndex = message.firstIndex(of: "%") else { return nil }
        let before = message[..<pctIndex]
        let start = before.lastIndex(where: { !$0.isNumber && $0 != "." })
            .map { before.index(after: $0) } ?? before.startIndex
        guard let value = Double(before[start...]), value.isFinite, value >= 0 else { return nil }
        return value
    }
}

/// Weekly included usage for Grok Bot, from `POST /api/dashboard/get-sand-usage-status`.
///
/// Nil when the account has no personal allowance. A missing percent is not
/// zero: an account with nothing included must not draw a full bar.
struct GrokBotUsage: Sendable, Hashable {
    let percentUsed: Double
    let resetsAt: Date?
    /// Unified billing: Cursor and Grok Bot draw from this one weekly pool, and
    /// `usage-summary` keeps reporting its old monthly pools at 0%.
    var isUnified: Bool = false

    func resetCaption(timeZone: TimeZone = .current) -> String? {
        guard let resetsAt else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "MMM d"
        return formatter.string(from: resetsAt)
    }

    func meterCaption(timeZone: TimeZone = .current) -> String {
        let percent = "\(IncludedPools.displayPercent(percentUsed))%"
        guard let reset = resetCaption(timeZone: timeZone) else { return percent }
        return "\(percent) · resets \(reset)"
    }

    static func parse(json: [String: Any]) -> GrokBotUsage? {
        if isTrue(json["usesPooledEnterpriseAllowance"]) || isTrue(json["includedLimitZero"]) {
            return nil
        }
        guard isTrue(json["hasNonZeroIncludedLimit"]),
              let percent = finitePercent(json["usagePercent"])
        else {
            return nil
        }
        return GrokBotUsage(
            percentUsed: percent,
            resetsAt: resetDate(json["nextResetTimestampUtc"]),
            isUnified: isTrue(json["isUnified"])
        )
    }

    private static func isTrue(_ value: Any?) -> Bool {
        (value as? Bool) == true
    }

    private static func finitePercent(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber else { return nil }
        let double = number.doubleValue
        guard double.isFinite, double >= 0 else { return nil }
        return double
    }

    /// ISO-8601 strings, or a finite number of milliseconds (seconds when the
    /// magnitude is too small to be a modern millisecond timestamp).
    private static func resetDate(_ value: Any?) -> Date? {
        if let string = value as? String {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = formatter.date(from: string) { return date }
            formatter.formatOptions = [.withInternetDateTime]
            return formatter.date(from: string)
        }
        guard let number = value as? NSNumber else { return nil }
        let raw = number.doubleValue
        guard raw.isFinite, raw > 0 else { return nil }
        let seconds = raw >= 10_000_000_000 ? raw / 1000 : raw
        return Date(timeIntervalSince1970: seconds)
    }
}

/// On-demand and included dollar totals for the current billing cycle, in cents.
///
/// Parsed from `GET /api/usage-summary`. Team spend (`SpendSummary`) is preferred
/// in the UI when Cursor has returned it, because that is the cycle caption.
struct CycleSpend: Sendable, Hashable {
    let onDemandCents: Double
    let includedCents: Double

    /// Individual on-demand spend, then the team pool. Included spend is
    /// `plan.breakdown.total` (included allowance plus bonus).
    static func parse(json: [String: Any]) -> CycleSpend? {
        let individual = dictionary(json["individualUsage"])
        let team = dictionary(json["teamUsage"])
        let onDemand = onDemandCents(in: individual.flatMap { dictionary($0["onDemand"]) })
            ?? onDemandCents(in: team.flatMap { dictionary($0["onDemand"]) })
        let included = includedCents(in: individual.flatMap { dictionary($0["plan"]) })
        guard onDemand != nil || included != nil else { return nil }
        return CycleSpend(onDemandCents: onDemand ?? 0, includedCents: included ?? 0)
    }

    private static func onDemandCents(in onDemand: [String: Any]?) -> Double? {
        guard let onDemand else { return nil }
        return finiteCents(onDemand["used"])
    }

    private static func includedCents(in plan: [String: Any]?) -> Double? {
        guard let plan else { return nil }
        if let breakdown = dictionary(plan["breakdown"]) {
            if let total = finiteCents(breakdown["total"]) { return total }
            let included = finiteCents(breakdown["included"]) ?? 0
            let bonus = finiteCents(breakdown["bonus"]) ?? 0
            if finiteCents(breakdown["included"]) != nil || finiteCents(breakdown["bonus"]) != nil {
                return included + bonus
            }
        }
        return nil
    }

    private static func dictionary(_ value: Any?) -> [String: Any]? {
        value as? [String: Any]
    }

    private static func finiteCents(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber else { return nil }
        let double = number.doubleValue
        guard double.isFinite, double >= 0 else { return nil }
        return double
    }
}

/// Billing-cycle spend totals for the signed-in user, straight from Cursor.
struct SpendSummary: Codable, Sendable, Hashable {
    /// On-demand spend beyond the included allowance, in cents.
    let onDemandCents: Double
    /// Spend absorbed by the plan's included allowance, in cents.
    let includedCents: Double
    let cycleStartMs: Double

    var totalCents: Double { onDemandCents + includedCents }
}

/// How a cycle's spend splits between the included allowance and on-demand.
/// Drives the stacked spend bar: the two fractions sum to 1 when there is
/// any spend, and are both 0 when there is none.
struct SpendSplit: Sendable, Hashable {
    let includedCents: Double
    let onDemandCents: Double

    var totalCents: Double { includedCents + onDemandCents }

    var includedFraction: Double {
        guard totalCents > 0 else { return 0 }
        return min(max(includedCents / totalCents, 0), 1)
    }

    var onDemandFraction: Double {
        guard totalCents > 0 else { return 0 }
        return min(max(onDemandCents / totalCents, 0), 1)
    }
}

/// Converts request units into cents, calibrated against `SpendSummary` totals.
///
/// Request-based plans report no per-event dollar amount, so the only way to
/// attribute spend to a session or model is to price each event's request units
/// using the cycle-wide rate Cursor implies.
struct SpendRates: Codable, Sendable, Hashable {
    let includedCentsPerUnit: Double
    let usageBasedCentsPerUnit: Double
    let computedAt: Date

    static let unavailable = SpendRates(
        includedCentsPerUnit: 0,
        usageBasedCentsPerUnit: 0,
        computedAt: .distantPast
    )

    var isAvailable: Bool {
        includedCentsPerUnit > 0 || usageBasedCentsPerUnit > 0
    }

    func cents(forUnits units: Double, kind: BillingKind) -> Double {
        guard units > 0 else { return 0 }
        switch kind {
        case .errored:
            return 0
        case .included:
            return units * includedCentsPerUnit
        case .usageBased, .unknown:
            return units * usageBasedCentsPerUnit
        }
    }

    /// Derives per-unit rates by spreading cycle spend across the cycle's request units.
    static func calibrate(summary: SpendSummary, cycleEvents: [UsageEvent]) -> SpendRates {
        var includedUnits: Double = 0
        var usageBasedUnits: Double = 0
        for event in cycleEvents {
            switch event.billingKind {
            case .included:
                includedUnits += event.requestUnits
            case .usageBased, .unknown:
                usageBasedUnits += event.requestUnits
            case .errored:
                continue
            }
        }

        return SpendRates(
            includedCentsPerUnit: includedUnits > 0 ? summary.includedCents / includedUnits : 0,
            usageBasedCentsPerUnit: usageBasedUnits > 0 ? summary.onDemandCents / usageBasedUnits : 0,
            computedAt: Date()
        )
    }
}

struct SessionUsage: Identifiable, Sendable, Hashable {
    var id: String { conversationId }
    let conversationId: String
    let name: String?
    let workspaceName: String?
    let isCloud: Bool
    let isArchived: Bool
    /// A Grok Build Project. Its children are the worker agents it assigned tasks to.
    var isProject: Bool = false
    let repoName: String?
    let branchName: String?
    /// Cost from this conversation's own billing events (excludes subagents).
    let ownCostCents: Double
    /// `ownCostCents` plus all descendant subagent costs.
    let costCents: Double
    let inputTokens: Int
    let outputTokens: Int
    let cacheReadTokens: Int
    let cacheWriteTokens: Int
    let eventCount: Int
    let lastTimestampMs: Double
    /// Models used in this session, sorted by that session's per-model cost desc.
    let models: [String]
    /// Immediate parent conversation when this session is a subagent.
    let parentConversationId: String?
    /// Direct child subagent conversation ids (not transitive).
    let childConversationIds: [String]
    /// Started by a Cursor Automation rather than by someone on this Mac.
    var isAutomation = false

    var isSubagent: Bool { parentConversationId != nil }
    var hasSubagents: Bool { !childConversationIds.isEmpty }
    var isAutomationRun: Bool {
        GrokBotAutomations.isRun(conversationId: conversationId, models: models)
    }
    var isAutomationGroup: Bool { conversationId == GrokBotAutomations.groupId }
    var isDream: Bool { GrokBotAutomations.dreamAgentId(conversationId) != nil }

    var costDollars: Double { costCents / 100.0 }
    var ownCostDollars: Double { ownCostCents / 100.0 }

    var totalTokens: Int {
        inputTokens + outputTokens + cacheReadTokens + cacheWriteTokens
    }

    var displayName: String {
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !trimmed.isEmpty { return DisplayText.sanitize(trimmed) }
        if isAutomationGroup { return "Automation runs without an agent" }
        if isAutomationRun { return "Automation run" }
        if isDream { return "Nightly memory run" }
        if conversationId.hasPrefix("sand-subagent-") { return "Grok Bot task" }
        let short = conversationId.count > 8
            ? String(conversationId.prefix(8))
            : conversationId
        return "Session \(short)"
    }

    /// Workspace and git branch, for a Claude Code session row.
    var claudeLocationSubtitle: String? {
        var parts: [String] = []
        let workspace = workspaceName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !workspace.isEmpty { parts.append(workspace) }
        let branch = branchName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !branch.isEmpty { parts.append(branch) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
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

    func enriched(with meta: SessionMeta?) -> SessionUsage {
        guard let meta else { return self }
        return SessionUsage(
            conversationId: conversationId,
            name: meta.name ?? name,
            workspaceName: meta.workspaceName ?? workspaceName,
            isCloud: meta.isCloud || isCloud || conversationId.hasPrefix("bc-"),
            isArchived: meta.isArchived || isArchived,
            isProject: meta.isProject || isProject,
            repoName: meta.repoName ?? repoName,
            branchName: meta.branchName ?? branchName,
            ownCostCents: ownCostCents,
            costCents: costCents,
            inputTokens: inputTokens,
            outputTokens: outputTokens,
            cacheReadTokens: cacheReadTokens,
            cacheWriteTokens: cacheWriteTokens,
            eventCount: eventCount,
            lastTimestampMs: lastTimestampMs,
            models: models,
            parentConversationId: parentConversationId,
            childConversationIds: childConversationIds,
            isAutomation: meta.isAutomation || isAutomation
        )
    }
}

struct ModelUsage: Identifiable, Sendable, Hashable {
    var id: String { model }
    let model: String
    let costCents: Double
    /// Median cost per usage event (request), in cents.
    let medianCostCents: Double
    let inputTokens: Int
    let outputTokens: Int
    let cacheReadTokens: Int
    let cacheWriteTokens: Int
    let eventCount: Int
    let sessions: [SessionUsage]

    var costDollars: Double { costCents / 100.0 }

    /// Average cost per usage event (request) for this model.
    var averageCostDollars: Double {
        guard eventCount > 0 else { return 0 }
        return costDollars / Double(eventCount)
    }

    var medianCostDollars: Double { medianCostCents / 100.0 }

    var totalTokens: Int {
        inputTokens + outputTokens + cacheReadTokens + cacheWriteTokens
    }

    func withSessions(_ sessions: [SessionUsage]) -> ModelUsage {
        ModelUsage(
            model: model,
            costCents: costCents,
            medianCostCents: medianCostCents,
            inputTokens: inputTokens,
            outputTokens: outputTokens,
            cacheReadTokens: cacheReadTokens,
            cacheWriteTokens: cacheWriteTokens,
            eventCount: eventCount,
            sessions: sessions
        )
    }
}

/// A user prompt with the cost attributed to it: every usage event in the same
/// conversation from the prompt's timestamp until the next prompt.
struct PromptUsage: Identifiable, Sendable, Hashable {
    var id: String { "\(conversationId):\(bubbleId)" }
    let conversationId: String
    let bubbleId: String
    let text: String
    let createdAtMs: Double
    let sessionName: String?
    let costCents: Double
    let eventCount: Int
    /// Total tokens (in + out + cache) across the prompt's events.
    let totalTokens: Int
    /// Timestamp of the last usage event attributed to this prompt.
    let lastEventMs: Double
    /// Models used to answer this prompt, sorted by cost desc.
    let models: [String]
    /// Skills (slash commands) mentioned in the prompt.
    let skills: [String]

    var costDollars: Double { costCents / 100.0 }

    /// Approximate response duration: first prompt keystroke to last billed event.
    var durationSeconds: Double {
        // Ignore synthetic/unknown timestamps (0 or pre-2001) so missing createdAt
        // does not yield a multi-decade duration.
        guard eventCount > 0, createdAtMs > 1_000_000_000_000, lastEventMs > createdAtMs else {
            return 0
        }
        return (lastEventMs - createdAtMs) / 1000
    }

    /// First line of the prompt, for compact display.
    var headline: String {
        CursorPromptText.headline(text)
    }

    /// Full prompt text with terminal prompt glyphs removed for display.
    var displayText: String {
        DisplayText.sanitize(CursorPromptText.visible(text))
    }
}

/// Aggregated cost for one skill (slash command) across the window.
struct SkillUsage: Identifiable, Sendable, Hashable {
    var id: String { skill }
    let skill: String
    let costCents: Double
    /// Median cost per use, in cents.
    let medianCostCents: Double
    let invocationCount: Int
    let eventCount: Int
    let lastUsedMs: Double

    var costDollars: Double { costCents / 100.0 }

    var averageCostDollars: Double {
        guard invocationCount > 0 else { return 0 }
        return costDollars / Double(invocationCount)
    }

    var medianCostDollars: Double { medianCostCents / 100.0 }
}

enum Stats {
    static func median(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        let mid = sorted.count / 2
        return sorted.count.isMultiple(of: 2)
            ? (sorted[mid - 1] + sorted[mid]) / 2
            : sorted[mid]
    }
}

struct UsageSnapshot: Sendable {
    let windowCostCents: Double
    let recentCostCents: Double
    let models: [ModelUsage]
    /// All sessions (roots and subagents) with hierarchy + rolled-up cost, sorted by cost desc.
    let sessionsAcrossModels: [SessionUsage]
    /// Root-session prompts with subagent work folded in; used by Feed / Skills / parent detail.
    let prompts: [PromptUsage]
    /// Subagent sessions' own prompts (events not folded to parent); used by subagent detail.
    let subagentPrompts: [PromptUsage]
    /// Per-skill cost breakdown, sorted by cost desc.
    let skills: [SkillUsage]
    /// Variable-length buckets for the active timeline window.
    let sparklineCostCents: [Double]
    let window: UsageTimeWindow
    let eventCount: Int
    let fetchedAt: Date
    /// Active Grok Bot automations, for explaining runs and the agents that own them.
    var grokBotAutomations: [GrokBotAutomations.Owned] = []

    var windowDollars: Double { windowCostCents / 100.0 }
    var recentDollars: Double { recentCostCents / 100.0 }

    /// Root sessions only (subagents hidden from the top-level Sessions list).
    var rootSessions: [SessionUsage] {
        sessionsAcrossModels.filter { !$0.isSubagent }
    }

    func session(id: String) -> SessionUsage? {
        sessionsAcrossModels.first { $0.conversationId == id }
    }

    func childSessions(of parent: SessionUsage) -> [SessionUsage] {
        let order = Dictionary(uniqueKeysWithValues: parent.childConversationIds.enumerated().map { ($1, $0) })
        return sessionsAcrossModels
            .filter { $0.parentConversationId == parent.conversationId }
            .sorted {
                let lhs = order[$0.conversationId] ?? Int.max
                let rhs = order[$1.conversationId] ?? Int.max
                if lhs != rhs { return lhs < rhs }
                return $0.lastTimestampMs > $1.lastTimestampMs
            }
    }

    /// Automations to list on a session's detail: all active ones for the
    /// unlinked-runs group, the agent's own for a Grok Bot agent.
    func automations(for session: SessionUsage) -> [GrokBotAutomations.Owned] {
        if session.isAutomationGroup { return grokBotAutomations }
        return grokBotAutomations.filter { $0.agentId == session.conversationId }
    }

    /// "run" when every child is a scheduled run (automation or nightly memory), else "subagent".
    func childNoun(for session: SessionUsage) -> String {
        if session.isProject { return "worker" }
        guard session.hasSubagents else { return "subagent" }
        let allRuns = session.childConversationIds.allSatisfy { id in
            if GrokBotAutomations.dreamAgentId(id) != nil { return true }
            return id.hasPrefix("sand-subagent-") && self.session(id: id)?.isAutomationRun == true
        }
        return allRuns ? "run" : "subagent"
    }

    func prompts(for session: SessionUsage) -> [PromptUsage] {
        let source = session.isSubagent ? subagentPrompts : prompts
        return source.filter { $0.conversationId == session.conversationId }
    }

    static let empty = UsageSnapshot(
        windowCostCents: 0,
        recentCostCents: 0,
        models: [],
        sessionsAcrossModels: [],
        prompts: [],
        subagentPrompts: [],
        skills: [],
        sparklineCostCents: Array(repeating: 0, count: 24),
        window: UsageTimeWindow(preset: .today, timeZone: .current),
        eventCount: 0,
        fetchedAt: .distantPast
    )
}

enum TokensError: Error, LocalizedError, Sendable {
    case databaseNotFound
    case tokenNotFound
    case safeStorageLocked
    case invalidToken
    case httpStatus(Int)
    case apiMessage(String)
    case decodingFailed
    case tooManyPages
    case spendUnavailable

    var errorDescription: String? {
        switch self {
        case .databaseNotFound:
            "Cursor database not found. Sign in to the Cursor app or run `agent login`."
        case .tokenNotFound:
            "No Cursor session found. Sign in to the Cursor app or run `agent login`, then refresh."
        case .safeStorageLocked:
            "Cursor's session is encrypted. Choose Always Allow when Burnrate asks for \"Cursor Safe Storage\" in Keychain, then refresh."
        case .invalidToken:
            "Could not parse Cursor auth token."
        case .httpStatus(let code):
            "Cursor API returned HTTP \(code)."
        case .apiMessage(let message):
            message
        case .decodingFailed:
            "Could not decode usage response."
        case .tooManyPages:
            "Too many usage events to load for the selected timeline."
        case .spendUnavailable:
            "Cursor did not report spend totals for this account."
        }
    }
}
