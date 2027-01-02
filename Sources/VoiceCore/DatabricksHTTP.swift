import Foundation

enum DatabricksHTTP {
    static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = 25
        return URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
    }()

    static func post(workspace: Workspace, body: Data, token: (String?) async throws -> String,
                     allowServiceImprovement: Bool = false,
                     recordingTags: DatabricksProvider.RecordingTags? = nil,
                     session: URLSession = DatabricksHTTP.session,
                     beforeSend: () async throws -> Void = {}) async throws -> (data: Data, requestID: String?) {
        let (host, id) = try Workspace.destination(workspace.host)
        let origin = "https://" + host
        guard let url = URL(string: origin + "/ai-gateway/mlflow/v1/responses") else {
            throw VoiceError("接続先が変更されました。プロファイルを再読み込みして確認してください。")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(id, forHTTPHeaderField: "X-Databricks-Workspace-Id")
        request.setValue("Univo", forHTTPHeaderField: "User-Agent")
        var tags = ["app": "univo", "service_improvement_opt_out": String(!allowServiceImprovement)]
        tags["mode"] = recordingTags?.mode
        tags["source_language"] = recordingTags?.sourceLanguage
        tags["target_language"] = recordingTags?.targetLanguage
        if allowServiceImprovement, let name = recordingTags?.targetApp, !name.isEmpty, name.utf8.count <= 128,
           name.rangeOfCharacter(from: .controlCharacters) == nil {
            tags["target_app"] = name
        }
        let json = String(decoding: try JSONEncoder().encode(tags), as: UTF8.self)
        let header = json.utf16.map { unit in
            unit < 127 ? String(UnicodeScalar(UInt8(unit))) : String(format: "\\u%04X", unit)
        }.joined()
        request.setValue(header, forHTTPHeaderField: "Databricks-Ai-Gateway-Request-Tags")

        var rejected: String?
        while true {
            let bearer = try await cancellable { try await token(rejected) }
            request.setValue("Bearer " + bearer, forHTTPHeaderField: "Authorization")
            try await beforeSend()
            let (data, response) = try await cancellable { try await session.data(for: request) }
            guard let http = response as? HTTPURLResponse else { throw VoiceError("Databricks に接続できません。") }
            if http.statusCode == 401 {
                await DatabricksTokenCache.shared.reject(bearer, for: workspace)
                if rejected == nil {
                    rejected = bearer
                    continue
                }
            }
            try check(http)
            let requestID = http.value(forHTTPHeaderField: "x-request-id")?.trimmingCharacters(in: .whitespacesAndNewlines)
            return (data, requestID?.isEmpty == false ? requestID : nil)
        }
    }

    private static func cancellable<T>(_ work: () async throws -> T) async throws -> T {
        try Task.checkCancellation()
        do {
            let value = try await work()
            try Task.checkCancellation()
            return value
        } catch let error as URLError {
            try Task.checkCancellation()
            switch error.code {
            case .cancelled: throw CancellationError()
            case .timedOut: throw VoiceError("Databricks の応答がタイムアウトしました。処理が完了したか確認できません。")
            case .networkConnectionLost: throw VoiceError("通信が途切れました。Databricks で処理が完了したか確認できません。")
            case .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff:
                throw VoiceError("ネットワークに接続できません。接続を確認してください。")
            default: throw VoiceError("Databricks に接続できません。ワークスペースとネットワークを確認してください。")
            }
        } catch {
            try Task.checkCancellation()
            throw error
        }
    }

    private static func check(_ response: HTTPURLResponse) throws {
        switch response.statusCode {
        case 200..<300: return
        case 400: throw VoiceError("Databricks がリクエストを受け付けませんでした。モデルと effort を確認してください。")
        case 401: throw VoiceError("Databricks の認証に失敗しました。設定画面からログインし直してください。")
        case 403: throw VoiceError("このモデルを利用する権限がありません。ワークスペースの権限を確認してください。")
        case 404: throw VoiceError("モデルが見つかりません。モデル名とワークスペースを確認してください。")
        case 429:
            let wait = response.value(forHTTPHeaderField: "Retry-After").flatMap { UInt($0.trimmingCharacters(in: .whitespaces)) }
            throw VoiceError("Databricks の利用上限に達しました。" + (wait.map { "\($0) 秒後にお試しください。" } ?? "時間をおいてお試しください。"))
        case 500..<600: throw VoiceError("Databricks が一時的に利用できません。時間をおいてお試しください。")
        default: throw VoiceError("Databricks から予期しない応答 (HTTP \(response.statusCode)) が返されました。")
        }
    }
}
