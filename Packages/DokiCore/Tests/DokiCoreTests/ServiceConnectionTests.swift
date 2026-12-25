import Foundation
import Testing
@testable import DokiCore

struct ServiceConnectionTests {
    @Test func rejectedCredentialIsAuthenticationNotNetwork() {
        let auth = ServiceCheckResult.failure(DirectServiceError("授权已失效，请重新登录。", status: 401, kind: .http))
        #expect(auth.category == .auth)
        #expect(!auth.isSuccess)

        let forbidden = ServiceCheckResult.failure(DirectServiceError("服务拒绝了这组凭据。", status: 403, kind: .http))
        #expect(forbidden.category == .auth)
    }

    @Test func quotaIsSeparateFromAuthentication() {
        let quota = ServiceCheckResult.failure(DirectServiceError("额度已用完。", status: 429, kind: .http))
        #expect(quota.category == .quota)
        #expect(quota.detail == "服务额度受限，请稍后再检查。")
    }

    @Test func transportFailuresStayNetworkFailures() {
        #expect(ServiceCheckResult.failure(DirectServiceError("网络连接失败。", kind: .network)).category == .network)
        #expect(ServiceCheckResult.failure(DirectServiceError("域名无法解析。", kind: .dns)).category == .network)
        #expect(ServiceCheckResult.failure(DirectServiceError("响应超时。", kind: .timeout)).category == .timeout)
        #expect(ServiceCheckResult.failure(URLError(.notConnectedToInternet)).category == .network)
        #expect(ServiceCheckResult.failure(URLError(.timedOut)).category == .timeout)
    }

    @Test func serverErrorWithoutStatusKeepsTheReason() {
        let http = ServiceCheckResult.failure(DirectServiceError("服务暂时不可用（HTTP 500）。", status: 500, kind: .http))
        #expect(http.category == .unknown)
        #expect(http.detail.contains("500"))
    }

    @Test func emptyResultIsNotASuccess() {
        let empty = ServiceCheckResult.empty()
        #expect(empty.category == .empty)
        #expect(!empty.isSuccess)
        #expect(empty.category.title == "没有返回内容")

        let passed = ServiceCheckResult.passed("服务可访问")
        #expect(passed.isSuccess)
        #expect(passed.category.title == "连接正常")
    }

    @Test func savedAndBuiltInConfigurationsDoNotClaimHealth() {
        #expect(ServiceConfigurationState.saved.title == "凭据已保存")
        #expect(ServiceConfigurationState.builtIn.title == "已内置服务")
        #expect(ServiceConfigurationState.notConfigured.title == "未配置")
        #expect(ServiceConfigurationState.saved.isConfigured)
        #expect(ServiceConfigurationState.builtIn.isConfigured)
        #expect(!ServiceConfigurationState.notConfigured.isConfigured)
    }

    @Test func timeoutResultCarriesTheBound() {
        let result = ServiceCheckResult.timedOut(seconds: 10)
        #expect(result.category == .timeout)
        #expect(result.detail.contains("10"))
    }
}
