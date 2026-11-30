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

struct Conversation: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let metadata: ConversationMetadata?
    let annotations: ConversationAnnotations?
    let state: ConversationState?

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

enum ModelTier: String, CaseIterable, Identifiable, Sendable {
    case flashLite = "flash_lite"
    case flash = "flash"
    case pro = "pro"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .flashLite: return "Flash Lite (极速)"
        case .flash: return "Flash (均衡推荐)"
        case .pro: return "Pro (深度推理)"
        }
    }
}

struct TranscriptResponse: Codable, Sendable {
    let conversationId: String
    let messages: [TranscriptMessage]
}

struct TranscriptMessage: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let role: String
    let text: String
    let toolName: String?
    let timestamp: String?

    var isUser: Bool {
        role.lowercased() == "user"
    }
}

struct CreateConversationPayload: Encodable, Sendable {
    let title: String?
    let model: String
    let tags: [String]?
    let prompt: String?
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
