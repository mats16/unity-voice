import SQLite3
import Foundation
import Testing
@testable import UnityVoice

@MainActor
struct HistoryTests {
    private func withHistory(_ test: (History, URL, UserDefaults) throws -> Void) throws {
        let id = UUID().uuidString
        let directory = FileManager.default.temporaryDirectory.appending(path: id)
        let defaults = try #require(UserDefaults(suiteName: id))
        defer {
            defaults.removePersistentDomain(forName: id)
            try? FileManager.default.removeItem(at: directory)
        }
        let history = History()
        history.open(directory: directory, defaults: defaults)
        try #require(history.warning == nil)
        try test(history, directory, defaults)
    }

    @Test func historyDomainMatchesThePackagedApp() throws {
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let info = try PropertyListDecoder().decode(BundleInfo.self, from: Data(contentsOf: root.appending(path: "Info.plist")))
        #expect(UnityVoice.App.historyDomain == info.CFBundleIdentifier)
    }

    private struct BundleInfo: Decodable {
        let CFBundleIdentifier: String
    }

    @Test func onlyOneInstanceCanOwnHistory() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let owner = try #require(try UnityVoice.App.acquireInstanceLock(in: directory))
        #expect(try UnityVoice.App.acquireInstanceLock(in: directory) == nil)
        try owner.close()
        let next = try #require(try UnityVoice.App.acquireInstanceLock(in: directory))
        try next.close()
    }

    @Test func malformedRetentionDoesNotExpireOldHistory() throws {
        try withHistory { history, directory, defaults in
            history.setRetention(.forever)
            let old = HistoryItem(date: .distantPast, mode: .dictate, raw: "保存済み", output: nil)
            history.record(old, needsCopy: false)
            defaults.set(["week"], forKey: "historyRetention")
            let reopened = History()
            reopened.open(directory: directory, defaults: defaults)
            #expect(reopened.warning != nil && reopened.items.isEmpty)
            reopened.setRetention(.forever)
            #expect(reopened.latest?.id == old.id)
        }
    }

    @Test func flagsPersistWithoutReorderingOrChangingConsent() throws {
        try withHistory { history, directory, defaults in
            let reply = HistoryItem(mode: .compose, raw: "依頼", output: "結果", html: "<b>結果</b>",
                                    gatewayRequestId: "request-1", serviceImprovementAllowed: false)
            let legacy = HistoryItem(mode: .translate, raw: "こんにちは", output: "Hello")
            history.record(reply, needsCopy: false)
            history.record(legacy, needsCopy: false)
            var lock: OpaquePointer?
            try #require(sqlite3_open(directory.appending(path: "history.sqlite").path, &lock) == SQLITE_OK)
            defer { sqlite3_close(lock) }
            try #require(sqlite3_exec(lock, "BEGIN EXCLUSIVE", nil, nil, nil) == SQLITE_OK)
            #expect(throws: CocoaError.self) { try history.toggleFlag(reply.id) }
            #expect(history.items.last?.flaggedAt == nil)
            try #require(sqlite3_exec(lock, "ROLLBACK", nil, nil, nil) == SQLITE_OK)
            try history.toggleFlag(reply.id)
            let flaggedAt = try #require(history.items.last?.flaggedAt)
            let reopened = History()
            reopened.open(directory: directory, defaults: defaults)
            #expect(reopened.items.map(\.id) == [legacy.id, reply.id])
            #expect(reopened.latest?.serviceImprovementAllowed == nil && reopened.latest?.flaggedAt == nil)
            let saved = try #require(reopened.items.last)
            #expect(saved.flaggedAt == flaggedAt && saved.date == reply.date && saved.html == reply.html)
            #expect(saved.gatewayRequestId == "request-1" && saved.serviceImprovementAllowed == false)
            try reopened.toggleFlag(reply.id)
            try reopened.toggleFlag(legacy.id)
            let final = History()
            final.open(directory: directory, defaults: defaults)
            #expect(final.items.last?.flaggedAt == nil && final.latest?.flaggedAt != nil)
            final.prune(now: .distantFuture)
            #expect(final.items.isEmpty)
        }
    }

    @Test func defaultPersistsTextAndIndividualDeletions() throws {
        try withHistory { history, directory, defaults in
            #expect(history.retention == .week)
            let a = HistoryItem(mode: .dictate, raw: "未整文", output: nil)
            let b = HistoryItem(mode: .translate, raw: "翻訳します", output: "It's done.\n🍎")
            history.record(a, needsCopy: true)
            history.record(b, needsCopy: false)
            let reopened = History()
            reopened.open(directory: directory, defaults: defaults)
            #expect(reopened.items.map(\.id) == [b.id, a.id])
            let latest = try #require(reopened.items.first)
            #expect(latest.raw == b.raw && latest.output == b.output && latest.mode == .translate)
            #expect(latest.date == b.date)
            #expect(history.lastRecordedID == b.id)
            reopened.delete(latest)
            #expect(reopened.lastRecordedID == nil)
            let final = History()
            final.open(directory: directory, defaults: defaults)
            #expect(final.items.map(\.text) == ["未整文"])
            let expiry = try #require(Calendar(identifier: .gregorian).date(byAdding: .day, value: 7, to: a.date))
            final.prune(now: expiry.addingTimeInterval(-1))
            #expect(final.items.count == 1)
            final.prune(now: expiry)
            #expect(final.items.isEmpty)
        }
    }

    @Test func unknownPeriodDoesNotDestroyDataOrCollectNewText() throws {
        try withHistory { history, directory, defaults in
            history.record(HistoryItem(mode: .dictate, raw: "保存済み", output: nil), needsCopy: false)
            defaults.set("unsupported", forKey: "historyRetention")
            let reopened = History()
            reopened.open(directory: directory, defaults: defaults)
            #expect(reopened.warning != nil && reopened.retention == .off)
            reopened.record(HistoryItem(mode: .dictate, raw: "新規", output: nil), needsCopy: true)
            #expect(reopened.deletions(under: .off).ids.count == 1)
            reopened.setRetention(.week)
            #expect(reopened.latest?.text == "新規" && reopened.items.map(\.text) == ["保存済み"])
            reopened.recovery = nil
            #expect(reopened.latest?.text == "保存済み")
            let final = History()
            final.open(directory: directory, defaults: defaults)
            #expect(final.items.map(\.text) == ["保存済み"])
            defaults.set("unsupported", forKey: "historyRetention")
            let unresolved = History()
            unresolved.open(directory: directory, defaults: defaults)
            unresolved.setRetention(.off, confirmed: unresolved.deletions(under: .off))
            let cleared = History()
            cleared.open(directory: directory, defaults: defaults)
            #expect(cleared.warning == nil && cleared.items.isEmpty && cleared.retention == .off)
        }
    }

    @Test func shorterPeriodsExpireOnChangeAndRelaunch() throws {
        try withHistory { history, directory, defaults in
            let now = Date()
            history.record(HistoryItem(date: now.addingTimeInterval(-86400), mode: .dictate, raw: "昨日", output: nil), needsCopy: false)
            history.record(HistoryItem(date: now, mode: .dictate, raw: "今日", output: nil), needsCopy: false)
            history.setRetention(.day, confirmed: history.deletions(under: .day, now: now), now: now)
            #expect(history.items.map(\.text) == ["今日"])
            let reopened = History()
            reopened.open(directory: directory, defaults: defaults, now: now.addingTimeInterval(86400))
            #expect(reopened.retention == .day && reopened.items.isEmpty)
            reopened.setRetention(.forever)
            let final = History()
            final.open(directory: directory, defaults: defaults)
            #expect(final.retention == .forever && final.items.isEmpty)
        }
    }

    @Test func disabledHistoryNeverRestoresResults() throws {
        try withHistory { history, directory, defaults in
            let item = HistoryItem(mode: .dictate, raw: "原文", output: "結果")
            history.record(item, needsCopy: false)
            history.setRetention(.off, confirmed: history.deletions(under: .off))
            history.record(item, needsCopy: false)
            #expect(history.items.isEmpty && history.recovery == nil)
            history.record(item, needsCopy: true)
            #expect(history.items.isEmpty && history.recovery?.id == item.id)
            #expect(history.lastRecordedID == item.id)
            let reopened = History()
            reopened.open(directory: directory, defaults: defaults)
            #expect(reopened.retention == .off && reopened.items.isEmpty && reopened.recovery == nil)
            history.setRetention(.forever)
            #expect(history.recovery?.id == item.id)
            let final = History()
            final.open(directory: directory, defaults: defaults)
            #expect(final.items.isEmpty)
            history.record(item, needsCopy: false)
            #expect(history.recovery == nil)
        }
    }

    @Test func unreadableHistoryHasUnknownDeletionCount() throws {
        try withHistory { history, directory, defaults in
            #expect(history.deletions(under: .off).ids.count == 0)
            history.record(HistoryItem(mode: .dictate, raw: "保存済み", output: nil), needsCopy: false)
            #expect(history.deletions(under: .off).ids.count == 1)
            let failed = History()
            failed.open(directory: directory.appending(path: "history.sqlite"), defaults: defaults)
            let item = HistoryItem(date: .now.addingTimeInterval(-172800), mode: .dictate, raw: "未保存", output: nil)
            failed.record(item, needsCopy: false)
            #expect(failed.unsaved == [item.id] && failed.latest?.id == item.id)
            #expect(failed.availableRetentions == [.off])
            #expect(failed.setRetention(.day) == nil)
            #expect(failed.retention == .week && failed.latest?.id == item.id)
            let first = try #require(failed.setRetention(.off))
            #expect(first.unknownStoredRows && first.ids == [item.id])
            let next = HistoryItem(mode: .dictate, raw: "確認中", output: nil)
            failed.record(next, needsCopy: true)
            let updated = try #require(failed.setRetention(.off, confirmed: first))
            #expect(updated.unknownStoredRows && updated.ids == [item.id, next.id])
            #expect(failed.retention == .week && failed.latest?.id == next.id)
            failed.setRetention(.off, confirmed: updated)
            #expect(failed.retention == .off && failed.items.isEmpty)
            let reopened = History()
            reopened.open(directory: directory, defaults: defaults)
            #expect(reopened.items.isEmpty && reopened.retention == .off)
        }
    }

    @Test func expiresWhileWindowStaysOpen() async throws {
        let history = History()
        history.setRetention(.day)
        let recent = HistoryItem(mode: .dictate, raw: "直近", output: nil)
        let old = HistoryItem(date: .now.addingTimeInterval(-86400 + 0.3), mode: .translate, raw: "期限直前", output: nil)
        history.record(old, needsCopy: false)
        history.record(recent, needsCopy: false)
        #expect(history.items.count == 2)
        try await Task.sleep(for: .seconds(1))
        #expect(history.items.map(\.id) == [recent.id])
    }

    @Test func calendarBoundaries() throws {
        let calendar = Calendar(identifier: .gregorian)
        let date = try #require(calendar.date(from: DateComponents(year: 2024, month: 1, day: 31, hour: 12)))
        let leapDay = try #require(calendar.date(from: DateComponents(year: 2024, month: 2, day: 29, hour: 12)))
        #expect(Retention.month.expiry(of: date) == leapDay)
        #expect(Retention.year.expiry(of: leapDay) == calendar.date(from: DateComponents(year: 2025, month: 2, day: 28, hour: 12)))
        #expect(Retention.week.expiry(of: date) == calendar.date(byAdding: .day, value: 7, to: date))
        #expect(Retention.day.expiry(of: date) == date.addingTimeInterval(86400))
        #expect(Retention.forever.expiry(of: date) == nil)
    }
}

