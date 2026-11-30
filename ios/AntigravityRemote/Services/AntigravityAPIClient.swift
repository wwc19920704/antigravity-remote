import Foundation
import Observation

enum APIError: LocalizedError {
    case invalidURL
    case notConfigured
    case unauthorized
    case serverError(String)
    case decodingError(Error)

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "服务器地址格式无效，请输入类似 http://192.168.1.100:8787 的地址。"
        case .notConfigured:
            return "请先在「设置」中配置电脑端 Bridge 服务器地址和访问令牌 (Token)。"
        case .unauthorized:
            return "认证失败 (401)：请检查「设置」中的访问令牌是否正确。"
        case .serverError(let message):
            return message
        case .decodingError(let error):
            return "数据解析失败：\(error.localizedDescription)"
        }
    }
}

@Observable
@MainActor
final class AntigravityAPIClient {
    var serverURL: String {
        didSet { UserDefaults.standard.set(serverURL, forKey: Keys.serverURL) }
    }
    var authToken: String {
        didSet { UserDefaults.standard.set(authToken, forKey: Keys.authToken) }
    }
    var autoRefreshSeconds: Double {
        didSet { UserDefaults.standard.set(autoRefreshSeconds, forKey: Keys.autoRefresh) }
    }

    var conversations: [Conversation] = []
    var projects: [ProjectItem] = []
    var models: [ModelOption] = ModelOption.fallbackModels
    var usage: UsageResponse?
    var isLoading = false
    var lastError: String?
    var healthStatus: HealthResponse?

    private let session: URLSession

    private enum Keys {
        static let serverURL = "ag_remote_server_url"
        static let authToken = "ag_remote_auth_token"
        static let autoRefresh = "ag_remote_auto_refresh"
    }

    init() {
        self.serverURL = UserDefaults.standard.string(forKey: Keys.serverURL) ?? ""
        self.authToken = UserDefaults.standard.string(forKey: Keys.authToken) ?? ""
        let savedRefresh = UserDefaults.standard.double(forKey: Keys.autoRefresh)
        self.autoRefreshSeconds = savedRefresh > 0 ? savedRefresh : 5.0

        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 45
        self.session = URLSession(configuration: config)
    }

    var isConfigured: Bool {
        !normalizedBaseURL.isEmpty && !authToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var normalizedBaseURL: String {
        var trimmed = serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        return trimmed
    }

    private func makeRequest(path: String, method: String = "GET", body: Data? = nil, requiresAuth: Bool = true) throws -> URLRequest {
        guard !normalizedBaseURL.isEmpty else { throw APIError.notConfigured }
        guard let url = URL(string: normalizedBaseURL + path) else { throw APIError.invalidURL }

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if requiresAuth {
            let token = authToken.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !token.isEmpty else { throw APIError.notConfigured }
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = body
        return request
    }

    private func perform<T: Decodable>(_ request: URLRequest, as type: T.Type) async throws -> T {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw APIError.serverError("无效的服务器响应")
        }

        if http.statusCode == 401 {
            throw APIError.unauthorized
        }

        if !(200...299).contains(http.statusCode) {
            if let apiErr = try? JSONDecoder().decode(APIErrorResponse.self, from: data),
               let msg = apiErr.error {
                throw APIError.serverError(msg)
            }
            throw APIError.serverError("服务器返回错误状态码 \(http.statusCode)")
        }

        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw APIError.decodingError(error)
        }
    }

    func checkHealth() async throws -> HealthResponse {
        let req = try makeRequest(path: "/api/health", requiresAuth: false)
        let status = try await perform(req, as: HealthResponse.self)
        self.healthStatus = status
        return status
    }

    func refreshWorkspaceMetadata() async {
        guard isConfigured else { return }
        async let p: Void = fetchProjects()
        async let m: Void = fetchModels()
        _ = await (p, m)
    }

    func fetchProjects() async {
        guard isConfigured else { return }
        do {
            let req = try makeRequest(path: "/api/projects")
            let res = try await perform(req, as: ProjectsResponse.self)
            self.projects = res.projects
        } catch {
            // Keep existing projects if transient error
        }
    }

