import SwiftUI

struct SessionRowView: View {
    let session: SessionUsage
    let windowCostCents: Double
    var showModelChips: Bool = true
    var showShareBar: Bool = true
    var showLocationSubtitle: Bool = false
    /// Archive and cloud icons. Off for Claude Code, which has neither.
    var showsStorageBadges: Bool = true
    /// Show workspace and git branch instead of the Cursor location line.
    var includesBranch: Bool = false
    /// What the children are called: "subagent", or "run" for automation runs.
    var childNoun: String = "subagent"
    /// When set, the row is tappable and opens the session detail view.
    var onOpen: (() -> Void)? = nil

    @Environment(\.blurSensitiveContent) private var blurSensitiveContent
    @Environment(\.costStyle) private var costStyle
    @State private var hovering = false

    private var share: Double {
        guard windowCostCents > 0 else { return 0 }
        return session.costCents / windowCostCents
    }

    var body: some View {
        if let onOpen {
            Button(action: onOpen) {
                rowContent
            }
            .buttonStyle(.plain)
        } else {
            rowContent
        }
    }

    private var rowContent: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    if session.isSubagent {
                        Image(systemName: "arrow.triangle.branch")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .accessibilityLabel("Subagent")
                    }
                    if showsStorageBadges, session.isArchived {
                        Image(systemName: "archivebox")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .accessibilityLabel("Archived")
                    }
                    if session.isProject {
                        Image(systemName: "chevron.left.forwardslash.chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .accessibilityLabel("Project")
                    } else if showsStorageBadges, session.isCloud {
                        Image(systemName: "cloud")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .accessibilityLabel("Cloud agent")
                    }
                    if !session.isSubagent, SessionKind.of(session).isGrokBot {
                        GrokBotIcon()
                    }
                    if session.isAutomation {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .accessibilityLabel("Cursor Automation run")
                    }
                    if session.isAutomationGroup {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .accessibilityLabel("Automation runs")
                    } else if session.hasSubagents, !session.isSubagent {
                        Image(systemName: "person.2")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .accessibilityLabel("Has subagents")
                    }
                    Text(session.displayName)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(session.isArchived ? Color.secondary : Color.primary)
                        .lineLimit(2)
                        .privacyBlurred(blurSensitiveContent)
                }
                Spacer(minLength: 8)
                Text(MoneyFormat.string(session.costDollars, style: costStyle))
                    .font(.callout.monospacedDigit().weight(.semibold))
                    .contentTransition(.numericText())
                if onOpen != nil {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
            }

            if showShareBar, windowCostCents > 0 {
                ShareBar(fraction: share)
            }

            Text(subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)

            if let location = locationLine {
                Text(location)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .privacyBlurred(blurSensitiveContent)
            }
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 8)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(hovering ? Color.primary.opacity(0.06) : Color.clear)
        )
        .onHover { hovering = $0 }
        .contentShape(Rectangle())
        .help(blurSensitiveContent ? "Conversation hidden" : sessionHelp)
    }

    private var sessionHelp: String {
        if session.isSubagent {
            return "Subagent · Conversation \(session.conversationId)"
        }
        if session.isAutomationGroup {
            return "Grok Bot automation runs that Burnrate couldn't match to an automation"
        }
        let kind = session.isProject ? "Project · " : session.isAutomation ? "Cursor Automation run · " : ""
        if session.hasSubagents {
            return "\(kind)\(childCountLabel) · Conversation \(session.conversationId)"
        }
        return "\(kind)Conversation \(session.conversationId)"
    }

    private var childCountLabel: String {
        let n = session.childConversationIds.count
        return "\(n) \(childNoun)\(n == 1 ? "" : "s")"
    }

    private var locationLine: String? {
        if includesBranch {
            return session.claudeLocationSubtitle
        }
        guard showLocationSubtitle else { return nil }
        return session.locationSubtitle
    }

    private var subtitle: String {
        var parts: [String] = []
        if showModelChips, let top = session.models.first {
            if session.models.count > 1 {
                parts.append("\(top) +\(session.models.count - 1)")
            } else {
                parts.append(top)
            }
        }
        if session.hasSubagents, !session.isSubagent {
            parts.append(childCountLabel)
        }
        if session.lastTimestampMs > 0 {
            parts.append(RelativeTimeFormat.string(fromTimestampMs: session.lastTimestampMs))
        }
        return parts.joined(separator: " · ")
    }
}
