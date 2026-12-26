import Foundation

private final class RedirectGuard: NSObject, URLSessionTaskDelegate {
    let origin: GatewayOrigin
    init(origin: GatewayOrigin) { self.origin = origin }
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        // Never forward the paired device's bearer credential to a different Origin.
        completionHandler(request.url.map(origin.admits) == true ? request : nil)
    }
}

final class RemoteAPI {
    let origin: GatewayOrigin
    private let token: String?
    private let session: URLSession

    init(origin: GatewayOrigin, token: String? = nil) {
        self.origin = origin; self.token = token
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 35
        configuration.timeoutIntervalForResource = 60
        session = URLSession(configuration: configuration, delegate: RedirectGuard(origin: origin), delegateQueue: nil)
    }

    deinit { session.invalidateAndCancel() }
    func cancel() { session.invalidateAndCancel() }

    func request(_ path: [String], method: String = "GET", query: [String: String] = [:], body: JSONValue? = nil) async throws -> JSONValue {
        var url = origin.rootURL
        for component in path {
            guard !component.isEmpty, component != ".", component != "..", !component.contains("/"), !component.contains("\\") else {
                throw RemoteError(code: "INVALID_PATH", message: "无效的请求路径。")
            }
            url.appendPathComponent(component)
        }
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { throw invalidURL() }
        if !query.isEmpty { components.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) } }
        guard let requestURL = components.url, origin.admits(requestURL) else { throw invalidURL() }
        var request = URLRequest(url: requestURL)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(body)
        }
        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        guard let response = response as? HTTPURLResponse, let finalURL = response.url, origin.admits(finalURL) else { throw invalidURL() }
        guard data.count <= 16 * 1024 * 1024 else { throw RemoteError(code: "RESPONSE_TOO_LARGE", message: "电脑返回的数据过大，请减少历史记录范围。") }
        let decoded = (try? JSONDecoder().decode(JSONValue.self, from: data)) ?? .null
        guard (200...299).contains(response.statusCode) else {
            let message = decoded["error"]["message"].string ?? "电脑连接失败（HTTP \(response.statusCode)）。"
            throw RemoteError(code: decoded["error"]["code"].string ?? "HTTP_\(response.statusCode)", message: message)
        }
        return decoded
    }

    private func invalidURL() -> RemoteError { RemoteError(code: "ORIGIN_REJECTED", message: "已阻止不属于当前电脑的地址或重定向。") }
}
