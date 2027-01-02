import Foundation
import Security

struct ChatGPTIdentity: Sendable {
    let subject: String
    let email: String?

    static func verify(_ token: String, jwks: Data, clientID: String, nonce: String) throws -> ChatGPTIdentity {
        let parts = token.split(separator: ".", omittingEmptySubsequences: false)
        let claimsDecoder = JSONDecoder()
        claimsDecoder.keyDecodingStrategy = .convertFromSnakeCase
        guard parts.count == 3, !clientID.isEmpty, !nonce.isEmpty,
              let headerData = base64URL(parts[0]), let payload = base64URL(parts[1]), let signature = base64URL(parts[2]),
              let header = try? JSONDecoder().decode(Header.self, from: headerData), header.alg == "RS256",
              let keys = try? JSONDecoder().decode(KeySet.self, from: jwks).keys,
              let key = keys.first(where: { $0.kid == header.kid && $0.kty == "RSA" && ($0.use ?? "sig") == "sig" && ($0.alg ?? "RS256") == "RS256" })?.publicKey,
              SecKeyVerifySignature(key, .rsaSignatureMessagePKCS1v15SHA256, Data("\(parts[0]).\(parts[1])".utf8) as CFData, signature as CFData, nil),
              let claims = try? claimsDecoder.decode(Claims.self, from: payload),
              claims.iss == "https://auth.openai.com",
              claims.aud.values.contains(clientID),
              claims.azp.map({ $0 == clientID }) ?? (claims.aud.values.count == 1),
              claims.exp > Date().timeIntervalSince1970,
              claims.nonce == nonce,
              !claims.sub.isEmpty
        else { throw VoiceError("ChatGPT のサインインを確認できませんでした。もう一度サインインしてください。") }
        return ChatGPTIdentity(subject: claims.sub, email: claims.emailVerified == true ? claims.email : nil)
    }
}

private struct Header: Decodable {
    let alg: String
    let kid: String
}

private struct Claims: Decodable {
    let iss: String
    let aud: Audience
    let azp: String?
    let exp: Double
    let nonce: String?
    let sub: String
    let email: String?
    let emailVerified: Bool?
}

private struct Audience: Decodable {
    let values: [String]
    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        values = try (try? container.decode([String].self)) ?? [container.decode(String.self)]
    }
}

private struct KeySet: Decodable {
    let keys: [JWK]
}

private struct JWK: Decodable {
    let kid: String?
    let kty: String
    let use: String?
    let alg: String?
    let n: String?
    let e: String?

    var publicKey: SecKey? {
        guard let n = n.flatMap(base64URL), let e = e.flatMap(base64URL) else { return nil }
        let pkcs1 = der(0x30, der(0x02, unsigned(n)) + der(0x02, unsigned(e)))
        let attributes = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPublic] as CFDictionary
        guard let key = SecKeyCreateWithData(Data(pkcs1) as CFData, attributes, nil), SecKeyGetBlockSize(key) >= 256 else { return nil }
        return key
    }
}

private func base64URL(_ text: some StringProtocol) -> Data? {
    let base64 = String(text).replacing("-", with: "+").replacing("_", with: "/")
    return Data(base64Encoded: base64 + String(repeating: "=", count: (4 - base64.count % 4) % 4))
}

private func unsigned(_ bytes: Data) -> [UInt8] {
    let trimmed = Array(bytes.drop(while: { $0 == 0 }))
    return trimmed.first.map { $0 < 0x80 } == true ? trimmed : [0] + trimmed
}

private func der(_ tag: UInt8, _ content: [UInt8]) -> [UInt8] {
    guard content.count >= 0x80 else { return [tag, UInt8(content.count)] + content }
    let length = withUnsafeBytes(of: UInt32(content.count).bigEndian, Array.init).drop(while: { $0 == 0 })
    return [tag, 0x80 | UInt8(length.count)] + length + content
}
