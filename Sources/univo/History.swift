import Foundation
import Observation
import SQLite3

enum Retention: String, CaseIterable {
    case forever, year, month, week, day, off

    var title: String {
        switch self {
        case .forever: "永遠に"
        case .year: "1年"
        case .month: "1か月"
        case .week: "1週間"
        case .day: "24時間"
        case .off: "保存しない"
        }
    }

    func expiry(of date: Date) -> Date? {
        let calendar = Calendar(identifier: .gregorian)
        switch self {
        case .forever: return nil
        case .year: return calendar.date(byAdding: .year, value: 1, to: date)
        case .month: return calendar.date(byAdding: .month, value: 1, to: date)
        case .week: return calendar.date(byAdding: .day, value: 7, to: date)
        case .day: return date.addingTimeInterval(24 * 60 * 60)
        case .off: return .distantPast
        }
    }
}

@MainActor @Observable
final class History {
    private(set) var items: [HistoryItem] = []
    private(set) var retention = Retention.week
    private(set) var warning: String?
    var recovery: HistoryItem?
    @ObservationIgnored private var database: HistoryDatabase?
    @ObservationIgnored private var defaults: UserDefaults?
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var pendingDeletion = Set<UUID>()

    func open(directory: URL, defaults: UserDefaults, now: Date = .now) {
        self.defaults = defaults
        if let saved = defaults.string(forKey: "historyRetention") {
            guard let policy = Retention(rawValue: saved) else {
                retention = .off
                warning = "保持期間を読み取れないため、保存済みの履歴を変更せずに保存を停止しました。"
                return
            }
            retention = policy
        }
        do {
            let db = try HistoryDatabase(directory: directory)
            database = db
            if retention == .off { try db.clear() }
            else { items = try db.read() }
            prune(now: now)
        } catch {
            database = nil
            warning = "履歴を開けませんでした。保存済みの履歴は削除できず、新しい結果は終了時に消えます。"
        }
    }

    func record(_ item: HistoryItem, needsCopy: Bool) {
        recovery = nil
        guard retention != .off else {
            if needsCopy { recovery = item }
            return
        }
        items.insert(item, at: 0)
        do { try database?.insert(item) }
        catch { warning = "結果を保存できませんでした。終了前にコピーしてください。" }
        prune()
    }

    func expired(under policy: Retention, now: Date = .now) -> [HistoryItem] {
        guard policy != .forever else { return [] }
        return items.filter { (policy.expiry(of: $0.date) ?? .distantFuture) <= now }
    }

    func setRetention(_ policy: Retention, now: Date = .now) {
        guard policy != retention else { return }
        prune(now: now)
        if policy != .off && (!pendingDeletion.isEmpty || (defaults != nil && database == nil)) { return }
        retention = policy
        defaults?.set(policy.rawValue, forKey: "historyRetention")
        recovery = nil
        prune(now: now)
    }

    func delete(_ item: HistoryItem) {
        do {
            try database?.delete([item.id])
            items.removeAll { $0.id == item.id }
            scheduleExpiry()
        } catch { warning = "履歴を削除できませんでした。もう一度お試しください。" }
    }

    func prune(now: Date = .now) {
        for item in expired(under: retention, now: now) { pendingDeletion.insert(item.id) }
        if !pendingDeletion.isEmpty {
            items.removeAll { pendingDeletion.contains($0.id) }
            do {
                try database?.delete(pendingDeletion)
                pendingDeletion.removeAll()
            } catch { warning = "期限切れの履歴を Mac から削除できませんでした。期間を延長する前に再試行してください。" }
        }
        scheduleExpiry()
    }

    private func scheduleExpiry() {
        timer?.cancel()
        guard retention != .forever,
              let date = items.lazy.compactMap({ self.retention.expiry(of: $0.date) }).min() else { return }
        timer = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(max(0, date.timeIntervalSinceNow))) }
            catch { return }
            self?.prune()
        }
    }
}

private final class HistoryDatabase {
    private let db: OpaquePointer

    init(directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        var folder = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        var connection: OpaquePointer?
        let result = sqlite3_open(directory.appending(path: "history.sqlite").path, &connection)
        guard result == SQLITE_OK, let connection else {
            sqlite3_close(connection)
            throw CocoaError(.fileWriteUnknown)
        }
        guard sqlite3_exec(connection, """
            PRAGMA secure_delete = ON;
            CREATE TABLE IF NOT EXISTS history(id TEXT PRIMARY KEY, item BLOB NOT NULL);
            """, nil, nil, nil) == SQLITE_OK else {
            sqlite3_close(connection)
            throw CocoaError(.fileWriteUnknown)
        }
        db = connection
    }

    deinit { sqlite3_close(db) }

    func read() throws -> [HistoryItem] {
        var query: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT item FROM history ORDER BY rowid DESC", -1, &query, nil) == SQLITE_OK
        else { throw CocoaError(.fileReadUnknown) }
        defer { sqlite3_finalize(query) }
        var entries: [HistoryItem] = []
        let decoder = JSONDecoder()
        while true {
            let result = sqlite3_step(query)
            if result == SQLITE_DONE { return entries }
            guard result == SQLITE_ROW, let bytes = sqlite3_column_blob(query, 0) else { throw CocoaError(.fileReadCorruptFile) }
            let data = Data(bytes: bytes, count: Int(sqlite3_column_bytes(query, 0)))
            entries.append(try decoder.decode(HistoryItem.self, from: data))
        }
    }

    func insert(_ item: HistoryItem) throws {
        let data = try JSONEncoder().encode(item)
        var query: OpaquePointer?
        let sql = "INSERT INTO history(id, item) VALUES ('\(item.id.uuidString)', ?)"
        guard sqlite3_prepare_v2(db, sql, -1, &query, nil) == SQLITE_OK else { throw CocoaError(.fileWriteUnknown) }
        try data.withUnsafeBytes { bytes in
            defer { sqlite3_finalize(query) }
            guard sqlite3_bind_blob(query, 1, bytes.baseAddress, Int32(bytes.count), nil) == SQLITE_OK,
                  sqlite3_step(query) == SQLITE_DONE else { throw CocoaError(.fileWriteUnknown) }
        }
    }

    func clear() throws {
        guard sqlite3_exec(db, "DELETE FROM history", nil, nil, nil) == SQLITE_OK else { throw CocoaError(.fileWriteUnknown) }
    }

    func delete(_ items: Set<UUID>) throws {
        let ids = items.map { "'\($0.uuidString)'" }.joined(separator: ",")
        guard sqlite3_exec(db, "DELETE FROM history WHERE id IN (\(ids))", nil, nil, nil) == SQLITE_OK
        else { throw CocoaError(.fileWriteUnknown) }
    }
}
