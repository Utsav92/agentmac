import OSLog

enum Log {
    static let agent = Logger(subsystem: "dev.agentmac", category: "agent")
    static let model = Logger(subsystem: "dev.agentmac", category: "model")
    static let data = Logger(subsystem: "dev.agentmac", category: "data")
    static let system = Logger(subsystem: "dev.agentmac", category: "system")
    static let signposter = OSSignposter(subsystem: "dev.agentmac", category: .pointsOfInterest)
}
