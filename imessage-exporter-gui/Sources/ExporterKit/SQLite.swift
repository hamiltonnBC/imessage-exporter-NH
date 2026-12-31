import Foundation
import SQLite3

public struct DatabaseError: Error, LocalizedError, Equatable {
    public let message: String
    public var errorDescription: String? { message }
}

/// A value that can be bound to a statement parameter.
protocol SQLBindable {
    func bind(to statement: OpaquePointer, at index: Int32) -> Int32
}

/// Tells SQLite to copy a bound string, because Swift frees it after the call.
private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

extension String: SQLBindable {
    func bind(to statement: OpaquePointer, at index: Int32) -> Int32 {
        sqlite3_bind_text(statement, index, self, -1, transient)
    }
}
extension Int64: SQLBindable {
    func bind(to statement: OpaquePointer, at index: Int32) -> Int32 {
        sqlite3_bind_int64(statement, index, self)
    }
}
extension Int: SQLBindable {
    func bind(to statement: OpaquePointer, at index: Int32) -> Int32 {
        sqlite3_bind_int64(statement, index, Int64(self))
    }
}
extension Double: SQLBindable {
    func bind(to statement: OpaquePointer, at index: Int32) -> Int32 {
        sqlite3_bind_double(statement, index, self)
    }
}
extension Bool: SQLBindable {
    func bind(to statement: OpaquePointer, at index: Int32) -> Int32 {
        sqlite3_bind_int64(statement, index, self ? 1 : 0)
    }
}

/// One result row. Columns are numbered from zero.
struct SQLRow {
    fileprivate let statement: OpaquePointer

    func optionalText(_ column: Int32) -> String? {
        sqlite3_column_text(statement, column).map { String(cString: $0) }
    }
    func text(_ column: Int32) -> String { optionalText(column) ?? "" }
    func int(_ column: Int32) -> Int64 { sqlite3_column_int64(statement, column) }
    func optionalInt(_ column: Int32) -> Int64? {
        sqlite3_column_type(statement, column) == SQLITE_NULL ? nil : int(column)
    }
    func bool(_ column: Int32) -> Bool { int(column) != 0 }
    func double(_ column: Int32) -> Double { sqlite3_column_double(statement, column) }
}

/// A small wrapper over the SQLite that ships with macOS.
final class SQLiteConnection {
    private let db: OpaquePointer
    /// Prepared statements, kept because indexing runs the same insert for every message.
    private var statements: [String: OpaquePointer] = [:]

    init(path: String) throws {
        var handle: OpaquePointer?
        let status = sqlite3_open_v2(path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil)
        guard status == SQLITE_OK, let handle else {
            let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "out of memory"
            sqlite3_close_v2(handle)
            throw DatabaseError(message: "Could not open \(path): \(message)")
        }
        db = handle
        sqlite3_busy_timeout(db, 5_000)
        try script("PRAGMA journal_mode = WAL; PRAGMA foreign_keys = ON;")
    }

    deinit {
        statements.values.forEach { sqlite3_finalize($0) }
        sqlite3_close_v2(db)
    }

    private var lastError: DatabaseError {
        DatabaseError(message: String(cString: sqlite3_errmsg(db)))
    }

    /// Run statements that take no parameters and return nothing.
    func script(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw lastError }
    }

    private func prepared(_ sql: String, _ parameters: [(any SQLBindable)?]) throws -> OpaquePointer {
        let statement: OpaquePointer
        if let cached = statements[sql] {
            statement = cached
        } else {
            var handle: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &handle, nil) == SQLITE_OK, let handle else {
                throw lastError
            }
            statements[sql] = handle
            statement = handle
        }
        for (offset, parameter) in parameters.enumerated() {
            let index = Int32(offset + 1)
            let status = parameter?.bind(to: statement, at: index) ?? sqlite3_bind_null(statement, index)
            guard status == SQLITE_OK else {
                sqlite3_reset(statement)
                throw lastError
            }
        }
        return statement
    }

    /// Run one statement and return the row ID of the last insert.
    @discardableResult
    func run(_ sql: String, _ parameters: [(any SQLBindable)?] = []) throws -> Int64 {
        let statement = try prepared(sql, parameters)
        defer {
            sqlite3_reset(statement)
            sqlite3_clear_bindings(statement)
        }
        var status = sqlite3_step(statement)
        while status == SQLITE_ROW { status = sqlite3_step(statement) }
        guard status == SQLITE_DONE else { throw lastError }
        return sqlite3_last_insert_rowid(db)
    }

    func rows<T>(
        _ sql: String, _ parameters: [(any SQLBindable)?] = [], _ map: (SQLRow) -> T
    ) throws -> [T] {
        let statement = try prepared(sql, parameters)
        defer {
            sqlite3_reset(statement)
            sqlite3_clear_bindings(statement)
        }
        var result: [T] = []
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: result.append(map(SQLRow(statement: statement)))
            case SQLITE_DONE: return result
            default: throw lastError
            }
        }
    }

    func transaction<T>(_ body: () throws -> T) throws -> T {
        try script("BEGIN IMMEDIATE")
        do {
            let result = try body()
            try script("COMMIT")
            return result
        } catch {
            try? script("ROLLBACK")
            throw error
        }
    }
}
