import Foundation
import SQLite3

/// Minimal wrapper over the system SQLite (which ships with FTS5). Not thread-safe; own it from an actor.
final class SQLiteDB {
    private var db: OpaquePointer?
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    enum Value { case int(Int), double(Double), text(String), blob(Data), null }
    struct Row {
        let values: [Value]
        func int(_ i: Int) -> Int { if case .int(let v) = values[i] { v } else { 0 } }
        func double(_ i: Int) -> Double { if case .double(let v) = values[i] { v } else { 0 } }
        func text(_ i: Int) -> String { if case .text(let v) = values[i] { v } else { "" } }
        func blob(_ i: Int) -> Data { if case .blob(let v) = values[i] { v } else { Data() } }
        func isNull(_ i: Int) -> Bool { if case .null = values[i] { true } else { false } }
    }

    init(path: String) throws {
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK else {
            throw AgentError.failed("Cannot open database at \(path)")
        }
        try exec("PRAGMA journal_mode=WAL; PRAGMA foreign_keys=ON; PRAGMA secure_delete=ON;")
    }
    deinit { sqlite3_close_v2(db) }

    func exec(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw error() }
    }
    @discardableResult
    func run(_ sql: String, _ args: [Value] = []) throws -> [Row] {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { throw error() }
        defer { sqlite3_finalize(stmt) }
        for (i, a) in args.enumerated() {
            let n = Int32(i + 1)
            switch a {
            case .int(let v): sqlite3_bind_int64(stmt, n, Int64(v))
            case .double(let v): sqlite3_bind_double(stmt, n, v)
            case .text(let v): sqlite3_bind_text(stmt, n, v, -1, Self.transient)
            case .blob(let v): _ = v.withUnsafeBytes { sqlite3_bind_blob(stmt, n, $0.baseAddress, Int32(v.count), Self.transient) }
            case .null: sqlite3_bind_null(stmt, n)
            }
        }
        var rows: [Row] = []
        while true {
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_DONE { return rows }
            guard rc == SQLITE_ROW else { throw error() }
            rows.append(Row(values: (0..<sqlite3_column_count(stmt)).map { c in
                switch sqlite3_column_type(stmt, c) {
                case SQLITE_INTEGER: .int(Int(sqlite3_column_int64(stmt, c)))
                case SQLITE_FLOAT: .double(sqlite3_column_double(stmt, c))
                case SQLITE_TEXT: .text(String(cString: sqlite3_column_text(stmt, c)))
                case SQLITE_BLOB: .blob(sqlite3_column_blob(stmt, c).map { Data(bytes: $0, count: Int(sqlite3_column_bytes(stmt, c))) } ?? Data())
                default: .null
                }
            }))
        }
    }
    var lastInsertID: Int { Int(sqlite3_last_insert_rowid(db)) }
    func transaction(_ body: () throws -> Void) throws {
        try exec("BEGIN IMMEDIATE")
        do { try body(); try exec("COMMIT") } catch { try? exec("ROLLBACK"); throw error }
    }
    private func error() -> AgentError { .failed("SQLite: \(String(cString: sqlite3_errmsg(db)))") }
}
