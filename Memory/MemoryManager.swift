import Foundation
import SwiftData

enum MemoryType: String, CaseIterable, Sendable, Identifiable {
    case preference = "User preference", semantic = "Saved knowledge", conversation = "Conversation summary", workflow = "Workflow"
    var id: String { rawValue }
}

struct MemoryItem: Sendable, Identifiable {
    var id: UUID
    var type: String
    var content: String
    var source: String
    var createdAt: Date
    var expires: Date?
}

/// User-controlled long-term memory, encrypted at rest. (Working memory lives only in the running session.)
@ModelActor
actor MemoryStore {
    func add(_ text: String, type: MemoryType, source: String, expires: Date?, box: SecretBox) throws {
        guard !SensitiveText.containsSecret(text) else { throw AgentError.precondition("This looks like it contains a password, key or card number. AgentMac does not store those in memory.") }
        modelContext.insert(MemoryRecord(type: type.rawValue, sealed: try box.seal(text), source: source, expires: expires))
        try modelContext.save()
    }
    func all(box: SecretBox) throws -> [MemoryItem] {
        try purgeExpired()
        return try modelContext.fetch(FetchDescriptor<MemoryRecord>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)])).compactMap { r in
            (try? box.open(r.sealedContent)).map { MemoryItem(id: r.id, type: r.memoryType, content: $0, source: r.source, createdAt: r.createdAt, expires: r.expirationDate) }
        }
    }
    func edit(_ id: UUID, text: String, expires: Date?, box: SecretBox) throws {
        guard !SensitiveText.containsSecret(text) else { throw AgentError.precondition("This looks like a credential. It was not saved.") }
        guard let r = try find(id) else { return }
        r.sealedContent = try box.seal(text); r.expirationDate = expires
        try modelContext.save()
    }
    func forget(_ id: UUID) throws {
        if let r = try find(id) { modelContext.delete(r); try modelContext.save() }
    }
    func forget(sourceUnder root: String) throws {
        for r in try modelContext.fetch(FetchDescriptor<MemoryRecord>()) where ResourceScope.isInside(r.source, root) { modelContext.delete(r) }
        try modelContext.save()
    }
    func clear() throws {
        try modelContext.delete(model: MemoryRecord.self); try modelContext.save()
    }
    func purgeExpired(now: Date = .now) throws {
        for r in try modelContext.fetch(FetchDescriptor<MemoryRecord>()) where r.expirationDate.map({ $0 <= now }) ?? false { modelContext.delete(r) }
        if modelContext.hasChanges { try modelContext.save() }
    }
    private func find(_ id: UUID) throws -> MemoryRecord? {
        try modelContext.fetch(FetchDescriptor<MemoryRecord>(predicate: #Predicate { $0.id == id })).first
    }
}

enum MemoryRecall {
    /// Keyword-overlap recall; memory sets are small and this keeps recall explainable.
    static func relevant(to query: String, in items: [MemoryItem], limit: Int = 4) -> [MemoryItem] {
        let q = Set(query.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0.count > 3 })
        return items.map { item -> (MemoryItem, Int) in
            let words = Set(item.content.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init))
            return (item, q.intersection(words).count + (item.type == MemoryType.preference.rawValue ? 1 : 0))
        }.filter { $0.1 > 0 }.sorted { $0.1 > $1.1 }.prefix(limit).map(\.0)
    }
}
