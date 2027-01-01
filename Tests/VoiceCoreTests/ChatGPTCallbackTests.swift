import Foundation
import Testing
@testable import VoiceCore

@Test(.timeLimit(.minutes(1))) func chatGPTCallbackReturnsOnlyTheMatchingRequest() async throws {
    let (task, redirect) = await startCallback(state: "s-1")
    #expect(redirect.absoluteString.wholeMatch(of: /http:\/\/127\.0\.0\.1:[0-9]+\/auth\/callback/) != nil)
    let port = UInt16(try #require(redirect.port))
    #expect(connectLoopback(port, ipv6: true) == nil)
    let idle = try #require(connectLoopback(port))
    defer { close(idle) }
    let strays = ["GET /favicon.ico", "GET /auth/callback?code=x", "GET /auth/callback?code=x&state=s-2",
                  "GET /auth/callback?code=x&state=s-1&state=s-1", "GET /auth/callback/?code=x&state=s-1",
                  "GET /auth/callbackx?code=x&state=s-1", "GET /auth/%63allback?code=x&state=s-1",
                  "POST /auth/callback?code=x&state=s-1"]
    for stray in strays {
        #expect(exchange("\(stray) HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n", port: port) == "HTTP/1.1 404 Not Found")
    }
    #expect(exchange("GET /auth/callback?code=x&state=s-1&pad=\(String(repeating: "a", count: 9000)) HTTP/1.1\r\n\r\n", port: port) != "HTTP/1.1 200 OK")
    #expect(exchange("GET /auth/callback?code=abc&state=s-1 HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n", port: port) == "HTTP/1.1 200 OK")
    #expect(try await task.value.absoluteString == "http://127.0.0.1:\(port)/auth/callback?code=abc&state=s-1")
    #expect(connectLoopback(port) == nil)
}

@Test(.timeLimit(.minutes(1))) func chatGPTCallbackLeavesOAuthErrorsToTheCaller() async throws {
    let (task, redirect) = await startCallback(state: "s-1")
    let port = UInt16(try #require(redirect.port))
    #expect(exchange("GET /auth/callback?error=access_denied&state=s-1 HTTP/1.1\r\n\r\n", port: port) == "HTTP/1.1 200 OK")
    #expect(try await task.value.query == "error=access_denied&state=s-1")
}

@Test(.timeLimit(.minutes(1))) func chatGPTCallbackStopsPromptlyOnCancellation() async throws {
    let (task, redirect) = await startCallback(state: "s-1")
    let port = UInt16(try #require(redirect.port))
    let started = ContinuousClock.now
    task.cancel()
    await #expect(throws: CancellationError.self) { try await task.value }
    #expect(ContinuousClock.now - started < .seconds(2))
    #expect(exchange("GET /auth/callback?code=abc&state=s-1 HTTP/1.1\r\n\r\n", port: port) == nil)
}

@Test(.timeLimit(.minutes(1))) func chatGPTCallbackFailsWhenTheBrowserDoesNotOpen() async {
    await #expect(throws: VoiceError.self) { try await ChatGPTCallback.receive(state: "s-1") { _ in false } }
    await #expect(throws: VoiceError.self) { try await ChatGPTCallback.receive(state: "") { _ in true } }
}

private func startCallback(state: String) async -> (Task<URL, any Error>, URL) {
    let (redirects, sink) = AsyncStream.makeStream(of: URL.self)
    let task = Task { try await ChatGPTCallback.receive(state: state) { sink.yield($0); return true } }
    return (task, await redirects.first(where: { _ in true })!)
}

private func connectLoopback(_ port: UInt16, ipv6: Bool = false) -> Int32? {
    let fd = socket(ipv6 ? AF_INET6 : AF_INET, SOCK_STREAM, 0)
    var result: Int32
    if ipv6 {
        var address = sockaddr_in6()
        address.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
        address.sin6_family = sa_family_t(AF_INET6)
        address.sin6_port = port.bigEndian
        address.sin6_addr = in6addr_loopback
        result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in6>.size)) }
        }
    } else {
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
    }
    guard result == 0 else { close(fd); return nil }
    return fd
}

private func exchange(_ request: String, port: UInt16) -> String? {
    guard let fd = connectLoopback(port) else { return nil }
    defer { close(fd) }
    _ = Array(request.utf8).withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
    var response = [UInt8]()
    var buffer = [UInt8](repeating: 0, count: 4096)
    while case let count = read(fd, &buffer, buffer.count), count > 0 { response += buffer[..<count] }
    return String(decoding: response, as: UTF8.self).components(separatedBy: "\r\n").first.flatMap { $0.isEmpty ? nil : $0 }
}
