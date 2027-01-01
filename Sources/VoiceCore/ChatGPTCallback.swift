import Foundation
import Network

enum ChatGPTCallback {
    static func receive(state: String, open: @escaping @MainActor @Sendable (URL) -> Bool) async throws -> URL {
        guard !state.isEmpty else { throw VoiceError("ChatGPT のログインを開始できませんでした。") }
        let listener = try NetworkListener(using: .parameters { TCP() }
            .localEndpoint(.hostPort(host: .ipv4(.loopback), port: .any)))
        let (ports, portSink) = AsyncStream.makeStream(of: UInt16.self)
        let (callbacks, callbackSink) = AsyncStream.makeStream(of: URL.self)
        return try await withThrowingTaskGroup(of: URL.self) { group in
            defer { group.cancelAll() }
            group.addTask {
                try await listener.onStateUpdate { listener, state in
                    if case .ready = state, let port = listener.port { portSink.yield(port.rawValue) }
                }.run { connection in
                    guard let port = listener.port else { return }
                    let url = try await callback(from: connection, port: port.rawValue, state: state)
                    let status = url == nil ? "404 Not Found" : "200 OK"
                    let body = "<!doctype html><meta charset=\"utf-8\"><title>Unity Voice</title><p>Unity Voice に戻ってください。このページは閉じてかまいません。</p>"
                    let head = "HTTP/1.1 \(status)\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.utf8.count)\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n"
                    try await connection.send(Data((head + body).utf8), endOfStream: true)
                    if let url { callbackSink.yield(url) }
                }
                throw CancellationError()
            }
            group.addTask {
                try await Task.sleep(for: .seconds(300))
                throw VoiceError("ChatGPT のログインがタイムアウトしました。もう一度お試しください。")
            }
            group.addTask {
                guard let port = await ports.first(where: { _ in true }) else { throw CancellationError() }
                guard await open(URL(string: "http://127.0.0.1:\(port)/auth/callback")!) else {
                    throw VoiceError("ブラウザーを開けませんでした。")
                }
                guard let url = await callbacks.first(where: { _ in true }) else { throw CancellationError() }
                return url
            }
            return try await group.next()!
        }
    }

    private static func callback(from connection: NetworkConnection<TCP>, port: UInt16, state: String) async throws -> URL? {
        let limit = 8192
        var request = Data()
        while request.count < limit, request.firstRange(of: Data("\r\n\r\n".utf8)) == nil {
            let (chunk, metadata) = try await connection.receive(atMost: limit - request.count)
            request += chunk
            if metadata.endOfStream { break }
        }
        guard let end = request.firstRange(of: Data("\r\n".utf8)), request.firstRange(of: Data("\r\n\r\n".utf8)) != nil
        else { return nil }
        let line = String(decoding: request[..<end.lowerBound], as: UTF8.self).split(separator: " ", omittingEmptySubsequences: false)
        guard line.count == 3, line[0] == "GET", line[2] == "HTTP/1.1" || line[2] == "HTTP/1.0", line[1].hasPrefix("/"),
              let url = URL(string: "http://127.0.0.1:\(port)\(line[1])"),
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.percentEncodedPath == "/auth/callback", parts.fragment == nil,
              let states = parts.queryItems?.filter({ $0.name == "state" }),
              states.count == 1, states[0].value == state else { return nil }
        return url
    }
}