    func fetchModels() async {
        guard isConfigured else { return }
        do {
            let req = try makeRequest(path: "/api/models")
            let res = try await perform(req, as: ModelsResponse.self)
            if !res.models.isEmpty {
                self.models = res.models
            }
        } catch {
            // Keep fallback models
        }
    }

    func fetchUsage() async throws -> UsageResponse {
        let req = try makeRequest(path: "/api/usage")
        let res = try await perform(req, as: UsageResponse.self)
        self.usage = res
        return res
    }

    func fetchConversations(includeArchived: Bool = false) async {
        guard isConfigured else {
            lastError = APIError.notConfigured.localizedDescription
            return
        }
        isLoading = true
        lastError = nil
        defer { isLoading = false }

        do {
            async let convTask = perform(
                try makeRequest(path: "/api/conversations?pageSize=80&includeArchived=\(includeArchived)"),
                as: ListConversationsResponse.self
            )
            async let projTask: Void = fetchProjects()
            async let modTask: Void = fetchModels()

            let res = try await convTask
            _ = await (projTask, modTask)

            let items = res.conversations ?? []
            self.conversations = items.sorted { lhs, rhs in
                if lhs.isPinned != rhs.isPinned { return lhs.isPinned }
                return (lhs.state?.updateTime ?? "") > (rhs.state?.updateTime ?? "")
            }
        } catch {
            self.lastError = error.localizedDescription
        }
    }

    func getConversation(id: String) async throws -> Conversation {
        let req = try makeRequest(path: "/api/conversations/\(id)")
        return try await perform(req, as: Conversation.self)
    }

    func createConversation(
        title: String?,
        modelId: String,
        effort: ReasoningEffort?,
        projectId: String?,
        tags: [String],
        prompt: String?
    ) async throws -> Conversation {
        let payload = CreateConversationPayload(
            title: title?.isEmpty == true ? nil : title,
            model: modelId,
            effort: effort?.rawValue,
            projectId: projectId?.isEmpty == true ? nil : projectId,
            tags: tags.isEmpty ? nil : tags,
            prompt: prompt?.isEmpty == true ? nil : prompt
        )
        let body = try JSONEncoder().encode(payload)
        let req = try makeRequest(path: "/api/conversations", method: "POST", body: body)
        let res = try await perform(req, as: CreateConversationResponse.self)
        await fetchConversations()
        return res.conversation
    }

    func sendMessageInConversation(
        conversationId: String,
        prompt: String,
        modelId: String,
        effort: ReasoningEffort?,
        projectId: String?
    ) async throws -> Conversation {
        let payload = SendMessagePayload(
            prompt: prompt,
            model: modelId,
            effort: effort?.rawValue,
            projectId: projectId?.isEmpty == true ? nil : projectId
        )
        let body = try JSONEncoder().encode(payload)
        let req = try makeRequest(path: "/api/conversations/\(conversationId)/messages", method: "POST", body: body)
        let res = try await perform(req, as: CreateConversationResponse.self)
        await fetchConversations()
        return res.conversation
    }

    func updateConversation(id: String, payload: UpdateConversationPayload) async throws -> Conversation {
        let body = try JSONEncoder().encode(payload)
        let req = try makeRequest(path: "/api/conversations/\(id)", method: "PATCH", body: body)
        let updated = try await perform(req, as: Conversation.self)
        if let idx = conversations.firstIndex(where: { $0.id == id }) {
            conversations[idx] = updated
        }
        return updated
    }

    func deleteConversation(id: String) async throws {
        let req = try makeRequest(path: "/api/conversations/\(id)", method: "DELETE")
        _ = try await session.data(for: req)
        conversations.removeAll { $0.id == id }
    }

    func fetchTranscript(conversationId: String, limit: Int = 120) async throws -> TranscriptResponse {
        let req = try makeRequest(path: "/api/conversations/\(conversationId)/transcript?limit=\(limit)")
        return try await perform(req, as: TranscriptResponse.self)
    }
}
