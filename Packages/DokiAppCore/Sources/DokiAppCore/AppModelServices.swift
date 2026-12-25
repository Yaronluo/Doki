import Foundation
import DokiCore

/// Service configuration and connection-check glue.
///
/// The network requests themselves live in DokiCore (`DirectTMDBClient.verify`,
/// `DirectDanmakuClient.verifyConnection`); the views only read the state below.
@MainActor
public extension AppModel {
    var servicesConfigurationSummary: String {
        let states = [tmdbConfigurationState, danmakuConfigurationState]
        if states.allSatisfy({ $0 == .builtIn }) { return "已内置服务" }
        let configuredCount = states.filter(\.isConfigured).count
        if configuredCount == 2 { return "已配置 2/2" }
        if configuredCount == 0 { return "缺凭据" }
        return "已配置 \(configuredCount)/2"
    }

    func serviceConfigurationState(_ service: ServiceConnectionCheckModel.Service) -> ServiceConfigurationState {
        switch service {
        case .tmdb: tmdbConfigurationState
        case .danmaku: danmakuConfigurationState
        }
    }

    func serviceCheckState(_ service: ServiceConnectionCheckModel.Service) -> ServiceConnectionCheckModel.State {
        serviceChecks.state(service)
    }

    /// Status sentence for the read-only check row. A saved credential is a
    /// different fact from a verified connection, so they are never merged.
    func serviceCheckSummary(_ service: ServiceConnectionCheckModel.Service) -> String {
        switch serviceChecks.state(service) {
        case .idle:
            return "尚未检查"
        case .checking:
            return "正在检查…"
        case .result(let result):
            switch result.category {
            case .passed:
                return "上次通过于 " + Self.checkTimeText(result.checkedAt)
            case .empty:
                return "没有返回内容 " + Self.checkTimeText(result.checkedAt)
            default:
                return "\(result.category.title) " + Self.checkTimeText(result.checkedAt)
            }
        }
    }

    func serviceCheckDetail(_ service: ServiceConnectionCheckModel.Service) -> String? {
        guard case .result(let result) = serviceChecks.state(service) else { return nil }
        return result.detail
    }

    func startServiceCheck(_ service: ServiceConnectionCheckModel.Service) {
        let revision = serviceConfigurationRevision
        let currentRevision: @MainActor () -> Int = { [weak self] in self?.serviceConfigurationRevision ?? -1 }
        switch service {
        case .tmdb:
            guard tmdbConfigurationState.isConfigured, let client = directTMDB else { return }
            serviceChecks.check(service, revision: revision, currentRevision: currentRevision) {
                try await client.verify()
                return .passed(client.usesServerSignedRelay
                    ? "TMDB 云端服务可访问，服务端鉴权正常。"
                    : "TMDB 可访问，Token 通过鉴权。")
            }
        case .danmaku:
            guard danmakuConfigurationState.isConfigured, let client = directDanmaku as? DirectDanmakuClient else { return }
            serviceChecks.check(service, revision: revision, currentRevision: currentRevision) {
                let count = try await client.verifyConnection()
                return count > 0
                    ? .passed("弹弹play 可访问，检索返回 \(count) 个作品。")
                    : .empty("弹弹play 可访问，但没有检索到内容。")
            }
        }
    }

    private static func checkTimeText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = Calendar.current.isDateInToday(date) ? "HH:mm" : "M月d日 HH:mm"
        return formatter.string(from: date)
    }
}