extension HistoryTests {
    @Test func changingDeletionTargetsRequireNewConsent() throws {
        let history = History()
        history.setRetention(.forever)
        let now = Date()
        let a = HistoryItem(date: now.addingTimeInterval(-86400), mode: .dictate, raw: "a", output: nil)
        let b = HistoryItem(date: now.addingTimeInterval(-86399), mode: .dictate, raw: "b", output: nil)
        history.record(a, needsCopy: false)
        history.record(b, needsCopy: false)
        let first = try #require(history.setRetention(.day, now: now))
        #expect(first.ids == [a.id])
        let later = now.addingTimeInterval(2)
        let next = try #require(history.setRetention(.day, confirmed: first, now: later))
        #expect(next.ids == [a.id, b.id] && history.retention == .forever)
        history.delete(a)
        let swapped = try #require(history.setRetention(.day, confirmed: first, now: later))
        #expect(swapped.ids == [b.id] && history.items.count == 1)
        history.setRetention(.day, confirmed: swapped, now: later)
        #expect(history.items.isEmpty && history.retention == .day)
    }
}

extension HistoryTests {
    @Test func successfulRetryClearsDeletionWarnings() throws {
        try withHistory { history, directory, _ in
            var db: OpaquePointer?
            try #require(sqlite3_open(directory.appending(path: "history.sqlite").path, &db) == SQLITE_OK)
            defer { sqlite3_close(db) }
            for expire in [false, true] {
                let item = HistoryItem(mode: .dictate, raw: "retry", output: nil)
                history.record(item, needsCopy: false)
                try #require(sqlite3_exec(db, "BEGIN EXCLUSIVE", nil, nil, nil) == SQLITE_OK)
                if expire { history.prune(now: .distantFuture) } else { history.delete(item) }
                #expect(history.warning != nil)
                try #require(sqlite3_exec(db, "ROLLBACK", nil, nil, nil) == SQLITE_OK)
                if expire { history.prune() } else { history.delete(item) }
                #expect(history.warning == nil && history.items.isEmpty)
            }
        }
    }
}

