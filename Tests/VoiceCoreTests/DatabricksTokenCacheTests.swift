import Foundation
import Testing
@testable import VoiceCore

private let demo = Workspace(name: "demo", host: "https://demo.cloud.databricks.com?w=1")

@Test func tokenUsesEarlierExpiryAndSafetyMargin() throws {
    let now = Date(timeIntervalSince1970: 0)
    let absolute = Data(#"{"access_token":"abc","expiry":"1970-01-01T00:10:00.500Z","expires_in":3600}"#.utf8)
    let relative = Data(#"{"access_token":"abc","expiry":"1970-01-01T01:00:00Z","expires_in":400}"#.utf8)
    #expect(try DatabricksToken(absolute, now: now).reuseUntil == now.addingTimeInterval(300.5))
    #expect(try DatabricksToken(relative, now: now).reuseUntil == now.addingTimeInterval(100))
    for bad in [#"{"access_token":""}"#, #"{"access_token":"bad\nheader"}"#, "{}"] {
        #expect(throws: VoiceError.self) { try DatabricksToken(Data(bad.utf8)) }
    }
}

@MainActor @Test func cachedTokensRespectWorkspaceExpiryAndInvalidation() async throws {
    let cache = DatabricksTokenCache()
    let now = Date.now
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let target = directory.appendingPathComponent("profiles")
    let link = directory.appendingPathComponent("config")
    try Data().write(to: target)
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
    #expect(cache.checkConfig(link.path))
    func read(_ key: Workspace, _ value: String, after: Double = 0, rejecting rejected: String? = nil) async throws -> String {
        let date = now.addingTimeInterval(after)
        return try await cache.token(for: key, rejecting: rejected, now: date) { _ in
            try DatabricksToken(Data("{\"access_token\":\"\(value)\"}".utf8), now: date)
        }
    }
    #expect(try await read(demo, "first") == "first")
    #expect(try await read(Workspace(name: "other", host: demo.host), "other") == "other")
    #expect(try await read(Workspace(name: demo.name, host: "https://demo.cloud.databricks.com?w=2"), "second") == "second")
    #expect(try await read(demo, "unused", after: 59) == "first")
    #expect(try await read(demo, "expired", after: 60) == "expired")
    #expect(try await read(demo, "forced", after: 61, rejecting: "expired") == "forced")
    cache.reject("expired", for: demo)
    #expect(try await read(demo, "unused", after: 62, rejecting: "expired") == "forced")
    cache.reject("forced", for: demo)
    #expect(try await read(demo, "fresh", after: 63) == "fresh")
    #expect(cache.checkConfig(link.path))
    #expect(try await read(demo, "unused", after: 64) == "fresh")
    try Data("changed".utf8).write(to: target, options: .atomic)
    #expect(cache.checkConfig(link.path))
    #expect(try await read(demo, "changed", after: 64) == "changed")
    cache.clear()
    #expect(try await read(demo, "login", after: 65) == "login")
}

@MainActor @Test func concurrentRequestsShareFetchAndRecoverFromFailure() async throws {
    let cache = DatabricksTokenCache()
    await #expect(throws: VoiceError.self) {
        try await cache.token(for: demo) { _ in throw VoiceError("failure") }
    }
    let values = try await withThrowingTaskGroup(of: String.self) { group in
        for _ in 0..<10 {
            group.addTask {
                try await cache.token(for: demo) { _ in
                    await Task.yield()
                    return try DatabricksToken(Data("{\"access_token\":\"\(UUID())\"}".utf8))
                }
            }
        }
        var tokens = Set<String>()
        for try await value in group { tokens.insert(value) }
        return tokens
    }
    #expect(values.count == 1)
}

@MainActor @Test func rejectionSurvivesValidationGapAndLoadFailure() async throws {
    let cache = DatabricksTokenCache()
    let old = try DatabricksToken(Data(#"{"access_token":"old"}"#.utf8))
    _ = try await cache.token(for: demo) { _ in old }
    cache.reject("old", for: demo)
    await #expect(throws: VoiceError.self) {
        try await cache.token(for: demo) { forced in
            #expect(forced)
            return old
        }
    }
    let replacement = try await cache.token(for: demo) { forced in
        #expect(forced)
        return try DatabricksToken(Data(#"{"access_token":"new"}"#.utf8))
    }
    #expect(replacement == "new")
}

@MainActor @Test func unauthorizedDuringFetchSharesReplacement() async throws {
    let cache = DatabricksTokenCache()
    let started = AsyncStream<Void>.makeStream()
    let resume = AsyncStream<Void>.makeStream()
    let ordinary = Task {
        try await cache.token(for: demo) { forced in
            if forced { return try DatabricksToken(Data(#"{"access_token":"new"}"#.utf8)) }
            started.continuation.finish()
            for await _ in resume.stream {}
            return try DatabricksToken(Data(#"{"access_token":"old"}"#.utf8))
        }
    }
    for await _ in started.stream {}
    cache.reject("old", for: demo)
    cache.reject("other", for: demo)
    resume.continuation.finish()
    #expect(try await ordinary.value == "new")
    let retry = try await cache.token(for: demo, rejecting: "old") { _ in throw VoiceError("duplicate load") }
    #expect(retry == "new")
    await #expect(throws: VoiceError.self) {
        try await cache.token(for: demo, rejecting: "new") { _ in
            try DatabricksToken(Data(#"{"access_token":"new"}"#.utf8))
        }
    }
}
