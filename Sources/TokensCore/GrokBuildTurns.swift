import Foundation

/// User-turn blobs of Grok Build cloud sessions (`molten/cloud-blobs/<scope>/<hh>/<sha256>`).
///
/// Each is a protobuf message: field 1 is the message text, field 25 its
/// creation time in epoch milliseconds. Worker results come back to a Project
/// as user turns too, wrapped in `<system_notification>`.
public enum GrokBuildTurns {
    public struct WorkerMessage: Sendable, Equatable {
        public let agentId: String
        public let title: String?

        public init(agentId: String, title: String?) {
            self.agentId = agentId
            self.title = title
        }
    }

    /// A brief or follow-up message a Project sent to one of its workers.
    public struct WorkerPrompt: Sendable, Hashable {
        public let agentId: String
        public let text: String
        public let createdAtMs: Double

        public init(agentId: String, text: String, createdAtMs: Double) {
            self.agentId = agentId
            self.text = text
            self.createdAtMs = createdAtMs
        }
    }

    /// Worker launches and messages in one cached tool-call blob.
    ///
    /// Field 2 is the tool call: 59 is its start time, 76 a worker launch
    /// (args 1 → brief 2; result 2 → 1 → worker id 1) and 74 a message to a
    /// worker (args 1 → worker id 2, message 5 or 3; result 2 → 1 → worker id 1,
    /// delivery 2). Calls without a result worker id were not delivered, and
    /// `steer` messages join the worker's current turn, so both are skipped.
    public static func workerPrompts(fromStepBlob data: Data) -> [WorkerPrompt] {
        var prompts: [WorkerPrompt] = []
        var reader = ProtobufReader(data: data)
        while let field = reader.next() {
            guard field.number == 2, case .bytes(let step) = field.value else { continue }
            var startedAtMs: Double = 0
            var launch: Data?
            var message: Data?
            var stepReader = ProtobufReader(data: step)
            while let stepField = stepReader.next() {
                switch (stepField.number, stepField.value) {
                case (59, .varint(let value)): startedAtMs = Double(value)
                case (76, .bytes(let bytes)): launch = bytes
                case (74, .bytes(let bytes)): message = bytes
                default: continue
                }
            }
            let call: (text: String?, agentId: String?)
            if let launch {
                call = (ProtobufReader.string(in: launch, at: [1, 2]), ProtobufReader.string(in: launch, at: [2, 1, 1]))
            } else if let message, ProtobufReader.string(in: message, at: [2, 1, 2]) != "steer" {
                call = (
                    ProtobufReader.string(in: message, at: [1, 5]) ?? ProtobufReader.string(in: message, at: [1, 3]),
                    ProtobufReader.string(in: message, at: [2, 1, 1])
                )
            } else {
                continue
            }
            guard let agentId = call.agentId, agentId.hasPrefix("bc-"),
                  let text = call.text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty
            else { continue }
            prompts.append(WorkerPrompt(agentId: agentId, text: text, createdAtMs: startedAtMs))
        }
        return prompts
    }

    /// Raw text and creation time of one user-turn blob.
    public static func userText(fromBlob data: Data) -> (text: String, createdAtMs: Double)? {
        var reader = ProtobufReader(data: data)
        var text: String?
        var createdAtMs: Double = 0
        while let field = reader.next() {
            switch (field.number, field.value) {
            case (1, .bytes(let bytes)) where text == nil:
                text = String(data: bytes, encoding: .utf8)
            case (25, .varint(let value)):
                createdAtMs = Double(value)
            default:
                continue
            }
        }
        guard let text else { return nil }
        return (text, createdAtMs)
    }

    /// The prompt the user typed, or nil for worker notifications and empty turns.
    public static func userPrompt(fromBlob data: Data) -> AgentHostTranscript.UserPrompt? {
        guard let raw = userText(fromBlob: data) else { return nil }
        let trimmed = raw.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !CursorPromptText.isSynthetic(text: trimmed, isSimulated: false)
        else { return nil }
        let text = answeredQuestions(inlineChatSelections(CursorPromptText.visible(trimmed)))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        return AgentHostTranscript.UserPrompt(
            text: text,
            createdAtMs: raw.createdAtMs > 0 ? raw.createdAtMs : CursorPromptText.timestampMs(in: trimmed) ?? 0
        )
    }

