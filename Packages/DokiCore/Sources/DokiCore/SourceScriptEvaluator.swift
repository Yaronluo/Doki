import Foundation
import JavaScriptCore

/// Sandboxed `JavaScriptCore` evaluator for pure-computation rule transforms.
///
/// Runs in an isolated `JSVirtualMachine` + `JSContext` with no DOM, network,
/// or filesystem bindings, bounded by input/script size and a hard timeout.
public enum SourceScriptEvaluator {
    private static let maxScriptBytes = 64 * 1024
    private static let maxIOBytes = 256 * 1024

    private final class State: @unchecked Sendable {
        private let lock = NSLock()
        private var finished = false

        func claim() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            guard !finished else { return false }
            finished = true
            return true
        }
    }

    public static func evaluate(script: String, input: String, timeoutSeconds: Double = 2.0) async throws -> String {
        guard script.utf8.count <= maxScriptBytes else {
            throw DirectServiceError("片源脚本超出长度上限。")
        }
        guard input.utf8.count <= maxIOBytes else {
            throw DirectServiceError("片源脚本输入超出上限。")
        }
        let clampedTimeout = min(3.0, max(0.2, timeoutSeconds))
        let state = State()

        return try await withCheckedThrowingContinuation { continuation in
            let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
            timer.schedule(deadline: .now() + clampedTimeout)
            timer.setEventHandler {
                timer.cancel()
                if state.claim() {
                    continuation.resume(throwing: DirectServiceError("片源脚本计算超时。"))
                }
            }
            timer.resume()

            let thread = Thread {
                let result: Result<String, any Error> = autoreleasepool {
                    guard let vm = JSVirtualMachine(),
                          let context = JSContext(virtualMachine: vm) else {
                        return .failure(DirectServiceError("无法初始化片源脚本运行环境。"))
                    }
                    var jsFailure: String?
                    context.exceptionHandler = { _, exception in
                        jsFailure = exception?.toString() ?? "脚本执行异常"
                    }
                    context.setObject(input, forKeyedSubscript: "input" as NSString)
                    let value = context.evaluateScript(script)
                    if let jsFailure {
                        return .failure(DirectServiceError("片源脚本执行失败：\(jsFailure)"))
                    }
                    guard let value, !value.isUndefined, !value.isNull, let output = value.toString() else {
                        return .failure(DirectServiceError("片源脚本未返回有效结果。"))
                    }
                    guard output.utf8.count <= maxIOBytes else {
                        return .failure(DirectServiceError("片源脚本输出超出上限。"))
                    }
                    return .success(output)
                }
                timer.cancel()
                if state.claim() {
                    continuation.resume(with: result)
                }
            }
            thread.name = "Doki.source-jscore"
            thread.start()
        }
    }
}