extension HistoryTests {
    @Test func failedInsertsStayIdentifiableUntilRemoval() throws {
        try withHistory { history, directory, _ in
            var db: OpaquePointer?
            try #require(sqlite3_open(directory.appending(path: "history.sqlite").path, &db) == SQLITE_OK)
            defer { sqlite3_close(db) }
            let a = HistoryItem(mode: .dictate, raw: "a", output: nil)
            let b = HistoryItem(mode: .dictate, raw: "b", output: nil)
            try #require(sqlite3_exec(db, "BEGIN EXCLUSIVE", nil, nil, nil) == SQLITE_OK)
            history.record(a, needsCopy: true)
            history.record(b, needsCopy: true)
            try #require(sqlite3_exec(db, "ROLLBACK", nil, nil, nil) == SQLITE_OK)
            let saved = HistoryItem(mode: .dictate, raw: "saved", output: nil)
            history.record(saved, needsCopy: true)
            #expect(history.unsaved == [a.id, b.id] && history.lastRecordedID == saved.id)
            history.delete(a)
            #expect(history.unsaved == [b.id] && history.warning != nil)
            history.prune(now: .distantFuture)
            #expect(history.unsaved.isEmpty && history.warning == nil)
        }
    }
}

extension HistoryTests {
    @Test func memoryOnlyRowsCanBeRemovedWhileLocked() throws {
        try withHistory { history, directory, _ in
            var db: OpaquePointer?
            try #require(sqlite3_open(directory.appending(path: "history.sqlite").path, &db) == SQLITE_OK)
            defer { sqlite3_close(db) }
            try #require(sqlite3_exec(db, "BEGIN EXCLUSIVE", nil, nil, nil) == SQLITE_OK)
            let a = HistoryItem(mode: .dictate, raw: "a", output: nil)
            let b = HistoryItem(mode: .dictate, raw: "b", output: nil)
            history.record(a, needsCopy: true)
            history.record(b, needsCopy: true)
            history.delete(b)
            #expect(history.latest?.id == a.id && history.unsaved == [a.id])
            history.prune(now: .distantFuture)
            #expect(history.latest == nil && history.unsaved.isEmpty && history.warning == nil)
        }
    }
}

