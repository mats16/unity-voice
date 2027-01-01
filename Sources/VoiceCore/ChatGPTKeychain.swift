import Foundation
import Security

struct ChatGPTKeychain: Sendable {
    let clientID: String

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "local.unity-voice.mac.chatgpt",
         kSecAttrAccount as String: clientID,
         kSecAttrSynchronizable as String: false]
    }

    func read() throws -> ChatGPTSession.Credentials? {
        var search = query
        search[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(search as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        try check(status)
        guard let data = result as? Data,
              let login = try? JSONDecoder().decode(ChatGPTSession.Credentials.self, from: data),
              login.clientID == clientID else { throw ChatGPTError.signIn }
        return login
    }

    func save(_ login: ChatGPTSession.Credentials, initial: Bool) throws {
        guard login.clientID == clientID else { throw ChatGPTError.signIn }
        let data = try JSONEncoder().encode(login)
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData: data] as CFDictionary)
        if status == errSecItemNotFound && initial {
            var item = query
            item[kSecAttrLabel as String] = "Unity Voice (ChatGPT)"
            item[kSecValueData as String] = data
            try check(SecItemAdd(item as CFDictionary, nil))
        } else {
            try check(status)
        }
    }

    func remove() throws {
        let status = SecItemDelete(query as CFDictionary)
        if status != errSecItemNotFound { try check(status) }
    }

    private func check(_ status: OSStatus) throws {
        guard status == errSecSuccess else {
            throw VoiceError("キーチェーンにアクセスできません。Unity Voice のアクセスを許可して再試行してください（\(status)）。")
        }
    }
}
