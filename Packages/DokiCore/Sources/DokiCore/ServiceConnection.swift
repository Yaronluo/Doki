import Foundation

/// Result of the explicit, read-only "check connection" action.
///
/// The result deliberately keeps four different facts apart: a saved
/// credential, a request that reached the service, a request that the service
/// rejected, and a request that succeeded but returned no data. "No data" is
/// not an authentication failure, and a transport failure never means the
/// stored credential is invalid.
public struct ServiceCheckResult: Equatable, Sendable {
    public enum Category: String, Equatable, Sendable {
        case passed
        case network
        case timeout
        case auth
        case quota
        case empty
        case unsupported
        case unknown

        public var title: String {
            switch self {
            case .passed: "连接正常"
            case .network: "网络失败"
            case .timeout: "请求超时"
            case .auth: "鉴权失败"
            case .quota: "额度受限"
            case .empty: "没有返回内容"
            case .unsupported: "请求不被支持"
            case .unknown: "连接失败"
            }
        }

        /// The status row is a failure row unless the check really succeeded
        /// with data. `.empty` reached the service but proves nothing about a
        /// whole episode's danmaku, so it stays a non-success state.
        public var isSuccess: Bool { self == .passed }
    }

    public let category: Category
    public let detail: String
    public let checkedAt: Date

    public init(category: Category, detail: String, checkedAt: Date = .now) {
        self.category = category
        self.detail = detail
        self.checkedAt = checkedAt
    }

    public var isSuccess: Bool { category.isSuccess }

    public static func passed(_ detail: String, at date: Date = .now) -> ServiceCheckResult {
        .init(category: .passed, detail: detail, checkedAt: date)
    }

    public static func empty(_ detail: String = "服务可访问，但检索没有返回内容。", at date: Date = .now) -> ServiceCheckResult {
        .init(category: .empty, detail: detail, checkedAt: date)
    }

    public static func timedOut(seconds: TimeInterval, at date: Date = .now) -> ServiceCheckResult {
        .init(
            category: .timeout,
            detail: "连接检查超过 \(Int(seconds.rounded())) 秒未完成，已停止等待。",
            checkedAt: date
        )
    }

    /// Map a thrown error onto a stable category. Credentials are never part of
    /// the message; only the shape of the failure is kept.
    public static func failure(_ error: any Error, at date: Date = .now) -> ServiceCheckResult {
        if let service = error as? DirectServiceError {
            switch service.status {
            case 401, 403:
                return .init(category: .auth,
                             detail: service.message.isEmpty ? "服务拒绝了这组凭据。" : service.message,
                             checkedAt: date)
            case 429:
                return .init(category: .quota, detail: "服务额度受限，请稍后再检查。", checkedAt: date)
            default: break
            }
            switch service.kind {
            case .network, .dns, .redirect, .policy:
                return .init(category: .network, detail: service.message, checkedAt: date)
            case .timeout:
                return .init(category: .timeout, detail: service.message, checkedAt: date)
            case .format, .unsupported:
                return .init(category: .unsupported, detail: service.message, checkedAt: date)
            case .http:
                return .init(category: .unknown,
                             detail: service.message.isEmpty ? "服务返回了无法处理的响应。" : service.message,
                             checkedAt: date)
            }
        }
        if let urlError = error as? URLError {
            switch urlError.code {
            case .timedOut:
                return .init(category: .timeout, detail: "服务响应超时，请稍后重试。", checkedAt: date)
            case .notConnectedToInternet, .networkConnectionLost, .cannotFindHost,
                 .cannotConnectToHost, .dnsLookupFailed, .secureConnectionFailed:
                return .init(category: .network, detail: "无法连接到服务，请检查网络连接后重试。", checkedAt: date)
            default:
                return .init(category: .network, detail: "网络请求失败，请稍后重试。", checkedAt: date)
            }
        }
        return .init(
            category: .unknown,
            detail: (error as? any LocalizedError)?.errorDescription ?? "连接检查未能完成。",
            checkedAt: date
        )
    }
}

/// Presentation text for a service's configuration. "Saved" is a statement
/// about this device's keychain, and "builtIn" denotes build-time embedded
/// relay service; neither claims the remote service is healthy.
public enum ServiceConfigurationState: Equatable, Sendable {
    case notConfigured
    case builtIn
    case saved

    public var isConfigured: Bool { self != .notConfigured }

    public var title: String {
        switch self {
        case .notConfigured: "未配置"
        case .builtIn: "已内置服务"
        case .saved: "凭据已保存"
        }
    }
}
