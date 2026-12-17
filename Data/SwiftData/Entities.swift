import Foundation
import SwiftData

enum SchemaV1: VersionedSchema {
    static let versionIdentifier = Schema.Version(1, 0, 0)
    static var models: [any PersistentModel.Type] {
        [Conversation.self, Message.self, AgentTaskRecord.self, AgentStepRecord.self, MemoryRecord.self,
         ModelRecord.self, WorkflowRecord.self, PermissionGrant.self, ActionApproval.self, FileOperation.self, ActivityRecord.self]
    }

    @Model final class Conversation {
        #Index<Conversation>([\.updatedAt])
        @Attribute(.unique) var id: UUID
        var title: String
        var createdAt: Date
        var updatedAt: Date
        var isPrivate: Bool
        var selectedModelID: String
        @Relationship(deleteRule: .cascade, inverse: \Message.conversation) var messages: [Message] = []
        init(title: String, isPrivate: Bool = false, selectedModelID: String = "") {
            id = UUID(); self.title = title; createdAt = .now; updatedAt = .now
            self.isPrivate = isPrivate; self.selectedModelID = selectedModelID
        }
    }

    @Model final class Message {
        @Attribute(.unique) var id: UUID
        var conversation: Conversation?
        var role: String
        var content: String
        var createdAt: Date
        var attachmentReferences: [String]
        var citationReferences: Data
        init(role: String, content: String, attachments: [String] = [], citations: [Citation] = []) {
            id = UUID(); self.role = role; self.content = content; createdAt = .now
            attachmentReferences = attachments
            citationReferences = (try? JSONEncoder().encode(citations)) ?? Data()
        }
        var citations: [Citation] { (try? JSONDecoder().decode([Citation].self, from: citationReferences)) ?? [] }
    }

    @Model final class AgentTaskRecord {
        @Attribute(.unique) var id: UUID
        var goal: String
        var state: String
        var createdAt: Date
        var completedAt: Date?
        var currentStepID: String?
        var failureDescription: String?
        var checkpoint: Data
        @Relationship(deleteRule: .cascade, inverse: \AgentStepRecord.task) var steps: [AgentStepRecord] = []
        init(id: UUID, goal: String) {
            self.id = id; self.goal = goal; state = "planning"; createdAt = .now; checkpoint = Data()
        }
    }

    @Model final class AgentStepRecord {
        @Attribute(.unique) var id: String
        var task: AgentTaskRecord?
        var toolID: String
        var validatedArguments: Data
        var state: String
        var expectedOutcome: String
        var resultSummary: String
        var startedAt: Date
        var completedAt: Date?
        init(id: String, toolID: String, arguments: Data, expected: String) {
            self.id = id; self.toolID = toolID; validatedArguments = arguments; state = "executing"
            expectedOutcome = expected; resultSummary = ""; startedAt = .now
        }
    }

    @Model final class MemoryRecord {
        @Attribute(.unique) var id: UUID
        var memoryType: String
        var sealedContent: Data
        var source: String
        var createdAt: Date
        var expirationDate: Date?
        var userApproved: Bool
        init(type: String, sealed: Data, source: String, expires: Date?) {
            id = UUID(); memoryType = type; sealedContent = sealed; self.source = source
            createdAt = .now; expirationDate = expires; userApproved = true
        }
    }

    @Model final class ModelRecord {
        @Attribute(.unique) var id: String
        var displayName: String
        var provider: String
        var modelIdentifier: String
        var installationPath: String
        var modelVersion: String
        var quantization: String
        var capabilities: String
        var installationStatus: String
        init(id: String, displayName: String, provider: String, path: String, version: String, quantization: String, capabilities: String) {
            self.id = id; self.displayName = displayName; self.provider = provider; modelIdentifier = id
            installationPath = path; modelVersion = version; self.quantization = quantization
            self.capabilities = capabilities; installationStatus = "installed"
        }
    }

    @Model final class WorkflowRecord {
        @Attribute(.unique) var id: UUID
        var name: String
        var workflowDefinition: Data
        var createdAt: Date
        var updatedAt: Date
        init(id: UUID = UUID(), name: String, definition: Data) {
            self.id = id; self.name = name; workflowDefinition = definition; createdAt = .now; updatedAt = .now
        }
    }

    @Model final class PermissionGrant {
        @Attribute(.unique) var id: UUID
        var capability: String
        var authorizedResource: String
        var bookmark: Data?
        var grantScope: String
        var createdAt: Date
        var expirationDate: Date?
        var revokedAt: Date?
        init(capability: String, resource: String, bookmark: Data?, scope: String, expires: Date?) {
            id = UUID(); self.capability = capability; authorizedResource = resource; self.bookmark = bookmark
            grantScope = scope; createdAt = .now; expirationDate = expires
        }
        var isActive: Bool { revokedAt == nil && (expirationDate.map { $0 > .now } ?? true) }
    }

    @Model final class ActionApproval {
        @Attribute(.unique) var id: UUID
        var taskID: UUID
        var actionDigest: String
        var approvedScope: String
        var approvalState: String
        var expirationDate: Date
        init(taskID: UUID, digest: String, scope: String, state: String, expires: Date) {
            id = UUID(); self.taskID = taskID; actionDigest = digest; approvedScope = scope
            approvalState = state; expirationDate = expires
        }
    }

    @Model final class FileOperation {
        #Index<FileOperation>([\.createdAt], [\.batchID])
        @Attribute(.unique) var id: UUID
        var batchID: UUID
        var operationType: String
        var sourceReference: String
        var destinationReference: String
        var fingerprint: String
        var verificationState: String
        var undoState: String
        var createdAt: Date
        init(batchID: UUID, type: String, source: String, destination: String, fingerprint: String) {
            id = UUID(); self.batchID = batchID; operationType = type; sourceReference = source
            destinationReference = destination; self.fingerprint = fingerprint
            verificationState = "verified"; undoState = "available"; createdAt = .now
        }
    }

    @Model final class ActivityRecord {
        #Index<ActivityRecord>([\.timestamp])
        @Attribute(.unique) var id: UUID
        var eventType: String
        var timestamp: Date
        var sanitizedSummary: String
        var success: Bool
        init(type: String, summary: String, success: Bool) {
            id = UUID(); eventType = type; timestamp = .now; sanitizedSummary = summary; self.success = success
        }
    }
}

typealias Conversation = SchemaV1.Conversation
typealias Message = SchemaV1.Message
typealias AgentTaskRecord = SchemaV1.AgentTaskRecord
typealias AgentStepRecord = SchemaV1.AgentStepRecord
typealias MemoryRecord = SchemaV1.MemoryRecord
typealias ModelRecord = SchemaV1.ModelRecord
typealias WorkflowRecord = SchemaV1.WorkflowRecord
typealias PermissionGrant = SchemaV1.PermissionGrant
typealias ActionApproval = SchemaV1.ActionApproval
typealias FileOperation = SchemaV1.FileOperation
typealias ActivityRecord = SchemaV1.ActivityRecord

enum AgentMacMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [SchemaV1.self] }
    static var stages: [MigrationStage] { [] }
}
