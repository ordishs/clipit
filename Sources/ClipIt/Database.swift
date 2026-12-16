import Foundation
import SQLite3

struct DatabaseError: Error, LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

enum SQLValue {
    case text(String)
    case int(Int)
    case real(Double)
    case null

    init(_ string: String?) { self = string.map(SQLValue.text) ?? .null }
    init(_ int: Int?) { self = int.map(SQLValue.int) ?? .null }
}

struct Row {
    fileprivate let statement: OpaquePointer

    func text(_ column: Int32) -> String? {
        guard sqlite3_column_type(statement, column) != SQLITE_NULL, let raw = sqlite3_column_text(statement, column) else { return nil }
        return String(cString: raw)
    }

    func int(_ column: Int32) -> Int? {
        sqlite3_column_type(statement, column) == SQLITE_NULL ? nil : Int(sqlite3_column_int64(statement, column))
    }

    func real(_ column: Int32) -> Double {
        sqlite3_column_double(statement, column)
    }
}

final class Database {
    private var handle: OpaquePointer?

    init(path: String) throws {
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(path, &handle, flags, nil) == SQLITE_OK else {
            let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "out of memory"
            sqlite3_close(handle)
            throw DatabaseError(message: message)
        }
    }

    deinit {
        sqlite3_close(handle)
    }

    func execute(_ sql: String, _ values: [SQLValue] = []) throws {
        let statement = try prepare(sql, values)
        defer { sqlite3_finalize(statement) }

        let status = sqlite3_step(statement)
        guard status == SQLITE_DONE || status == SQLITE_ROW else { throw failure() }
    }

    func query<T>(_ sql: String, _ values: [SQLValue] = [], map: (Row) -> T?) throws -> [T] {
        let statement = try prepare(sql, values)
        defer { sqlite3_finalize(statement) }

        var rows: [T] = []

        while true {
            let status = sqlite3_step(statement)
            if status == SQLITE_DONE { return rows }
            guard status == SQLITE_ROW else { throw failure() }
            if let value = map(Row(statement: statement)) { rows.append(value) }
        }
    }

    func transaction(_ body: () throws -> Void) throws {
        try execute("BEGIN IMMEDIATE")

        do {
            try body()
            try execute("COMMIT")
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    private func prepare(_ sql: String, _ values: [SQLValue]) throws -> OpaquePointer {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            sqlite3_finalize(statement)
            throw failure()
        }

        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

        for (offset, value) in values.enumerated() {
            let index = Int32(offset + 1)
            let status: Int32

            switch value {
            case .text(let string): status = sqlite3_bind_text(statement, index, string, -1, transient)
            case .int(let int): status = sqlite3_bind_int64(statement, index, Int64(int))
            case .real(let double): status = sqlite3_bind_double(statement, index, double)
            case .null: status = sqlite3_bind_null(statement, index)
            }

            guard status == SQLITE_OK else {
                sqlite3_finalize(statement)
                throw failure()
            }
        }

        return statement
    }

    private func failure() -> DatabaseError {
        DatabaseError(message: handle.map { String(cString: sqlite3_errmsg($0)) } ?? "database closed")
    }
}