extension HistoryTests {
    @Test(arguments: [false, true])
    func failedDeletionIsRetriedWhileIdle(startupPurge: Bool) async throws {
        let id = UUID().uuidString
        let directory = FileManager.default.temporaryDirectory.appending(path: id)
        let defaults = try #require(UserDefaults(suiteName: id))
        defer {
            defaults.removePersistentDomain(forName: id)
            try? FileManager.default.removeItem(at: directory)
        }
        let history = History()
        history.open(directory: directory, defaults: defaults)
        history.record(HistoryItem(mode: .dictate, raw: "retry", output: nil), needsCopy: false)
        var db: OpaquePointer?
        try #require(sqlite3_open(directory.appending(path: "history.sqlite").path, &db) == SQLITE_OK)
        defer { sqlite3_close(db) }
        try #require(sqlite3_exec(db, "BEGIN EXCLUSIVE", nil, nil, nil) == SQLITE_OK)
        let retrying: History
        if startupPurge {
            defaults.set(Retention.off.rawValue, forKey: "historyRetention")
            retrying = History()
            retrying.open(directory: directory, defaults: defaults)
            #expect(retrying.retention == .off)
        } else {
            retrying = history
            history.prune(now: .distantFuture)
        }
        try #require(retrying.items.isEmpty && retrying.warning != nil)
        #expect(retrying.availableRetentions == [.off])
        try #require(sqlite3_exec(db, "ROLLBACK", nil, nil, nil) == SQLITE_OK)
        for _ in 0..<40 where retrying.warning != nil {
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(retrying.warning == nil)
        #expect(retrying.availableRetentions == Retention.allCases)
        var query: OpaquePointer?
        try #require(sqlite3_prepare_v2(db, "SELECT count(*) FROM history", -1, &query, nil) == SQLITE_OK)
        defer { sqlite3_finalize(query) }
        try #require(sqlite3_step(query) == SQLITE_ROW)
        #expect(sqlite3_column_int(query, 0) == 0)
    }
}

extension HistoryTests {
    @Test func lockIOFailureLeavesRecoveryAvailableWithoutStorage() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try Data().write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        #expect(throws: (any Error).self) { try UnityVoice.App.acquireInstanceLock(in: file) }
        let app = UnityVoice.App()
        app.configureHistory(lock: nil)
        let history = app.history
        history.setRetention(.week)
        #expect(history.availableRetentions.isEmpty && history.retention == .off && history.warning != nil)
        let item = HistoryItem(mode: .dictate, raw: "retry", output: nil)
        history.record(item, needsCopy: true)
        #expect(history.items.isEmpty && history.recovery?.id == item.id)
    }
}
