import Foundation
import Observation
import DokiCore

/// Presentation state shared by the two native sign-in forms.
public enum BangumiLoginSubmitState: Equatable {
    case idle
    case submitting
    case failed(String)
    case succeeded
}

/// Email + captcha form state.
///
/// The captcha and the sign-in request have separate states and separate tasks:
/// a slow or failing captcha can never make the page look like it is signing
/// in, and it never blocks the token form or the "continue without signing in"
/// entry. Every asynchronous result is tagged with a generation, so leaving the
/// page (or switching method) invalidates in-flight work instead of letting an
/// old response restore a login the user cancelled.
@MainActor
@Observable
public final class BangumiEmailLoginModel {
    public enum CaptchaState: Equatable {
        case idle
        case loading
        case ready(Data)
        case failed(String)
    }

    public var email = ""
    public var password = ""
    public var captcha = ""
    public private(set) var captchaState: CaptchaState = .idle
    public private(set) var submitState: BangumiLoginSubmitState = .idle
    public private(set) var generation = 0

    @ObservationIgnored private let fetchCaptcha: @Sendable () async throws -> Data
    @ObservationIgnored private let login: @Sendable (_ email: String, _ password: String, _ captcha: String) async throws -> String
    @ObservationIgnored private let complete: @MainActor (String) async throws -> Void
    @ObservationIgnored private var captchaTask: Task<Void, Never>?
    @ObservationIgnored private var submitTask: Task<Void, Never>?
    @ObservationIgnored private var fetchedCaptcha = false

    public init(
        fetchCaptcha: @escaping @Sendable () async throws -> Data,
        login: @escaping @Sendable (String, String, String) async throws -> String,
        complete: @escaping @MainActor (String) async throws -> Void
    ) {
        self.fetchCaptcha = fetchCaptcha
        self.login = login
        self.complete = complete
    }

    public var isSubmitting: Bool { submitState == .submitting }
    public var isCaptchaLoading: Bool { captchaState == .loading }
    public var captchaData: Data? {
        if case .ready(let data) = captchaState { return data }
        return nil
    }
    public var captchaError: String? {
        if case .failed(let message) = captchaState { return message }
        return nil
    }
    public var submitError: String? {
        if case .failed(let message) = submitState { return message }
        return nil
    }

    public var canSubmit: Bool {
        guard !isSubmitting else { return false }
        return !email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !password.isEmpty
            && !captcha.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// A short sentence for the disabled submit button: it names what is still
    /// missing instead of only greying the control out.
    public var missingFieldHint: String? {
        if email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "填写 Bangumi 邮箱后可登录" }
        if password.isEmpty { return "填写密码后可登录" }
        if captcha.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "填写图片验证码后可登录" }
        return nil
    }

    /// Fetch the first captcha once per page appearance.
    public func loadCaptchaIfNeeded() {
        guard !fetchedCaptcha else { return }
        fetchedCaptcha = true
        refreshCaptcha()
    }

    /// Refresh the image without clearing the email or the password draft.
    public func refreshCaptcha() {
        captchaTask?.cancel()
        generation += 1
        let current = generation
        captcha = ""
        captchaState = .loading
        captchaTask = Task { [weak self] in
            guard let self else { return }
            do {
                let data = try await fetchCaptcha()
                try Task.checkCancellation()
                guard current == self.generation else { return }
                self.captchaState = .ready(data)
            } catch is CancellationError {
                // Leaving the page or refreshing again owns the newer state.
            } catch {
                guard current == self.generation else { return }
                self.captchaState = .failed(
                    (error as? any LocalizedError)?.errorDescription ?? "验证码加载失败，请重试。"
                )
            }
        }
    }

    public func submit() {
        guard canSubmit else { return }
        captchaTask?.cancel()
        submitTask?.cancel()
        generation += 1
        let current = generation
        let email = self.email
        let password = self.password
        let captcha = self.captcha
        submitState = .submitting
        submitTask = Task { [weak self] in
            guard let self else { return }
            do {
                let token = try await login(email, password, captcha)
                try Task.checkCancellation()
                guard current == self.generation else { return }
                try await complete(token)
                try Task.checkCancellation()
                guard current == self.generation else { return }
                self.password = ""
                self.captcha = ""
                self.submitState = .succeeded
            } catch is CancellationError {
                // Cancelled by back/Menu or by leaving the page.
            } catch {
                guard current == self.generation else { return }
                // Clear the secret before publishing the failure; the message
                // never repeats what was typed.
                self.password = ""
                self.captcha = ""
                self.submitState = .failed(
                    (error as? any LocalizedError)?.errorDescription ?? "登录失败，请重试。"
                )
                self.refreshCaptcha()
            }
        }
    }

    /// Back, method switch or view disappearance. Invalidates every in-flight
    /// task and clears secrets so a late response cannot finish the login.
    public func cancel() {
        generation += 1
        captchaTask?.cancel(); captchaTask = nil
        submitTask?.cancel(); submitTask = nil
        password = ""
        captcha = ""
        if captchaState != .idle { captchaState = .idle }
        if submitState == .submitting { submitState = .idle }
    }

    #if DEBUG
    /// Fixture hook: pretend the image already loaded so UI tests can type a
    /// captcha without asking the real service for one.
    public func installCaptchaFixture(_ data: Data) {
        fetchedCaptcha = true
        captchaState = .ready(data)
    }
    #endif
}

/// Personal access token form state. Same cancellation contract as the email
/// form, with a single secret field.
@MainActor
@Observable
public final class BangumiTokenLoginModel {
    public var token = ""
    public private(set) var submitState: BangumiLoginSubmitState = .idle
    public private(set) var generation = 0

    @ObservationIgnored private let complete: @MainActor (String) async throws -> Void
    @ObservationIgnored private var submitTask: Task<Void, Never>?

    public init(complete: @escaping @MainActor (String) async throws -> Void) {
        self.complete = complete
    }

    public var isSubmitting: Bool { submitState == .submitting }
    public var submitError: String? {
        if case .failed(let message) = submitState { return message }
        return nil
    }
    public var canSubmit: Bool {
        !isSubmitting && !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public func submit() {
        guard canSubmit else { return }
        submitTask?.cancel()
        generation += 1
        let current = generation
        let value = token.trimmingCharacters(in: .whitespacesAndNewlines)
        submitState = .submitting
        submitTask = Task { [weak self] in
            guard let self else { return }
            do {
                try await complete(value)
                try Task.checkCancellation()
                guard current == self.generation else { return }
                self.token = ""
                self.submitState = .succeeded
            } catch is CancellationError {
            } catch {
                guard current == self.generation else { return }
                self.token = ""
                self.submitState = .failed(
                    (error as? any LocalizedError)?.errorDescription ?? "令牌登录失败，请重试。"
                )
            }
        }
    }

    public func cancel() {
        generation += 1
        submitTask?.cancel(); submitTask = nil
        token = ""
        if submitState == .submitting { submitState = .idle }
    }
}
