import SwiftUI

enum SessionPromptSort: String, CaseIterable, Identifiable {
    case newest
    case cost

    var id: String { rawValue }

    var title: String {
        switch self {
        case .newest: "New → Old"
        case .cost: "High → Low"
        }
    }

    static var pillPickerOptions: [PillPicker<SessionPromptSort>.Option] {
        allCases.map { option in
            PillPicker.Option(
                value: option,
                title: option == .newest ? "Newest" : "Cost",
                icon: option == .newest ? "clock" : "dollarsign",
                help: option == .newest ? "Newest" : "Cost"
            )
        }
    }
}

private enum SessionDetailTab: String, CaseIterable, Identifiable {
    case prompts
    case subagents

    var id: String { rawValue }
}

/// Drill-in view for one session: prompts and (when present) child subagents.
struct SessionDetailView: View {
    let session: SessionUsage
    let prompts: [PromptUsage]
    let subagents: [SessionUsage]
    let windowCostCents: Double
    /// What the children are called: "subagent", or "run" for automation runs.
    var childNoun: String = "subagent"
    /// Grok Bot automations behind this session's runs.
    var automations: [GrokBotAutomations.Owned] = []
    let onBack: () -> Void
    var onOpenSubagent: ((SessionUsage) -> Void)? = nil
    /// Claude Code transcript `.jsonl`. Nil keeps the Cursor location lookup.
    var transcriptPath: String? = nil
    /// Show workspace and git branch in the subtitle.
    var includesBranch: Bool = false

