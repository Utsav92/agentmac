import Foundation

/// Typed keys for UserDefaults-backed settings, shared by @AppStorage and services.
enum SettingKey {
    static let languageModel = "model.language"
    static let visionModel = "model.vision"
    static let embeddingModel = "model.embedding"
    static let temperature = "model.temperature"
    static let topP = "model.topP"
    static let maxTokens = "model.maxTokens"
    static let contextSize = "model.contextSize"
    static let memoryBudgetGB = "model.memoryBudgetGB"
    static let autoUnloadMinutes = "model.autoUnloadMinutes"
    static let imageMaxSide = "model.imageMaxSide"
    static let speechLocale = "voice.locale"
    static let voiceID = "voice.id"
    static let speechRate = "voice.rate"
    static let speakResponses = "voice.speak"
    static let microphoneID = "voice.microphone"
    static let speechEngine = "voice.engine"
    static let memoryEnabled = "memory.enabled"
    static let memoryRetentionDays = "memory.retentionDays"
    static let privateSession = "memory.private"
    static let redactText = "screen.redact"
    static let keepScreenshots = "screen.keep"
    static let captureMode = "screen.mode"
    static let maxSteps = "automation.maxSteps"
    static let stepTimeout = "automation.timeout"
    static let disabledTools = "automation.disabledTools"
    static let approvalMinutes = "automation.approvalMinutes"
    static let appearance = "general.appearance"
    static let showMenuBar = "general.menuBar"
    static let hotKey = "general.hotKey"
    static let voiceHotKey = "voice.hotKey"
    static let defaultSection = "general.defaultSection"
    static let onboarded = "general.onboarded"
    static let activityHistory = "privacy.activity"
    static let skydiveAskEveryStep = "skydive.askEveryStep"
    static let skydiveFullAccess = "skydive.fullAccess"

    static func register() {
        UserDefaults.standard.register(defaults: [
            skydiveFullAccess: true,
            languageModel: "apple-foundation", visionModel: "", embeddingModel: "apple-nl",
            temperature: 0.3, topP: 0.95, maxTokens: 900, contextSize: 4096,
            memoryBudgetGB: 8.0, autoUnloadMinutes: 10, imageMaxSide: 1024,
            speechLocale: "en-US", voiceID: "", speechRate: 0.5, speakResponses: false, speechEngine: "apple",
            memoryEnabled: true, memoryRetentionDays: 0, privateSession: false,
            redactText: true, keepScreenshots: false, captureMode: "window",
            maxSteps: 20, stepTimeout: 120.0, disabledTools: "", approvalMinutes: 5,
            appearance: "system", showMenuBar: true, defaultSection: "home",
            onboarded: false, activityHistory: true,
        ])
    }
}
