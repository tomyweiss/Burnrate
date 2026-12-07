import Foundation

/// What a Cursor session row is, for the Sessions tab filter.
enum SessionKind: String, CaseIterable, Identifiable, Sendable {
    case chats
    case cloudAgents
    case grokBotAgents
    case automationRuns

    var id: String { rawValue }

    var title: String {
        switch self {
        case .chats: "Cursor chats"
        case .cloudAgents: "Cloud agents"
        case .grokBotAgents: "Grok Bot agents"
        case .automationRuns: "Automation runs"
        }
    }

    static func of(_ session: SessionUsage) -> SessionKind {
        if session.isAutomationRun || session.conversationId == GrokBotAutomations.groupId {
            return .automationRuns
        }
        if session.conversationId.hasPrefix("sand-subagent-")
            || session.isDream
            || session.childConversationIds.contains(where: { GrokBotAutomations.dreamAgentId($0) != nil })
            || session.models.contains(where: { $0.hasPrefix("grok-bot") }) {
            return .grokBotAgents
        }
        return session.isCloud ? .cloudAgents : .chats
    }

    var isGrokBot: Bool { self == .grokBotAgents || self == .automationRuns }
}

/// Which app's sessions the Sessions list shows. Remembered across launches.
enum SessionSourceFilter: String, CaseIterable, Identifiable, Sendable {
    case all
    case grokBuild
    case grokBot

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: "All"
        case .grokBuild: "Grok Build"
        case .grokBot: "Grok Bot"
        }
    }

    func includes(_ session: SessionUsage) -> Bool {
        switch self {
        case .all: true
        case .grokBuild: !SessionKind.of(session).isGrokBot
        case .grokBot: SessionKind.of(session).isGrokBot
        }
    }
}
