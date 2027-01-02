import Foundation
import Security
import Testing
@testable import VoiceCore

private struct Signer {
    let key: SecKey
    let jwk: [String: String]

    init(kid: String = "k1") throws {
        key = try #require(SecKeyCreateRandomKey([kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits: 2048] as CFDictionary, nil))
        let publicKey = try #require(SecKeyCopyPublicKey(key))
        let der = try #require(SecKeyCopyExternalRepresentation(publicKey, nil)) as Data
        try #require(der.prefix(9) == Data([0x30, 0x82, 0x01, 0x0a, 0x02, 0x82, 0x01, 0x01, 0x00]) && der.count == 270)
        jwk = ["kty": "RSA", "kid": kid, "use": "sig", "alg": "RS256", "n": base64URL(der.subdata(in: 9..<265)), "e": base64URL(der.suffix(3))]
    }

    func token(_ claims: [String: Any], header: [String: Any] = ["alg": "RS256", "kid": "k1"]) throws -> String {
        let input = try base64URL(JSONSerialization.data(withJSONObject: header)) + "." + base64URL(JSONSerialization.data(withJSONObject: claims))
        let signature = try #require(SecKeyCreateSignature(key, .rsaSignatureMessagePKCS1v15SHA256, Data(input.utf8) as CFData, nil)) as Data
        return input + "." + base64URL(signature)
    }
}

private func base64URL(_ data: Data) -> String {
    data.base64EncodedString().replacing("+", with: "-").replacing("/", with: "_").replacing("=", with: "")
}

private func jwks(_ keys: [String: String]...) throws -> Data {
    try JSONSerialization.data(withJSONObject: ["keys": keys])
}

private var valid: [String: Any] { [
    "iss": "https://auth.openai.com", "aud": "app", "sub": "user-1", "nonce": "n1",
    "exp": Date().timeIntervalSince1970 + 600, "email": "a@example.com", "email_verified": true
] }

private func merged(_ changes: [String: Any?]) -> [String: Any] {
    changes.reduce(into: valid) { $0[$1.key] = $1.value }
}

@Test func acceptsSignedTokenForThisApp() throws {
    let signer = try Signer(), other = try Signer(kid: "k0")
    let keys = try jwks(other.jwk, signer.jwk)
    let identity = try ChatGPTIdentity.verify(signer.token(valid), jwks: keys, clientID: "app", nonce: "n1")
    #expect(identity.subject == "user-1")
    #expect(identity.email == "a@example.com")
    for claims in [merged(["aud": ["app"]]), merged(["aud": ["app", "other"], "azp": "app"]), merged(["azp": "app"])] {
        #expect(try ChatGPTIdentity.verify(signer.token(claims), jwks: keys, clientID: "app", nonce: "n1").subject == "user-1")
    }
    for claims in [merged(["email_verified": false]), merged(["email_verified": nil])] {
        #expect(try ChatGPTIdentity.verify(signer.token(claims), jwks: keys, clientID: "app", nonce: "n1").email == nil)
    }
}

@Test func rejectsClaimsForAnotherIssuerAppOrSession() throws {
    let signer = try Signer()
    let keys = try jwks(signer.jwk)
    let invalid: [[String: Any?]] = [
        ["iss": "https://auth.openai.com/"], ["iss": nil], ["aud": "other"], ["aud": ["other"]], ["aud": nil],
        ["aud": ["app", "other"]], ["azp": "other"], ["exp": Date().timeIntervalSince1970 - 1], ["exp": nil],
        ["exp": "never"], ["nonce": "n2"], ["nonce": nil], ["sub": ""], ["sub": nil]
    ]
    for changes in invalid {
        let token = try signer.token(merged(changes))
        #expect(throws: VoiceError.self, "\(changes)") { try ChatGPTIdentity.verify(token, jwks: keys, clientID: "app", nonce: "n1") }
    }
    let token = try signer.token(valid)
    #expect(throws: VoiceError.self) { try ChatGPTIdentity.verify(token, jwks: keys, clientID: "other", nonce: "n1") }
}

@Test func rejectsTokensWithoutTrustedSignature() throws {
    let signer = try Signer(), impostor = try Signer()
    let keys = try jwks(signer.jwk)
    let good = try signer.token(valid).split(separator: ".").map(String.init)
    let forged = try signer.token(merged(["sub": "user-2"])).split(separator: ".").map(String.init)
    var tokens = [
        [good[0], forged[1], good[2]].joined(separator: "."),
        [good[0], good[1]].joined(separator: "."),
        [good[0], good[1], ""].joined(separator: "."),
        try impostor.token(valid),
        try signer.token(valid, header: ["alg": "RS256", "kid": "k2"]),
        try signer.token(valid, header: ["alg": "RS256"]),
        try signer.token(valid, header: ["alg": "HS256", "kid": "k1"]),
        try signer.token(valid, header: ["alg": "none", "kid": "k1"])
    ]
    tokens.append(tokens[0] + ".")
    for token in tokens {
        #expect(throws: VoiceError.self, "\(token)") { try ChatGPTIdentity.verify(token, jwks: keys, clientID: "app", nonce: "n1") }
    }
    var encryptionKey = signer.jwk
    encryptionKey["use"] = "enc"
    var badKeySets = [try jwks(), Data("not json".utf8), try jwks(encryptionKey)]
    badKeySets.append(try jwks(signer.jwk.merging(["kty": "EC"]) { $1 }))
    let token = try signer.token(valid)
    for keySet in badKeySets {
        #expect(throws: VoiceError.self) { try ChatGPTIdentity.verify(token, jwks: keySet, clientID: "app", nonce: "n1") }
    }
}
