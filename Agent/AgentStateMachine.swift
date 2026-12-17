import Foundation

enum AgentState: String, Codable, Sendable, CaseIterable {
    case idle, receivingInput, collectingContext, transcribing, analyzing, planning, validating, awaitingApproval
    case executing, observing, verifying, recovering, paused, completed, cancelled, failed

    var isTerminal: Bool { [.completed, .cancelled, .failed].contains(self) }
    var allowed: Set<AgentState> {
        let stop: Set<AgentState> = [.cancelled, .failed]
        switch self {
        case .idle: return [.receivingInput]
        case .receivingInput: return stop.union([.transcribing, .collectingContext])
        case .transcribing: return stop.union([.collectingContext, .idle])
        case .collectingContext: return stop.union([.analyzing])
        case .analyzing: return stop.union([.planning, .completed])
        case .planning: return stop.union([.validating])
        case .validating: return stop.union([.awaitingApproval, .executing, .paused, .completed])
        case .awaitingApproval: return stop.union([.validating, .executing])
        case .executing: return stop.union([.observing, .recovering])
        case .observing: return stop.union([.verifying, .recovering])
        case .verifying: return stop.union([.validating, .completed, .recovering])
        case .recovering: return stop.union([.validating])
        case .paused: return stop.union([.validating])
        case .completed, .cancelled, .failed: return [.idle]
        }
    }
    var label: String {
        switch self {
        case .awaitingApproval: "Waiting for your approval"
        case .collectingContext: "Collecting context"
        case .receivingInput: "Receiving input"
        default: rawValue.capitalized
        }
    }
}

actor AgentStateMachine {
    private(set) var state: AgentState = .idle
    private(set) var history: [AgentState] = [.idle]
    private let onChange: @Sendable (AgentState) async -> Void
    init(onChange: @escaping @Sendable (AgentState) async -> Void = { _ in }) { self.onChange = onChange }

    func move(to next: AgentState) async throws {
        guard state.allowed.contains(next) else { throw AgentError.failed("Illegal state transition \(state.rawValue) → \(next.rawValue)") }
        state = next; history.append(next)
        await onChange(next)
    }
}
