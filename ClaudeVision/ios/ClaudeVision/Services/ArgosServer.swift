import Foundation

/// The HTTP side of the Argos server (the voice goes over ClaudeBridge's WebSocket).
struct ArgosServer {
    let config: ClaudeConfig

    enum Failure: Error { case unreachable, notConfigured, refused(Int) }

    struct Settings: Decodable { var sonaURL: String?; var tasks: Bool? }

    private func request(_ path: String, method: String = "GET", timeout: TimeInterval = 15) -> URLRequest {
        var request = URLRequest(url: config.baseURL.appendingPathComponent(path))
        request.httpMethod = method
        request.timeoutInterval = timeout
        request.setValue("Bearer \(config.trimmedToken)", forHTTPHeaderField: "Authorization")
        return request
    }

    private func send(_ request: URLRequest) async throws -> (Data, Int) {
        guard config.anyHostIsUsable else { throw Failure.unreachable }
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
        } catch {
            throw Failure.unreachable
        }
    }

    func settings() async throws -> Settings {
        let (data, code) = try await send(request("app-config"))
        guard code == 200 else { throw Failure.refused(code) }
        return try JSONDecoder().decode(Settings.self, from: data)
    }

    /// The owner's own 3D model of the glasses, nil when the server has none.
    func model() async throws -> Data? {
        let (data, code) = try await send(request("model", timeout: 60))
        if code == 404 { return nil }
        guard code == 200 else { throw Failure.refused(code) }
        return data
    }

    func upload(_ capture: Capture, photo: Data?) async throws {
        var request = request("capture", method: "POST", timeout: 30)
        let boundary = "Argos-\(UUID().uuidString)"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        var body = Data()
        func add(_ string: String) { body.append(Data(string.utf8)) }
        let fields = [("id", capture.id.uuidString.lowercased()), ("kind", capture.kind.rawValue),
                      ("text", capture.text), ("date", ISO8601DateFormatter().string(from: capture.date))]
        for (name, value) in fields {
            add("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n")
        }
        if let photo {
            add("--\(boundary)\r\nContent-Disposition: form-data; name=\"image\"; filename=\"photo.jpg\"\r\nContent-Type: image/jpeg\r\n\r\n")
            body.append(photo)
            add("\r\n")
        }
        add("--\(boundary)--\r\n")
        request.httpBody = body
        let (_, code) = try await send(request)
        guard code == 200 else { throw Failure.refused(code) }
    }

    // MARK: - API budget

    func usage() async throws -> UsageReport {
        let (data, code) = try await send(request("ai/usage"))
        guard code == 200 else { throw Failure.refused(code) }
        return try JSONDecoder().decode(UsageReport.self, from: data)
    }

    private func post(_ path: String, _ body: [String: Any]) async throws -> Data {
        var request = request(path, method: "POST")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, code) = try await send(request)
        guard code == 200 else { throw Failure.refused(code) }
        return data
    }

    /// Changes some of the server's API settings.
    func updateAI(_ patch: [String: Any]) async throws -> UsageReport {
        try JSONDecoder().decode(UsageReport.self, from: await post("ai/settings", patch))
    }

    /// Hands the key to the server, which keeps it. An empty one removes it. The phone stores nothing.
    func setAPIKey(_ key: String) async throws -> UsageReport {
        try JSONDecoder().decode(UsageReport.self, from: await post("ai/key", ["key": key]))
    }

    /// Requests the phone answered by itself, for the local/cloud figures.
    func reportLocal(_ count: Int) async throws {
        _ = try await post("ai/local", ["count": count])
    }

    /// Returns the address of the session started on claude.ai.
    func startTask(_ text: String) async throws -> String {
        var request = request("task", method: "POST", timeout: 30)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["text": text])
        let (data, code) = try await send(request)
        if code == 501 { throw Failure.notConfigured }
        guard code == 200 else { throw Failure.refused(code) }
        let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        return body?["url"] as? String ?? ""
    }
}
