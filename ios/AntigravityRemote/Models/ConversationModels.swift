import Foundation

struct HealthResponse: Codable, Sendable {
    let ok: Bool
    let service: String?
    let version: String?
    let hostname: String?
    let platform: String?
    let lsConfigured: Bool?
    let timestamp: String?
}

struct ListConversationsResponse: Codable, Sendable {
    let conversations: [Conversation]?
    let nextPageToken: String?
}

struct CreateConversationResponse: Codable, Sendable {
    let conversation: Conversation
}

struct ProjectsResponse: Codable, Sendable {
    let projects: [ProjectItem]
}

struct ProjectItem: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let conversationCount: Int?
    let lastUpdateTime: String?
}

struct ModelsResponse: Codable, Sendable {
    let models: [ModelOption]
}

struct ModelOption: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let supportsEffort: Bool
    let efforts: [String]?
    let defaultEffort: String?

    static let fallbackModels: [ModelOption] = [
        ModelOption(id: "gemini-4-carbon", name: "Gemini 4 Carbon", supportsEffort: true, efforts: ["low", "medium", "high"], defaultEffort: "low"),
        ModelOption(id: "gemini-4-neon", name: "Gemini 4 Neon", supportsEffort: true, efforts: ["low", "medium", "high"], defaultEffort: "low"),
        ModelOption(id: "claude-opus-5-5", name: "Claude Opus 5.5", supportsEffort: true, efforts: ["low", "medium", "high"], defaultEffort: "low"),
        ModelOption(id: "flash", name: "Gemini Flash (均衡)", supportsEffort: false, efforts: [], defaultEffort: nil),
        ModelOption(id: "pro", name: "Gemini Pro (深度)", supportsEffort: false, efforts: [], defaultEffort: nil),
        ModelOption(id: "flash_lite", name: "Gemini Flash Lite (极速)", supportsEffort: false, efforts: [], defaultEffort: nil)
    ]
}

enum ReasoningEffort: String, CaseIterable, Identifiable, Sendable {
    case low = "low"
    case medium = "medium"
    case high = "high"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .low: return "Low (低)"
        case .medium: return "Medium (中)"
        case .high: return "High (高)"
        }
    }

    var shortLabel: String {
        switch self {
        case .low: return "Low"
        case .medium: return "Med"
        case .high: return "High"
        }
    }
}

struct Conversation: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let metadata: ConversationMetadata?
    let annotations: ConversationAnnotations?
    let state: ConversationState?
    let projectName: String?

    var projectId: String {
        metadata?.projectId ?? ""
    }

    var resolvedProjectName: String {
        if let name = projectName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            return name
        }
        if !projectId.isEmpty {
            return "项目 \(projectId.prefix(6))"
        }
        return "未分组"
    }

    var displayTitle: String {
        if let title = annotations?.title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
            return title
        }
        if let summary = state?.summary?.trimmingCharacters(in: .whitespacesAndNewlines), !summary.isEmpty {
            return summary
        }
        return "未命名对话 (\(id.prefix(8)))"
    }

    var isPinned: Bool { annotations?.pinned ?? false }
    var isStarred: Bool { annotations?.starred ?? false }
    var isArchived: Bool { annotations?.archived ?? false }

    var runStateEnum: RunState {
        RunState(rawValue: state?.runState ?? "") ?? .idle
    }

    var formattedUpdateTime: String {
        guard let raw = state?.updateTime ?? metadata?.createTime else { return "" }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let date = iso.date(from: raw) ?? ISO8601DateFormatter().date(from: raw)
        guard let date else { return raw }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter.localizedString(for: date, relativeTo: .now)
    }
}

struct ConversationMetadata: Codable, Hashable, Sendable {
    let createTime: String?
    let projectId: String?
    let environmentId: String?
    let parentConversationId: String?
    let rootConversationId: String?
    let tags: [String]?
}

