import Foundation

public struct BangumiAccount: Decodable, Sendable {
    public let id: Int
    public let username: String
    public let nickname: String
    public let avatar: String?

    public init(id: Int, username: String, nickname: String, avatar: String?) {
        self.id = id
        self.username = username
        self.nickname = nickname
        self.avatar = avatar
    }
}

public struct HubAccountStatus: Decodable, Sendable {
    public let paired: Bool
    public let bangumi: BangumiAccount?
    public let binding: String?

    public init(paired: Bool, bangumi: BangumiAccount?, binding: String? = nil) {
        self.paired = paired
        self.bangumi = bangumi
        self.binding = binding
    }
}

public struct AccountCollectionItem: Decodable, Sendable {
    public let subject_id: Int
    public let type: Int
    /// Bangumi's watched-episode count for the subject. Optional so old
    /// snapshots and test payloads keep decoding.
    public let ep_status: Int?
    public let rate: Int?
    public let comment: String?
    public let isPrivate: Bool?
    public let tags: [String]?
    public let updated_at: String?
    public let subject: CatalogSubject

    private enum CodingKeys: String, CodingKey {
        case subject_id, type, ep_status, rate, comment, tags, updated_at, subject
        case isPrivate = "private"
    }
}

public struct AccountCollectionPage: Decodable, Sendable {
    public let total: Int
    public let data: [AccountCollectionItem]
}

public struct HubAccountError: LocalizedError, Sendable {
    public let status: Int
    public let message: String
    public let code: String?
    public var requiresPairing: Bool { status == 401 && (code == nil || code == "HUB_AUTH_REQUIRED") }
    public var errorDescription: String? { message }

    static func response(status: Int, data: Data) -> HubAccountError {
        struct Payload: Decodable { let code: String }
        let code = (try? JSONDecoder().decode(Payload.self, from: data))?.code
        let device401 = status == 401 && (code == nil || code == "HUB_AUTH_REQUIRED")
        let message = code == "BGM_SESSION_EXPIRED"
            ? "Bangumi 登录已失效，请在 Hub 重新登录；电视配对仍然有效。"
            : (code == "ACCOUNT_CHANGED" ? "账号绑定已变化，请刷新账号状态后重试。"
               : (device401 ? "电视尚未配对或登录已失效，请在 Hub 完成连接。" : "账号服务暂时不可用，请在 Hub 检查登录状态后重试。"))
        return HubAccountError(status: status, message: message, code: code)
    }
}
