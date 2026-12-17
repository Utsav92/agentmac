import Foundation
import SwiftData

struct FileOpInfo: Sendable, Identifiable {
    var id: UUID
    var batchID: UUID
    var type: String
    var source: String
    var destination: String
    var fingerprint: String
    var undoState: String
    var createdAt: Date
}

/// Background persistence for records written by the agent runtime.
@ModelActor
actor Store {
    static func container(url: URL?) throws -> ModelContainer {
        let schema = Schema(versionedSchema: SchemaV1.self)
        let config = url.map { ModelConfiguration(schema: schema, url: $0) } ?? ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        return try ModelContainer(for: schema, migrationPlan: AgentMacMigrationPlan.self, configurations: [config])
    }

    func log(_ type: String, _ summary: String, success: Bool = true) {
        guard UserDefaults.standard.object(forKey: SettingKey.activityHistory) as? Bool ?? true else { return }
        modelContext.insert(ActivityRecord(type: type, summary: SensitiveText.redact(String(summary.prefix(300))), success: success))
        try? modelContext.save()
    }
    func recordApproval(taskID: UUID, digest: String, scope: String, state: String, expires: Date) {
        modelContext.insert(ActionApproval(taskID: taskID, digest: digest, scope: scope, state: state, expires: expires))
        try? modelContext.save()
    }
    func recordFileOp(batch: UUID, type: String, source: String, destination: String, fingerprint: String) throws {
        modelContext.insert(FileOperation(batchID: batch, type: type, source: source, destination: destination, fingerprint: fingerprint))
        try modelContext.save()
    }
    func fileOps(batch: UUID) throws -> [FileOpInfo] {
        let d = FetchDescriptor<FileOperation>(predicate: #Predicate { $0.batchID == batch }, sortBy: [SortDescriptor(\.createdAt)])
        return try modelContext.fetch(d).map { FileOpInfo(id: $0.id, batchID: $0.batchID, type: $0.operationType, source: $0.sourceReference, destination: $0.destinationReference, fingerprint: $0.fingerprint, undoState: $0.undoState, createdAt: $0.createdAt) }
    }
    func setUndoState(_ id: UUID, _ state: String) throws {
        let d = FetchDescriptor<FileOperation>(predicate: #Predicate { $0.id == id })
        try modelContext.fetch(d).first?.undoState = state
        try modelContext.save()
    }
    func beginTask(id: UUID, goal: String) {
        modelContext.insert(AgentTaskRecord(id: id, goal: goal)); try? modelContext.save()
    }
    func updateTask(id: UUID, state: String, step: String?, failure: String?, checkpoint: Data?) {
        let d = FetchDescriptor<AgentTaskRecord>(predicate: #Predicate { $0.id == id })
        guard let t = try? modelContext.fetch(d).first else { return }
        t.state = state; t.currentStepID = step; t.failureDescription = failure
        if let checkpoint { t.checkpoint = checkpoint }
        t.completedAt = ["completed", "cancelled", "failed"].contains(state) ? .now : nil
        try? modelContext.save()
    }
    /// The saved state of a task that can be continued. Throws with a user-facing reason when it cannot.
    func resumableCheckpoint(id: UUID) throws -> Checkpoint {
        let d = FetchDescriptor<AgentTaskRecord>(predicate: #Predicate { $0.id == id })
        guard let t = try modelContext.fetch(d).first else { throw AgentError.precondition("That task no longer exists.") }
        guard t.state != "completed" else { throw AgentError.precondition("That task already finished.") }
        guard let c = try? JSONDecoder().decode(Checkpoint.self, from: t.checkpoint), c.readRoots != nil, c.writeRoots != nil else {
            throw AgentError.precondition("That task has no saved progress to resume from.")
        }
        guard try fileOps(batch: id).allSatisfy({ $0.undoState == "available" }) else {
            throw AgentError.precondition("Some of that task's changes were undone, so its saved progress no longer matches your files. Start it again instead.")
        }
        return c
    }
    func recordStep(taskID: UUID, step: PlanStep, state: String, summary: String) {
        let key = "\(taskID.uuidString)/\(step.id)"
        let d = FetchDescriptor<AgentStepRecord>(predicate: #Predicate { $0.id == key })
        let rec: AgentStepRecord
        if let existing = try? modelContext.fetch(d).first { rec = existing } else {
            rec = AgentStepRecord(id: key, toolID: step.tool, arguments: (try? JSONValue.canonicalEncoder.encode(step.arguments.keys.sorted())) ?? Data(), expected: step.expectedResult)
            modelContext.insert(rec)
            let td = FetchDescriptor<AgentTaskRecord>(predicate: #Predicate { $0.id == taskID })
            rec.task = try? modelContext.fetch(td).first
        }
        rec.state = state
        rec.resultSummary = String(SensitiveText.redact(summary).prefix(500))
        if state != "executing" { rec.completedAt = .now }
        try? modelContext.save()
    }
    func saveWorkflow(id: UUID, name: String, definition: Data) throws {
        let d = FetchDescriptor<WorkflowRecord>(predicate: #Predicate { $0.id == id })
        if let w = try modelContext.fetch(d).first { w.name = name; w.workflowDefinition = definition; w.updatedAt = .now }
        else { modelContext.insert(WorkflowRecord(id: id, name: name, definition: definition)) }
        try modelContext.save()
    }
}
