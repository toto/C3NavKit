import Foundation
import SQLite3

/// Keeps map data on disk, so maps open instantly and work offline: API responses and
/// tiles with their ETags, and small values like the map version.
///
/// Backed by one SQLite database per instance.
public actor C3NavStore {
    /// A stored API response.
    public struct Response: Sendable {
        public let data: Data
        /// The server's ETag, to ask whether the response changed.
        public let etag: String?
        public let storedAt: Date
    }

    public enum Failure: Error, LocalizedError {
        case sqlite(String)

        public var errorDescription: String? {
            switch self {
            case .sqlite(let message): String(localized: "The map store couldn't be accessed: \(message)", bundle: .module)
            }
        }
    }

    /// `nil` for an in-memory store.
    public let fileURL: URL?
    private let connection: Connection
    private var database: OpaquePointer { connection.database }

    /// Owns the SQLite connection, closing it when the store goes away. Only the store's
    /// actor uses it.
    private final class Connection: @unchecked Sendable {
        let database: OpaquePointer

        init(_ database: OpaquePointer) {
            self.database = database
        }

        deinit {
            sqlite3_close(database)
        }
    }

    /// Opens (or creates) a store at `fileURL`, or in memory if `nil`.
    public init(fileURL: URL?) throws {
        if let fileURL {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        }
        var database: OpaquePointer?
        let path = fileURL?.path(percentEncoded: false) ?? ":memory:"
        guard sqlite3_open_v2(path, &database, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK,
              let database
        else {
            let message = database.map { String(cString: sqlite3_errmsg($0)) } ?? "can't open \(path)"
            sqlite3_close(database)
            throw Failure.sqlite(message)
        }
        self.fileURL = fileURL
        connection = Connection(database)
        try Self.migrate(database)
    }

    /// The store for an instance, in Application Support (excluded from backups, never
    /// purged by the system).
    public static func persistent(for instance: URL) throws -> C3NavStore {
        try C3NavStore(fileURL: persistentURL(for: instance))
    }

    /// Where ``persistent(for:)`` keeps an instance's data.
    public static func persistentURL(for instance: URL) throws -> URL {
        var directory = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appending(path: "C3NavKit", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        let name = [instance.host(), instance.port.map(String.init)].compactMap { $0 }.joined(separator: "_")
        return directory.appending(path: "\(name.isEmpty ? "default" : name).sqlite")
    }

    /// Deletes everything stored for an instance by ``persistent(for:)``.
    public static func deletePersistentData(for instance: URL) throws {
        let url = try persistentURL(for: instance)
        for suffix in ["", "-wal", "-shm"] {
            let file = URL(filePath: url.path(percentEncoded: false) + suffix)
            if FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) {
                try FileManager.default.removeItem(at: file)
            }
        }
    }

    // MARK: - Responses

    public func response(for path: String) -> Response? {
        query("SELECT data, etag, stored_at FROM responses WHERE path = ?", [.text(path)]) { row in
            Response(data: row.data(0), etag: row.optionalText(1), storedAt: Date(timeIntervalSince1970: row.double(2)))
        }.first
    }

    public func store(_ data: Data, etag: String?, for path: String) throws {
        try execute(
            "INSERT OR REPLACE INTO responses (path, data, etag, stored_at) VALUES (?, ?, ?, ?)",
            [.text(path), .blob(data), etag.map(Value.text) ?? .null, .double(Date.now.timeIntervalSince1970)]
        )
    }

    /// Removes the oldest responses whose path starts with `prefix`, keeping the newest
    /// `count`.
    public func pruneResponses(withPrefix prefix: String, keeping count: Int) throws {
        try execute(
            """
            DELETE FROM responses WHERE substr(path, 1, ?) = ? AND path NOT IN (
                SELECT path FROM responses WHERE substr(path, 1, ?) = ? ORDER BY stored_at DESC LIMIT ?
            )
            """,
            [.int(prefix.count), .text(prefix), .int(prefix.count), .text(prefix), .int(count)]
        )
    }

    // MARK: - Tiles

    /// A stored tile image.
    public struct Tile: Sendable {
        public let data: Data
        public let etag: String?
        /// The map version the tile was fetched or last confirmed at; see
        /// ``C3NavClient/mapVersion()``.
        public let mapVersion: String?
    }

    public func tile(at url: URL) -> Tile? {
        query("SELECT data, etag, map_version FROM tiles WHERE url = ?", [.text(url.absoluteString)]) { row in
            Tile(data: row.data(0), etag: row.optionalText(1), mapVersion: row.optionalText(2))
        }.first
    }

    public func storeTile(_ data: Data, etag: String?, mapVersion: String?, at url: URL, coordinate: TileCoordinate) throws {
        try execute(
            "INSERT OR REPLACE INTO tiles (url, level, z, data, etag, map_version, stored_at) VALUES (?, ?, ?, ?, ?, ?, ?)",
            [
                .text(url.absoluteString), .int(coordinate.level), .int(coordinate.z), .blob(data),
                etag.map(Value.text) ?? .null, mapVersion.map(Value.text) ?? .null, .double(Date.now.timeIntervalSince1970),
            ]
        )
    }

    /// Records that a stored tile is still current at `mapVersion`, e.g. after a 304.
    public func confirmTile(at url: URL, mapVersion: String?) throws {
        try execute("UPDATE tiles SET map_version = ? WHERE url = ?", [mapVersion.map(Value.text) ?? .null, .text(url.absoluteString)])
    }

    /// The number of stored tiles.
    public func tileCount() -> Int {
        query("SELECT COUNT(*) FROM tiles", []) { $0.int(0) }.first ?? 0
    }

    /// Removes all stored tiles, keeping API responses so the map still opens.
    public func removeAllTiles() throws {
        try execute("DELETE FROM tiles", [])
        try execute("VACUUM", [])
    }

    // MARK: - Values

    /// A small stored value, e.g. the map version.
    public func value(for key: String) -> String? {
        query("SELECT value FROM metadata WHERE key = ?", [.text(key)]) { $0.optionalText(0) }.first ?? nil
    }

    public func setValue(_ value: String?, for key: String) throws {
        if let value {
            try execute("INSERT OR REPLACE INTO metadata (key, value) VALUES (?, ?)", [.text(key), .text(value)])
        } else {
            try execute("DELETE FROM metadata WHERE key = ?", [.text(key)])
        }
    }

    // MARK: - Maintenance

    /// The size of the stored data, in bytes.
    public func size() -> Int {
        let pages = query("PRAGMA page_count", []) { $0.int(0) }.first ?? 0
        let pageSize = query("PRAGMA page_size", []) { $0.int(0) }.first ?? 0
        return pages * pageSize
    }

    /// Removes all stored data, keeping the store usable.
    public func removeAll() throws {
        try execute("DELETE FROM responses", [])
        try execute("DELETE FROM tiles", [])
        try execute("DELETE FROM metadata", [])
        try execute("VACUUM", [])
    }

    // MARK: - SQLite

    private static let schemaVersion: Int32 = 2

    private static func migrate(_ database: OpaquePointer) throws {
        var statement: OpaquePointer?
        sqlite3_prepare_v2(database, "PRAGMA user_version", -1, &statement, nil)
        let version = sqlite3_step(statement) == SQLITE_ROW ? sqlite3_column_int(statement, 0) : 0
        sqlite3_finalize(statement)
        guard version < schemaVersion else { return }

        let schema = """
            PRAGMA journal_mode = WAL;
            CREATE TABLE IF NOT EXISTS responses (path TEXT PRIMARY KEY, data BLOB NOT NULL, etag TEXT, stored_at REAL NOT NULL);
            CREATE TABLE IF NOT EXISTS metadata (key TEXT PRIMARY KEY, value TEXT);
            CREATE TABLE IF NOT EXISTS tiles (
                url TEXT PRIMARY KEY, level INTEGER NOT NULL, z INTEGER NOT NULL, data BLOB NOT NULL,
                etag TEXT, map_version TEXT, stored_at REAL NOT NULL
            );
            PRAGMA user_version = \(schemaVersion);
            """
        var error: UnsafeMutablePointer<CChar>?
        guard sqlite3_exec(database, schema, nil, nil, &error) == SQLITE_OK else {
            let message = error.map { String(cString: $0) } ?? "migration failed"
            sqlite3_free(error)
            throw Failure.sqlite(message)
        }
    }

    enum Value {
        case text(String)
        case blob(Data)
        case double(Double)
        case int(Int)
        case null
    }

    struct Row {
        let statement: OpaquePointer

        func data(_ column: Int32) -> Data {
            guard let bytes = sqlite3_column_blob(statement, column) else { return Data() }
            return Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, column)))
        }

        func optionalText(_ column: Int32) -> String? {
            sqlite3_column_text(statement, column).map { String(cString: $0) }
        }

        func double(_ column: Int32) -> Double {
            sqlite3_column_double(statement, column)
        }

        func int(_ column: Int32) -> Int {
            Int(sqlite3_column_int64(statement, column))
        }
    }

    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private func prepare(_ sql: String, _ values: [Value]) throws -> OpaquePointer {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw Failure.sqlite(String(cString: sqlite3_errmsg(database)))
        }
        for (offset, value) in values.enumerated() {
            let index = Int32(offset + 1)
            switch value {
            case .text(let text): sqlite3_bind_text(statement, index, text, -1, Self.transient)
            case .blob(let data): _ = data.withUnsafeBytes { sqlite3_bind_blob(statement, index, $0.baseAddress, Int32($0.count), Self.transient) }
            case .double(let double): sqlite3_bind_double(statement, index, double)
            case .int(let int): sqlite3_bind_int64(statement, index, Int64(int))
            case .null: sqlite3_bind_null(statement, index)
            }
        }
        return statement
    }

    func execute(_ sql: String, _ values: [Value]) throws {
        let statement = try prepare(sql, values)
        defer { sqlite3_finalize(statement) }
        let result = sqlite3_step(statement)
        guard result == SQLITE_DONE || result == SQLITE_ROW else {
            throw Failure.sqlite(String(cString: sqlite3_errmsg(database)))
        }
    }

    /// Runs a query, returning nothing if it fails: a broken cache entry is a cache miss.
    func query<T>(_ sql: String, _ values: [Value], _ read: (Row) -> T) -> [T] {
        guard let statement = try? prepare(sql, values) else { return [] }
        defer { sqlite3_finalize(statement) }
        var results: [T] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            results.append(read(Row(statement: statement)))
        }
        return results
    }
}
