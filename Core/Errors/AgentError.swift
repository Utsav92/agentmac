import Foundation

enum AgentError: LocalizedError, Equatable {
    case outOfScope(String)
    case permissionDenied(String)
    case approvalRequired
    case approvalInvalid(String)
    case unknownTool(String)
    case invalidArguments(String)
    case invalidPlan(String)
    case precondition(String)
    case verificationFailed(String)
    case conflict(String)
    case modelUnavailable(String)
    case unsupported(String)
    case timeout(String)
    case manualHandoff(String)
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .outOfScope(let s): "Blocked: \(s) is outside the folders and files you have authorized."
        case .permissionDenied(let s): "Permission denied: \(s)"
        case .approvalRequired: "This action needs your approval before it can run."
        case .approvalInvalid(let s): "Approval is not valid: \(s)"
        case .unknownTool(let s): "Unknown tool “\(s)”. Only built-in tools can run."
        case .invalidArguments(let s): "Invalid arguments: \(s)"
        case .invalidPlan(let s): "Invalid plan: \(s)"
        case .precondition(let s): "Precondition failed: \(s)"
        case .verificationFailed(let s): "Could not verify the result: \(s)"
        case .conflict(let s): "Conflict: \(s)"
        case .modelUnavailable(let s): "Model unavailable: \(s)"
        case .unsupported(let s): "Not supported: \(s)"
        case .timeout(let s): "Timed out: \(s)"
        case .manualHandoff(let s): "This needs you: \(s)"
        case .failed(let s): s
        }
    }
}