struct ConversationAnnotations: Codable, Hashable, Sendable {
    let title: String?
    let tags: [String]?
    let archived: Bool?
    let pinned: Bool?
    let starred: Bool?
    let conversationGroupId: String?
}

struct ConversationState: Codable, Hashable, Sendable {
    let summary: String?
    let runState: String?
    let updateTime: String?
}

enum RunState: String, Sendable {
    case idle = "RUN_STATE_IDLE"
    case running = "RUN_STATE_RUNNING"
    case cancelling = "RUN_STATE_CANCELLING"

    var label: String {
        switch self {
        case .idle: return "空闲"
        case .running: return "运行中"
        case .cancelling: return "取消中"
        }
    }

    var systemImage: String {
        switch self {
        case .idle: return "checkmark.circle.fill"
        case .running: return "bolt.circle.fill"
        case .cancelling: return "stop.circle.fill"
        }
    }
}

struct TranscriptResponse: Codable, Sendable {
    let conversationId: String
    let messages: [TranscriptMessage]
    let lastModel: String?
}

struct TranscriptImage: Codable, Identifiable, Hashable, Sendable {
    var id: String { url }
    let url: String
    let caption: String?
    let isExternal: Bool?
}

struct TranscriptMessage: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let role: String
    let text: String
    let images: [TranscriptImage]?
    let model: String?
    let toolNames: [String]?
    let timestamp: String?

    var isUser: Bool {
        role.lowercased() == "user"
    }
}

struct PushEventItem: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let seq: Int
    let type: String
    let conversationId: String
    let projectName: String?
    let title: String
    let body: String
    let timestamp: String?
}

struct SSEHelloPayload: Codable, Sendable {
    let latestSeq: Int
}

struct NotificationsPollResponse: Codable, Sendable {
    let latestSeq: Int
    let events: [PushEventItem]
}

struct PushConfigPayload: Codable, Sendable {
    var enabled: Bool
    var webhookUrl: String
    var notifyOnAssistantMessage: Bool
    var notifyOnTaskComplete: Bool
}

struct PushTestResponse: Codable, Sendable {
    let ok: Bool
    let sseClients: Int?
    let externalConfigured: Bool?
    let externalDelivered: Bool?
    let externalProvider: String?
    let externalError: String?
}

struct UsageResponse: Codable, Sendable {
    let generatedAt: String?
    let today: UsageBucket
    let sevenDays: UsageBucket
    let allTime: UsageBucket
    let byModel: [ModelUsageItem]
    let byProject: [ProjectUsageItem]
}

struct UsageBucket: Codable, Hashable, Sendable {
    let inputTokens: Int
    let cacheReadTokens: Int
    let outputTokens: Int
    let totalTokens: Int
    let turns: Int

    var cacheHitRatio: Double {
        let denom = inputTokens + cacheReadTokens
        guard denom > 0 else { return 0 }
        return Double(cacheReadTokens) / Double(denom)
    }
}

struct ModelUsageItem: Codable, Identifiable, Hashable, Sendable {
    var id: String { model }
    let model: String
    let displayName: String
    let inputTokens: Int
    let cacheReadTokens: Int
    let outputTokens: Int
    let totalTokens: Int
    let turns: Int
}

struct ProjectUsageItem: Codable, Identifiable, Hashable, Sendable {
    var id: String { projectId }
    let projectId: String
    let projectName: String
    let inputTokens: Int
    let cacheReadTokens: Int
    let outputTokens: Int
    let totalTokens: Int
    let turns: Int
}

struct CreateConversationPayload: Encodable, Sendable {
    let title: String?
    let model: String
    let effort: String?
    let projectId: String?
    let tags: [String]?
    let prompt: String?
}

struct SendMessagePayload: Encodable, Sendable {
    let prompt: String
    let model: String
    let effort: String?
    let projectId: String?
}

struct UpdateConversationPayload: Encodable, Sendable {
    var title: String?
    var archived: Bool?
    var pinned: Bool?
    var starred: Bool?
}

struct APIErrorResponse: Codable, Sendable {
    let error: String?
}
