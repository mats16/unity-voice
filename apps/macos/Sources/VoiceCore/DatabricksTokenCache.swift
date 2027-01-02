import CryptoKit
import Foundation

struct DatabricksToken: Sendable {
    let value: String
    let reuseUntil: Date

    init(_ data: Data, now: Date = .now) throws {
        struct Response: Decodable {
            let access_token: String
            let expiry: String?
            let expires_in: Double?
        }
        guard let response = try? JSONDecoder().decode(Response.self, from: data),
              !response.access_token.isEmpty, response.access_token.utf8.allSatisfy({ (33...126).contains($0) }) else {
            throw VoiceError("Databricks にログインし直してください。")
        }
        value = response.access_token
        let absolute = response.expiry.flatMap {
            (try? Date($0, strategy: .iso8601)) ?? (try? Date($0, strategy: .iso8601.time(includingFractionalSeconds: true)))
        }
        let relative = response.expires_in.map { now.addingTimeInterval($0) }
        let expiry = [absolute, relative].compactMap { $0 }.min()
        reuseUntil = expiry?.addingTimeInterval(-300) ?? now.addingTimeInterval(60)
    }
}

@MainActor final class DatabricksTokenCache {
    static let shared = DatabricksTokenCache()

    private enum Entry {
        case ready(DatabricksToken)
        case loading(Task<String, Error>)
    }

    private var entries: [Workspace: Entry] = [:]
    private var invalid: [Workspace: Set<SHA256.Digest>] = [:]
    private struct ConfigVersion: Equatable {
        let device: dev_t
        let inode: ino_t
        let seconds: Int
        let nanoseconds: Int
    }
    private var configVersion: ConfigVersion?

    func checkConfig(_ path: String) -> Bool {
        var info = stat()
        guard stat(path, &info) == 0 else {
            clear()
            configVersion = nil
            return false
        }
        let version = ConfigVersion(device: info.st_dev, inode: info.st_ino,
                                    seconds: info.st_ctimespec.tv_sec, nanoseconds: info.st_ctimespec.tv_nsec)
        if version != configVersion { clear() }
        configVersion = version
        return true
    }

    func clear() {
        for case .loading(let task) in entries.values { task.cancel() }
        entries.removeAll()
        invalid.removeAll()
    }

    func reject(_ token: String, for workspace: Workspace) {
        if case .ready(let cached) = entries[workspace] {
            guard cached.value == token else { return }
            entries[workspace] = nil
        }
        invalid[workspace, default: []].insert(SHA256.hash(data: Data(token.utf8)))
    }

    private func isRejected(_ token: String, for workspace: Workspace) -> Bool {
        invalid[workspace]?.contains(SHA256.hash(data: Data(token.utf8))) == true
    }

    func token(for workspace: Workspace, rejecting rejected: String? = nil, now: Date = .now,
               load: @escaping @Sendable (Bool) async throws -> DatabricksToken) async throws -> String {
        try Task.checkCancellation()
        if let rejected { reject(rejected, for: workspace) }
        switch entries[workspace] {
        case .ready(let cached) where now < cached.reuseUntil:
            return cached.value
        case .loading(let task):
            return try await task.value
        default: break
        }
        let force = rejected != nil || invalid[workspace] != nil
        let task = Task {
            do {
                var token = try await load(force)
                try Task.checkCancellation()
                if !force, isRejected(token.value, for: workspace) {
                    token = try await load(true)
                }
                try Task.checkCancellation()
                guard !isRejected(token.value, for: workspace) else {
                    throw VoiceError("Databricks にログインし直してください。")
                }
                invalid[workspace] = nil
                entries[workspace] = token.reuseUntil > now ? .ready(token) : nil
                return token.value
            } catch {
                if !Task.isCancelled { entries[workspace] = nil }
                throw error
            }
        }
        entries[workspace] = .loading(task)
        return try await task.value
    }
}
