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
            reopened.delete(latest)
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
            reopened.record(HistoryItem(mode: .dictate, raw: "新規", output: nil), needsCopy: false)
            defaults.removeObject(forKey: "historyRetention")
            let final = History()
            final.open(directory: directory, defaults: defaults)
            #expect(final.items.map(\.text) == ["保存済み"])
        }
    }

    @Test func shorterPeriodsExpireOnChangeAndRelaunch() throws {
        try withHistory { history, directory, defaults in
            let now = Date()
            history.record(HistoryItem(date: now.addingTimeInterval(-86400), mode: .dictate, raw: "昨日", output: nil), needsCopy: false)
            history.record(HistoryItem(date: now, mode: .dictate, raw: "今日", output: nil), needsCopy: false)
            history.setRetention(.day, now: now)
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
            history.setRetention(.off)
            history.record(item, needsCopy: false)
            #expect(history.items.isEmpty && history.recovery == nil)
            history.record(item, needsCopy: true)
            #expect(history.items.isEmpty && history.recovery?.id == item.id)
            let reopened = History()
            reopened.open(directory: directory, defaults: defaults)
            #expect(reopened.retention == .off && reopened.items.isEmpty && reopened.recovery == nil)
            history.setRetention(.forever)
            #expect(history.recovery == nil)
            let final = History()
            final.open(directory: directory, defaults: defaults)
            #expect(final.items.isEmpty)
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
