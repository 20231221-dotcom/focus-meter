import Foundation
import SQLite3

/// SQLite に束縛する値。
public enum SQLValue: Equatable, Sendable {
    case null
    case integer(Int64)
    case real(Double)
    case text(String)

    public static func optional(_ value: Double?) -> SQLValue { value.map { .real($0) } ?? .null }
    public static func optional(_ value: Int?) -> SQLValue { value.map { .integer(Int64($0)) } ?? .null }
    public static func optional(_ value: String?) -> SQLValue { value.map { .text($0) } ?? .null }
    public static func date(_ value: Date) -> SQLValue { .real(value.timeIntervalSince1970) }
    public static func optionalDate(_ value: Date?) -> SQLValue { value.map(date) ?? .null }
    public static func bool(_ value: Bool) -> SQLValue { .integer(value ? 1 : 0) }
}

public struct SQLiteError: Error, LocalizedError, Equatable {
    public var code: Int32
    public var message: String
    public var sql: String?

    public var errorDescription: String? {
        "データベースエラー (\(code)): \(message)" + (sql.map { " — \($0)" } ?? "")
    }
}

/// 1行分の読み取り結果。
public struct SQLRow {
    fileprivate let statement: OpaquePointer

    public func isNull(_ index: Int32) -> Bool { sqlite3_column_type(statement, index) == SQLITE_NULL }
    public func int(_ index: Int32) -> Int { Int(sqlite3_column_int64(statement, index)) }
    public func double(_ index: Int32) -> Double { sqlite3_column_double(statement, index) }
    public func string(_ index: Int32) -> String {
        guard let cString = sqlite3_column_text(statement, index) else { return "" }
        return String(cString: cString)
    }
    public func date(_ index: Int32) -> Date { Date(timeIntervalSince1970: double(index)) }

    public func optionalInt(_ index: Int32) -> Int? { isNull(index) ? nil : int(index) }
    public func optionalDouble(_ index: Int32) -> Double? { isNull(index) ? nil : double(index) }
    public func optionalString(_ index: Int32) -> String? { isNull(index) ? nil : string(index) }
    public func optionalDate(_ index: Int32) -> Date? { isNull(index) ? nil : date(index) }
}

/// SQLite3 C API の薄いラッパー。全操作をロックで直列化するためスレッドセーフ。
public final class SQLiteDatabase: @unchecked Sendable {
    private var handle: OpaquePointer?
    private let lock = NSRecursiveLock()
    /// ファイルの場所。インメモリの場合は nil。
    public let fileURL: URL?

    /// - Parameter fileURL: nil の場合はインメモリ DB（テスト用）。
    public init(fileURL: URL?) throws {
        self.fileURL = fileURL
        let path = fileURL?.path ?? ":memory:"
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        var db: OpaquePointer?
        let result = sqlite3_open_v2(path, &db, flags, nil)
        guard result == SQLITE_OK, let db else {
            let message = db.map { String(cString: sqlite3_errmsg($0)) } ?? "データベースを開けませんでした"
            sqlite3_close(db)
            throw SQLiteError(code: result, message: message, sql: nil)
        }
        handle = db
        try execute("PRAGMA foreign_keys = ON")
        if fileURL != nil {
            try execute("PRAGMA journal_mode = WAL")
        }
    }

    deinit {
        sqlite3_close_v2(handle)
    }

    private func error(_ code: Int32, sql: String?) -> SQLiteError {
        SQLiteError(code: code, message: String(cString: sqlite3_errmsg(handle)), sql: sql)
    }

    private func prepare(_ sql: String, _ bindings: [SQLValue]) throws -> OpaquePointer {
        var statement: OpaquePointer?
        let result = sqlite3_prepare_v2(handle, sql, -1, &statement, nil)
        guard result == SQLITE_OK, let statement else { throw error(result, sql: sql) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (offset, value) in bindings.enumerated() {
            let index = Int32(offset + 1)
            let rc: Int32 = switch value {
            case .null: sqlite3_bind_null(statement, index)
            case let .integer(v): sqlite3_bind_int64(statement, index, v)
            case let .real(v): sqlite3_bind_double(statement, index, v)
            case let .text(v): sqlite3_bind_text(statement, index, v, -1, transient)
            }
            guard rc == SQLITE_OK else {
                sqlite3_finalize(statement)
                throw error(rc, sql: sql)
            }
        }
        return statement
    }

    /// 結果を返さない SQL を実行する。
    public func execute(_ sql: String, _ bindings: [SQLValue] = []) throws {
        lock.lock(); defer { lock.unlock() }
        let statement = try prepare(sql, bindings)
        defer { sqlite3_finalize(statement) }
        var rc = sqlite3_step(statement)
        while rc == SQLITE_ROW { rc = sqlite3_step(statement) }
        guard rc == SQLITE_DONE else { throw error(rc, sql: sql) }
    }

    /// 複数文をまとめて実行する（スキーマ作成用、バインドなし）。
    public func executeScript(_ sql: String) throws {
        lock.lock(); defer { lock.unlock() }
        var message: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(handle, sql, nil, nil, &message)
        if rc != SQLITE_OK {
            let text = message.map { String(cString: $0) } ?? "不明なエラー"
            sqlite3_free(message)
            throw SQLiteError(code: rc, message: text, sql: nil)
        }
    }

    public func query<T>(_ sql: String, _ bindings: [SQLValue] = [], map: (SQLRow) throws -> T) throws -> [T] {
        lock.lock(); defer { lock.unlock() }
        let statement = try prepare(sql, bindings)
        defer { sqlite3_finalize(statement) }
        var rows: [T] = []
        while true {
            let rc = sqlite3_step(statement)
            if rc == SQLITE_ROW {
                rows.append(try map(SQLRow(statement: statement)))
            } else if rc == SQLITE_DONE {
                return rows
            } else {
                throw error(rc, sql: sql)
            }
        }
    }

    public func scalarInt(_ sql: String, _ bindings: [SQLValue] = []) throws -> Int {
        try query(sql, bindings) { $0.int(0) }.first ?? 0
    }

    /// トランザクション内で処理を行う。エラー時はロールバックして再スロー。
    public func transaction<T>(_ body: () throws -> T) throws -> T {
        lock.lock(); defer { lock.unlock() }
        try execute("BEGIN IMMEDIATE")
        do {
            let value = try body()
            try execute("COMMIT")
            return value
        } catch {
            do {
                try execute("ROLLBACK")
            } catch let rollbackError {
                throw SQLiteError(
                    code: (rollbackError as? SQLiteError)?.code ?? -1,
                    message: "ロールバックに失敗しました（元のエラー: \(error.localizedDescription)）",
                    sql: nil
                )
            }
            throw error
        }
    }

    public var userVersion: Int {
        get throws { try scalarInt("PRAGMA user_version") }
    }

    public func setUserVersion(_ version: Int) throws {
        try execute("PRAGMA user_version = \(version)")
    }
}