    @AppStorage("sessionPromptSort") private var sortRaw = SessionPromptSort.newest.rawValue
    @State private var detailTab: SessionDetailTab = .prompts
    @State private var searchText = ""
    @State private var isSearchPresented = false
    @State private var storageLocation: SessionStorageLocation?
    @State private var didCopySourcePath = false
    @State private var showsAutomations = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.blurSensitiveContent) private var blurSensitiveContent
    @Environment(\.costStyle) private var costStyle

    private var showsSubagentTabs: Bool { session.hasSubagents }

    private var sort: Binding<SessionPromptSort> {
        Binding(
            get: { SessionPromptSort(rawValue: sortRaw) ?? .newest },
            set: { sortRaw = $0.rawValue }
        )
    }

    private var sortedPrompts: [PromptUsage] {
        switch sort.wrappedValue {
        case .newest:
            prompts.sorted { $0.createdAtMs > $1.createdAtMs }
        case .cost:
            prompts.sorted {
                $0.costCents == $1.costCents
                    ? $0.createdAtMs > $1.createdAtMs
                    : $0.costCents > $1.costCents
            }
        }
    }

    private var sortedSubagents: [SessionUsage] {
        switch sort.wrappedValue {
        case .newest:
            subagents.sorted {
                $0.lastTimestampMs == $1.lastTimestampMs
                    ? $0.ownCostCents > $1.ownCostCents
                    : $0.lastTimestampMs > $1.lastTimestampMs
            }
        case .cost:
            subagents.sorted {
                $0.ownCostCents == $1.ownCostCents
                    ? $0.lastTimestampMs > $1.lastTimestampMs
                    : $0.ownCostCents > $1.ownCostCents
            }
        }
    }

    private var filteredPrompts: [PromptUsage] {
        sortedPrompts.filter { ListSearch.prompt($0, query: searchText) }
    }

    private var filteredSubagents: [SessionUsage] {
        sortedSubagents.filter { ListSearch.session($0, query: searchText) }
    }

    private var searchPlaceholder: String {
        if showsSubagentTabs, detailTab == .subagents {
            return "Search \(childNoun)s"
        }
        return "Search prompts"
    }

    private func childCountText(_ n: Int) -> String {
        "\(n) \(childNoun)\(n == 1 ? "" : "s")"
    }

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.horizontal, 12)
                .padding(.bottom, 8)

            if session.isAutomationGroup || !automations.isEmpty {
                automationsSection
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
            }

            controlRow

            if !showsSubagentTabs || detailTab == .prompts {
                promptsBody
            } else {
                subagentsBody
            }
        }
        .onAppear {
            if !showsSubagentTabs {
                detailTab = .prompts
            } else if prompts.isEmpty {
                detailTab = .subagents
            }
        }
        .task(id: session.conversationId) {
            if let transcriptPath {
                storageLocation = SessionStorageLocation(
                    kind: .claudeTranscript,
                    fileURL: URL(fileURLWithPath: transcriptPath),
                    workspacePath: nil,
                    detail: session.isSubagent ? "Subagent transcript" : "Claude Code transcript"
                )
            } else {
                storageLocation = SessionLocationCatalog.resolve(
                    conversationId: session.conversationId,
                    parentConversationId: session.parentConversationId
                )
            }
        }
    }

    private var controlRow: some View {
        HStack(spacing: 8) {
            if showsSubagentTabs {
                detailTabPicker
            }

            SectionSearchControl(
                text: $searchText,
                isPresented: $isSearchPresented,
                placeholder: searchPlaceholder,
                reduceMotion: reduceMotion
            ) {
                sessionSortPicker
                    .fixedSize()
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }

    private var detailTabPicker: some View {
        PillPicker(
            selection: $detailTab,
            options: SessionDetailTab.allCases.map { tab in
                PillPicker.Option(
                    value: tab,
                    title: tab == .prompts ? "Prompts" : "\(childNoun.capitalized)s"
                )
            },
            size: .compact,
            style: .flat
        )
        .fixedSize()
        .onChange(of: detailTab) { _, _ in
            searchText = ""
            isSearchPresented = false
            MenuBarPanelKeeper.keepOpen()
        }
    }

    private var sessionSortPicker: some View {
        PillPicker(
            selection: sort,
            options: SessionPromptSort.pillPickerOptions,
            size: .compact,
            style: .flat
        )
        .onChange(of: sortRaw) { _, _ in
            MenuBarPanelKeeper.keepOpen()
        }
    }

    @ViewBuilder
    private var promptsBody: some View {
        if prompts.isEmpty {
            Text(emptyPromptsMessage)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                .padding(.horizontal, 24)
                .padding(.vertical, 24)
        } else if filteredPrompts.isEmpty {
            Text(ListSearch.noMatchesMessage(searchText))
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                .padding(.vertical, 24)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(filteredPrompts) { prompt in
                        PromptRowView(prompt: prompt, showSessionName: false)
                        Divider().opacity(0.35)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 8)
            }
        }
    }

    private var emptyPromptsMessage: String {
        if session.isAutomationGroup {
            return "Automations are scheduled, not prompted. Their runs are listed under Runs."
        }
        if session.isAutomationRun {
            return "A scheduled run in Grok Bot's cloud. Its transcript is not stored on this Mac."
        }
        if session.isDream {
            return "Grok Bot's nightly pass over this agent's memory. It has no prompts."
        }
        if session.conversationId.hasPrefix("sand-subagent-") {
            return "No local transcript for this Grok Bot task"
        }
        if session.isCloud, session.isSubagent {
            return "Grok Build keeps this worker's conversation in the cloud"
        }
        if session.isCloud {
            return "Cloud agent prompts are not stored on this Mac"
        }
        return "No prompts recorded for this session"
    }

    /// Which automations could be behind these runs. Grok Bot keeps no schedule or
    /// run ids on this Mac, so a run is only matched when it also billed its agent.
    private var automationsSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            if session.isAutomationGroup {
                Text("Grok Bot automations run on a schedule in the cloud, and each run is billed on its own. Burnrate reads Grok Bot's run history to name each run and list it under its agent. Grok Bot keeps only each automation's latest 20 runs, so runs that dropped out before Burnrate saw them are collected here.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !automations.isEmpty {
                DisclosureGroup(isExpanded: $showsAutomations) {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(automations, id: \.self) { automation in
                            Text(automationLine(automation))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .privacyBlurred(blurSensitiveContent)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 2)
                } label: {
                    Text(automations.count == 1 ? "1 active automation" : "\(automations.count) active automations")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                .onChange(of: showsAutomations) { _, _ in MenuBarPanelKeeper.keepOpen() }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func automationLine(_ automation: GrokBotAutomations.Owned) -> String {
        guard session.isAutomationGroup else { return automation.name }
        return "\(automation.agentName ?? "Unknown agent") · \(automation.name)"
    }

    @ViewBuilder
    private var subagentsBody: some View {
        if filteredSubagents.isEmpty {
            Text(
                subagents.isEmpty
                    ? "No \(childNoun)s for this session"
                    : ListSearch.noMatchesMessage(searchText)
            )
            .font(.callout)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            .padding(.vertical, 24)
        } else {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                subagentCostSummary
                    .padding(.horizontal, 8)
                    .padding(.bottom, 6)

                ForEach(filteredSubagents) { child in
                    SessionRowView(
                        session: child.withDisplayedCost(child.ownCostCents),
                        windowCostCents: max(windowCostCents, session.costCents),
                        showModelChips: true,
                        showShareBar: true,
                        showLocationSubtitle: false,
                        showsStorageBadges: !includesBranch,
                        includesBranch: includesBranch,
                        onOpen: {
                            onOpenSubagent?(child)
                        }
                    )
                    Divider().opacity(0.35)
                }
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 8)
        }
        }
    }

    private var subagentCostSummary: some View {
        let subagentTotal = subagents.reduce(0.0) { $0 + $1.ownCostCents }
        return VStack(alignment: .leading, spacing: 4) {
            Text("Own \(MoneyFormat.stringFromCents(session.ownCostCents, style: costStyle)) · \(childNoun.capitalized)s \(MoneyFormat.stringFromCents(subagentTotal, style: costStyle)) · Total \(MoneyFormat.stringFromCents(session.costCents, style: costStyle))")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            Text(childCountText(subagents.count))
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 4)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 8) {
            Button(action: onBack) {
                Image(systemName: "chevron.left")
                    .font(.body.weight(.semibold))
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(session.isSubagent ? "Back to parent" : "Back to sessions")

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    if session.isSubagent {
                        Image(systemName: "arrow.triangle.branch")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .accessibilityLabel("Subagent")
                    } else if SessionKind.of(session).isGrokBot {
                        GrokBotIcon(size: 14)
                    }
                    if session.isProject {
                        Image(systemName: "chevron.left.forwardslash.chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .accessibilityLabel("Project")
                    }
                    Text(session.displayName)
                        .font(.callout.weight(.semibold))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .privacyBlurred(blurSensitiveContent)

                    if !session.isAutomationGroup {
                        sourcePathButton
                    }
                }
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            Text(MoneyFormat.stringFromCents(headerCostCents, style: costStyle))
                .font(.callout.monospacedDigit().weight(.semibold))
                .help(headerCostHelp)
        }
    }

    private var headerCostCents: Double {
        if showsSubagentTabs, detailTab == .prompts, !prompts.isEmpty {
            return prompts.reduce(0) { $0 + $1.costCents }
        }
        return session.costCents
    }

    private var headerCostHelp: String {
        if session.isSubagent {
            return "Cost for this subagent"
        }
        if session.hasSubagents {
            return "Total including subagents"
        }
        return "Total for the listed prompts, including subagent work"
    }

    private var subtitle: String {
        var parts: [String] = []
        if showsSubagentTabs, detailTab == .subagents {
            parts.append(childCountText(subagents.count))
        } else {
            parts.append(prompts.count == 1 ? "1 prompt" : "\(prompts.count) prompts")
        }
        if let location = includesBranch ? session.claudeLocationSubtitle : session.locationSubtitle {
            parts.append(location)
        }
        return parts.joined(separator: " · ")
    }

    private var sourcePathButton: some View {
        Button(action: copySourcePath) {
            HStack(spacing: 3) {
                Image(systemName: didCopySourcePath ? "checkmark" : "doc.on.doc")
                    .font(.caption2.weight(.semibold))
                Text("Source path")
                    .font(.caption2.weight(.medium))
            }
            .foregroundStyle(didCopySourcePath ? Color.accentColor : Color.secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(Color.secondary.opacity(0.12), in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(blurSensitiveContent)
        .help(blurSensitiveContent ? "Disabled while content is blurred" : sourcePathHelp)
    }

    private var sourcePathHelp: String {
        storageLocation?.copyHelp ?? "Copy conversation log path"
    }

    private func copySourcePath() {
        let text = storageLocation?.copyablePath ?? session.conversationId
        FileActions.copyToPasteboard(text)
        didCopySourcePath = true
        MenuBarPanelKeeper.keepOpen()

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            didCopySourcePath = false
        }
    }
}

private extension SessionUsage {
    /// Row display helper: show a specific cost (e.g. own cost) without mutating hierarchy.
    func withDisplayedCost(_ cents: Double) -> SessionUsage {
        SessionUsage(
            conversationId: conversationId,
            name: name,
            workspaceName: workspaceName,
            isCloud: isCloud,
            isArchived: isArchived,
            isProject: isProject,
            repoName: repoName,
            branchName: branchName,
            ownCostCents: ownCostCents,
            costCents: cents,
            inputTokens: inputTokens,
            outputTokens: outputTokens,
            cacheReadTokens: cacheReadTokens,
            cacheWriteTokens: cacheWriteTokens,
            eventCount: eventCount,
            lastTimestampMs: lastTimestampMs,
            models: models,
            parentConversationId: parentConversationId,
            childConversationIds: childConversationIds,
            isAutomation: isAutomation
        )
    }
}