    /// Quoted chat text (a chip in Grok Build) is sent as a fenced `chat_selection` block.
    static func inlineChatSelections(_ text: String) -> String {
        text.replacing(/```chat_selection\n(?:.*\n)*?selected_text:\n(?<quote>[\s\S]*?)\n```\n?/) { match in
            "“\(match.output.quote)”"
        }
    }

    /// Answers to the agent's multiple-choice questions arrive as
    /// `User questions responses:` with one `Question <id>: Selected option(s) …` line each.
    static func answeredQuestions(_ text: String) -> String {
        let header = "User questions responses:"
        guard text.hasPrefix(header) else { return text }
        let answers = text.dropFirst(header.count)
            .split(whereSeparator: \.isNewline)
            .map { line -> String in
                var answer = line.trimmingCharacters(in: .whitespaces)
                if answer.hasPrefix("Question "), let colon = answer.firstIndex(of: ":") {
                    answer = answer[answer.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                }
                if answer.hasPrefix("Selected option(s) ") {
                    answer = String(answer.dropFirst("Selected option(s) ".count))
                }
                return answer
            }
            .filter { !$0.isEmpty }
        return answers.isEmpty ? text : "Answered: " + answers.joined(separator: "; ")
    }

    /// Subagent results delivered in a `<system_notification>` turn.
    public static func workerMessages(inText text: String) -> [WorkerMessage] {
        guard text.localizedStandardContains("<system_notification>") else { return [] }
        var messages: [WorkerMessage] = []
        for block in text.components(separatedBy: "<task>").dropFirst() {
            let body = block.components(separatedBy: "</task>").first ?? block
            var fields: [String: String] = [:]
            for line in body.split(whereSeparator: \.isNewline) {
                guard let colon = line.firstIndex(of: ":") else { continue }
                let key = line[..<colon].trimmingCharacters(in: .whitespaces)
                let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                if fields[key] == nil, !value.isEmpty { fields[key] = value }
            }
            guard fields["kind"] == "subagent",
                  let agentId = fields["agent_id"] ?? fields["task_id"]
            else { continue }
            messages.append(WorkerMessage(agentId: agentId, title: workerTitle(fields["title"])))
        }
        return messages
    }

    private static func workerTitle(_ title: String?) -> String? {
        guard var title else { return nil }
        for prefix in ["Message from worker:", "Worker finished:"] where title.hasPrefix(prefix) {
            title = String(title.dropFirst(prefix.count))
        }
        let trimmed = title.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? nil : trimmed
    }
}

/// Minimal protobuf wire-format reader: top-level fields only.
struct ProtobufReader {
    enum Value {
        case varint(UInt64)
        case bytes(Data)
        case fixed
    }

    private let bytes: [UInt8]
    private var offset = 0

    init(data: Data) {
        bytes = [UInt8](data)
    }

    mutating func next() -> (number: Int, value: Value)? {
        guard offset < bytes.count, let key = varint() else { return nil }
        let number = Int(key >> 3)
        switch key & 0x7 {
        case 0:
            guard let value = varint() else { return nil }
            return (number, .varint(value))
        case 1:
            return skip(8) ? (number, .fixed) : nil
        case 2:
            guard let length = varint(), length <= UInt64(bytes.count - offset) else { return nil }
            let start = offset
            offset += Int(length)
            return (number, .bytes(Data(bytes[start..<offset])))
        case 5:
            return skip(4) ? (number, .fixed) : nil
        default:
            return nil
        }
    }

    /// UTF-8 string at a path of nested message fields, first occurrence at each level.
    static func string(in data: Data, at path: [Int]) -> String? {
        var current = data
        for number in path {
            var reader = ProtobufReader(data: current)
            var found: Data?
            while let field = reader.next() {
                if field.number == number, case .bytes(let bytes) = field.value {
                    found = bytes
                    break
                }
            }
            guard let found else { return nil }
            current = found
        }
        return String(data: current, encoding: .utf8)
    }

    private mutating func varint() -> UInt64? {
        var result: UInt64 = 0
        var shift: UInt64 = 0
        while offset < bytes.count, shift < 64 {
            let byte = bytes[offset]
            offset += 1
            result |= UInt64(byte & 0x7F) << shift
            if byte & 0x80 == 0 { return result }
            shift += 7
        }
        return nil
    }

    private mutating func skip(_ count: Int) -> Bool {
        guard offset + count <= bytes.count else { return false }
        offset += count
        return true
    }
}
