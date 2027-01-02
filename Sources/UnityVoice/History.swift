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
    private var storageWarning: String?
    private(set) var unsaved = Set<UUID>()
    private var failedDeletes = Set<UUID>()
    var warning: String? {
        if pendingPurge { return "保存済みの履歴を削除できませんでした。削除を自動で再試行します。" }
        if !pendingDeletion.isEmpty { return "期限切れの履歴を削除できませんでした。再試行が成功するまで「保存しない」のみ選べます。" }
        if !failedDeletes.isEmpty { return "履歴を削除できませんでした。もう一度お試しください。" }
        if let storageWarning { return storageWarning }
        if !unsaved.isEmpty { return "履歴に未保存の結果が\(unsaved.count)件あります。終了前にコピーしてください。" }
        return nil
    }
    private(set) var lastRecordedID: UUID?
    var recovery: HistoryItem?
    var latest: HistoryItem? { recovery ?? items.first }
    private var unresolved: [HistoryItem]?
    @ObservationIgnored private var database: HistoryDatabase?
    @ObservationIgnored private var defaults: UserDefaults?
    @ObservationIgnored private var timer: Task<Void, Never>?
    private var pendingPurge = false
    private var directory: URL?
    private var pendingDeletion = Set<UUID>()
    @ObservationIgnored private var retryDelay: TimeInterval = 1

    func disableStorage() {
        retention = .off
        storageWarning = "履歴を安全に開けないため、今回は履歴の保存と設定変更を停止しています。"
    }

    func open(directory: URL, defaults: UserDefaults, now: Date = .now) {
        self.directory = directory
        self.defaults = defaults
        let saved = defaults.object(forKey: "historyRetention")
        let policy = saved == nil ? .week : (saved as? String).flatMap(Retention.init(rawValue:))
        retention = policy ?? .off
        if policy == .off {
            pendingPurge = true
            prune(now: now)
            return
        }
        do {
            let db = try HistoryDatabase(directory: directory)
            database = db
            if policy == nil {
                unresolved = try db.read()
                storageWarning = "保持期間が不明です。履歴の保存を停止しました。保持期間を選び直してください。"
                return
            }
            items = try db.read()
            prune(now: now)
        } catch {
            database = nil
            storageWarning = "履歴を開けないため「保存しない」のみ選べます。新しい結果は終了時に消えます。"
        }
    }

    func record(_ item: HistoryItem?, needsCopy: Bool) {
        recovery = nil
        guard let item else { return }
        guard retention != .off else {
            if needsCopy {
                recovery = item
                lastRecordedID = item.id
            }
            return
        }
        lastRecordedID = item.id
        items.insert(item, at: 0)
        if defaults != nil, (try? database?.write(item, inserting: true)) == nil { unsaved.insert(item.id) }
        prune()
    }

    func toggleFlag(_ id: UUID) throws {
        guard let index = items.firstIndex(where: { $0.id == id }), items[index].output != nil,
              !unsaved.contains(id) else { return }
        var item = items[index]
        item.flaggedAt = item.flaggedAt == nil ? .now : nil
        try database?.write(item, inserting: false)
        items[index] = item
    }

    struct Confirmation: Equatable {
        let policy: Retention
        let ids: Set<UUID>
        let unknownStoredRows: Bool
    }

    func deletions(under policy: Retention, now: Date = .now) -> Confirmation {
        let rows = expired(under: policy, in: unresolved ?? items, now: now)
        return Confirmation(policy: policy, ids: Set(rows.map(\.id)),
                            unknownStoredRows: policy == .off && defaults != nil && database == nil)
    }

    private func expired(under policy: Retention, in items: [HistoryItem], now: Date = .now) -> [HistoryItem] {
        guard policy != .forever else { return [] }
        return items.filter { (policy.expiry(of: $0.date) ?? .distantFuture) <= now }
    }

    var availableRetentions: [Retention] {
        if defaults == nil && storageWarning != nil { return [] }
        if !pendingDeletion.isEmpty || (defaults != nil && database == nil) { return [.off] }
        return Retention.allCases
    }

    @discardableResult
    func setRetention(_ policy: Retention, confirmed: Confirmation? = nil, now: Date = .now) -> Confirmation? {
        prune(now: now)
        guard availableRetentions.contains(policy) else { return nil }
        let change = deletions(under: policy, now: now)
        if (change.unknownStoredRows || !change.ids.isEmpty) && change != confirmed { return change }
        if let unresolved {
            items = unresolved
            self.unresolved = nil
            storageWarning = nil
        }
        if change.unknownStoredRows { pendingPurge = true }
        retention = policy
        defaults?.set(policy.rawValue, forKey: "historyRetention")
        prune(now: now)
        return nil
    }

    func delete(_ item: HistoryItem) {
        do {
            if unsaved.remove(item.id) == nil { try database?.delete([item.id]) }
            failedDeletes.remove(item.id)
            items.removeAll { $0.id == item.id }
            scheduleExpiry()
        } catch { failedDeletes.insert(item.id) }
    }

    func prune(now: Date = .now) {
        let expiredIDs = Set(expired(under: retention, in: items, now: now).map(\.id))
        pendingDeletion.formUnion(expiredIDs.subtracting(unsaved))
        unsaved.subtract(expiredIDs)
        if !expiredIDs.isEmpty { items.removeAll { expiredIDs.contains($0.id) } }
        do {
            if pendingPurge, let directory {
                let db = try HistoryDatabase(directory: directory)
                try db.clear()
                database = db
                pendingPurge = false
                storageWarning = nil
            } else if !pendingDeletion.isEmpty {
                try database?.delete(pendingDeletion)
                failedDeletes.subtract(pendingDeletion)
                pendingDeletion.removeAll()
            }
            retryDelay = 1
        } catch {
            scheduleExpiry()
            retryDelay = min(60, retryDelay * 2)
            return
        }
        scheduleExpiry()
    }

    private func scheduleExpiry() {
        timer?.cancel()
        let next = items.lazy.compactMap { self.retention.expiry(of: $0.date) }.min()
        let retry = pendingDeletion.isEmpty && !pendingPurge ? nil : Date.now.addingTimeInterval(retryDelay)
        guard let date = [next, retry].compactMap({ $0 }).min() else { return }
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

    func write(_ item: HistoryItem, inserting: Bool) throws {
        let data = try JSONEncoder().encode(item)
        var query: OpaquePointer?
        let sql = inserting ? "INSERT INTO history(id, item) VALUES ('\(item.id.uuidString)', ?)"
                            : "UPDATE history SET item = ? WHERE id = '\(item.id.uuidString)'"
        guard sqlite3_prepare_v2(db, sql, -1, &query, nil) == SQLITE_OK else { throw CocoaError(.fileWriteUnknown) }
        try data.withUnsafeBytes { bytes in
            defer { sqlite3_finalize(query) }
            guard sqlite3_bind_blob(query, 1, bytes.baseAddress, Int32(bytes.count), nil) == SQLITE_OK,
                  sqlite3_step(query) == SQLITE_DONE, sqlite3_changes(db) == 1 else { throw CocoaError(.fileWriteUnknown) }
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
