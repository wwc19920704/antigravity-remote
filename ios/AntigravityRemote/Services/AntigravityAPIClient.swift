import Foundation
import Observation
import UIKit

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
        didSet {
            UserDefaults.standard.set(serverURL, forKey: Keys.serverURL)
            restartEventStream()
        }
    }
    var authToken: String {
        didSet {
            UserDefaults.standard.set(authToken, forKey: Keys.authToken)
            restartEventStream()
        }
    }
    var autoRefreshSeconds: Double {
        didSet { UserDefaults.standard.set(autoRefreshSeconds, forKey: Keys.autoRefresh) }
    }
    var localNotificationsEnabled: Bool {
        didSet { UserDefaults.standard.set(localNotificationsEnabled, forKey: Keys.localPushEnabled) }
    }

    var conversations: [Conversation] = []
    var projects: [ProjectItem] = []
    var models: [ModelOption] = ModelOption.fallbackModels
    var usage: UsageResponse?
    var isLoading = false
    var lastError: String?
    var healthStatus: HealthResponse?

    var activeViewingConversationId: String?
    var pendingDeepLinkConversationId: String?
    var lastPushEvent: PushEventItem?
    var pushSignalCounter: Int = 0
    var isSSEConnected: Bool = false

    private let session: URLSession
    private let streamSession: URLSession
    private let imageCache = NSCache<NSString, UIImage>()
    private var sseTask: Task<Void, Never>?
    private var lastSeenEventSeq: Int = -1
    private var deliveredEventIds = Set<String>()
    private var backgroundTaskId: UIBackgroundTaskIdentifier = .invalid

    private enum Keys {
        static let serverURL = "ag_remote_server_url"
        static let authToken = "ag_remote_auth_token"
        static let autoRefresh = "ag_remote_auto_refresh"
        static let localPushEnabled = "ag_remote_local_push_enabled"
    }

    init() {
        self.serverURL = UserDefaults.standard.string(forKey: Keys.serverURL) ?? ""
        self.authToken = UserDefaults.standard.string(forKey: Keys.authToken) ?? ""
        let savedRefresh = UserDefaults.standard.double(forKey: Keys.autoRefresh)
        self.autoRefreshSeconds = savedRefresh > 0 ? savedRefresh : 5.0
        if UserDefaults.standard.object(forKey: Keys.localPushEnabled) == nil {
            self.localNotificationsEnabled = true
        } else {
            self.localNotificationsEnabled = UserDefaults.standard.bool(forKey: Keys.localPushEnabled)
        }

        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 25
        config.timeoutIntervalForResource = 60
        self.session = URLSession(configuration: config)

        let streamConfig = URLSessionConfiguration.default
        streamConfig.timeoutIntervalForRequest = 300
        streamConfig.timeoutIntervalForResource = 86400
        self.streamSession = URLSession(configuration: streamConfig)

        imageCache.countLimit = 120

        NotificationManager.shared.onSelectConversation = { [weak self] convId in
            self?.pendingDeepLinkConversationId = convId
        }

        setupLifecycleObservers()
        if isConfigured {
            restartEventStream()
        }
    }

    var isConfigured: Bool {
        !normalizedBaseURL.isEmpty && !authToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var normalizedBaseURL: String {
        var trimmed = serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        return trimmed
    }

    private func setupLifecycleObservers() {
        NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.endBackgroundKeepAlive()
                if self.isConfigured {
                    await self.catchUpMissedNotifications()
                    if self.sseTask == nil || !self.isSSEConnected {
                        self.restartEventStream()
                    }
                }
            }
        }

        NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.beginBackgroundKeepAlive()
            }
        }
    }

    private func beginBackgroundKeepAlive() {
        guard backgroundTaskId == .invalid else { return }
        backgroundTaskId = UIApplication.shared.beginBackgroundTask(withName: "AntigravitySSEGraceWindow") { [weak self] in
            Task { @MainActor in
                self?.endBackgroundKeepAlive()
            }
        }
    }

    private func endBackgroundKeepAlive() {
        guard backgroundTaskId != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTaskId)
        backgroundTaskId = .invalid
    }

    // MARK: - Real-Time SSE Push Stream & Catch-Up Polling

    func restartEventStream() {
        sseTask?.cancel()
        sseTask = nil
        isSSEConnected = false
        guard isConfigured else { return }

        sseTask = Task { [weak self] in
            guard let self else { return }
            if self.localNotificationsEnabled {
                _ = await NotificationManager.shared.requestPermissionIfNeeded()
            }
            while !Task.isCancelled {
                guard self.isConfigured else { break }
                do {
                    let req = try self.makeRequest(path: "/api/events")
                    let (bytes, response) = try await self.streamSession.bytes(for: req)
                    if let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) {
                        self.isSSEConnected = true
                        await self.catchUpMissedNotifications()

                        for try await line in bytes.lines {
                            if Task.isCancelled { break }
                            guard line.hasPrefix("data:") else { continue }
                            let jsonStr = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                            guard let data = jsonStr.data(using: .utf8) else { continue }

                            if let evt = try? JSONDecoder().decode(PushEventItem.self, from: data) {
                                await self.handleIncomingPushEvent(evt)
                            } else if let hello = try? JSONDecoder().decode(SSEHelloPayload.self, from: data) {
                                if self.lastSeenEventSeq < 0 {
                                    self.lastSeenEventSeq = hello.latestSeq
                                }
                            }
                        }
                    }
                } catch {
                    self.isSSEConnected = false
                }

                if Task.isCancelled { break }
                self.isSSEConnected = false
                try? await Task.sleep(for: .seconds(4))
                await self.catchUpMissedNotifications()
            }
        }
    }

    func catchUpMissedNotifications() async {
        guard isConfigured else { return }
        do {
            let queryPath = lastSeenEventSeq >= 0
                ? "/api/notifications?afterSeq=\(lastSeenEventSeq)"
                : "/api/notifications"
            let req = try makeRequest(path: queryPath)
            let res = try await perform(req, as: NotificationsPollResponse.self)
            if lastSeenEventSeq < 0 {
                lastSeenEventSeq = res.latestSeq
                return
            }
            for evt in res.events {
                await handleIncomingPushEvent(evt)
            }
            if res.latestSeq > lastSeenEventSeq {
                lastSeenEventSeq = res.latestSeq
            }
        } catch {
            // Ignore transient catch-up error
        }
    }

    private func handleIncomingPushEvent(_ evt: PushEventItem) async {
        if evt.seq > lastSeenEventSeq {
            lastSeenEventSeq = evt.seq
        }
        guard !deliveredEventIds.contains(evt.id) else { return }
        deliveredEventIds.insert(evt.id)
        if deliveredEventIds.count > 200 {
            deliveredEventIds.removeAll()
            deliveredEventIds.insert(evt.id)
        }

        lastPushEvent = evt
        pushSignalCounter += 1

        let appActive = UIApplication.shared.applicationState == .active
        let viewingSameConv = appActive && !evt.conversationId.isEmpty && activeViewingConversationId == evt.conversationId

        if localNotificationsEnabled && (!viewingSameConv || evt.type == "test") {
            NotificationManager.shared.schedulePushBanner(for: evt)
        }

        await fetchConversations()
    }

    // MARK: - Authenticated Image Loading & Caching

    func loadImage(from rawPathOrURL: String) async throws -> UIImage {
        let cacheKey = NSString(string: rawPathOrURL)
        if let cached = imageCache.object(forKey: cacheKey) {
            return cached
        }

        let request: URLRequest
        if rawPathOrURL.lowercased().hasPrefix("http://") || rawPathOrURL.lowercased().hasPrefix("https://") {
            guard let url = URL(string: rawPathOrURL) else { throw APIError.invalidURL }
            request = URLRequest(url: url)
        } else {
            request = try makeRequest(path: rawPathOrURL)
        }

        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw APIError.serverError("图片加载失败 (\(http.statusCode))")
        }
        guard let image = UIImage(data: data) else {
            throw APIError.serverError("无法解码图片数据")
        }
        imageCache.setObject(image, forKey: cacheKey)
        return image
    }

    // MARK: - Core HTTP Request Helpers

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

    // MARK: - REST Endpoints

    func checkHealth() async throws -> HealthResponse {
        let req = try makeRequest(path: "/api/health", requiresAuth: false)
        let status = try await perform(req, as: HealthResponse.self)
        self.healthStatus = status
        return status
    }

    func fetchPushConfig() async throws -> PushConfigPayload {
        let req = try makeRequest(path: "/api/push-config")
        return try await perform(req, as: PushConfigPayload.self)
    }

    func savePushConfig(_ config: PushConfigPayload) async throws -> PushConfigPayload {
        let body = try JSONEncoder().encode(config)
        let req = try makeRequest(path: "/api/push-config", method: "POST", body: body)
        return try await perform(req, as: PushConfigPayload.self)
    }

    func sendTestPush(_ config: PushConfigPayload) async throws -> PushTestResponse {
        let body = try JSONEncoder().encode(config)
        let req = try makeRequest(path: "/api/push-test", method: "POST", body: body)
        return try await perform(req, as: PushTestResponse.self)
    }

    func refreshWorkspaceMetadata() async {
        guard isConfigured else { return }
        await fetchProjects()
        await fetchModels()
    }

    func fetchProjects() async {
        guard isConfigured else { return }
        do {
            let req = try makeRequest(path: "/api/projects")
            let res = try await perform(req, as: ProjectsResponse.self)
            self.projects = res.projects
        } catch {}
    }

    func fetchModels() async {
        guard isConfigured else { return }
        do {
            let req = try makeRequest(path: "/api/models")
            let res = try await perform(req, as: ModelsResponse.self)
            if !res.models.isEmpty {
                self.models = res.models
            }
        } catch {}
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
            let req = try makeRequest(path: "/api/conversations?pageSize=80&includeArchived=\(includeArchived)")
            let res = try await perform(req, as: ListConversationsResponse.self)
            await fetchProjects()
            await fetchModels()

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
