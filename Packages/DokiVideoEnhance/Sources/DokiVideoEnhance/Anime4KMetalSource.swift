import Foundation
import Metal

/// Loads the `DokiVideoEnhance` v3 Metal library:
/// 1. Prefers the Xcode precompiled `default.metallib` inside `Bundle.main` (0 ms cold-start compilation
///    across macOS, iOS, and tvOS app targets).
/// 2. Falls back seamlessly to compiling the bundled `Shaders/DokiVideoEnhanceShaders.metal` resource
///    from `Bundle.module` (used by SwiftPM `swift test` and standalone harnesses).
enum Anime4KMetalSource {
    private static let sentinelFunctionName = "doki_present_direct_yuv"

    static func loadLibrary(device: any MTLDevice) throws -> (library: any MTLLibrary, isPrecompiled: Bool) {
        if let mainLib = try? device.makeDefaultLibrary(bundle: .main),
           mainLib.functionNames.contains(sentinelFunctionName) {
            return (mainLib, true)
        }
        if let moduleLib = try? device.makeDefaultLibrary(bundle: .module),
           moduleLib.functionNames.contains(sentinelFunctionName) {
            return (moduleLib, true)
        }
        let sourceText = try loadMetalSourceText()
        let options = MTLCompileOptions()
        options.mathMode = .fast
        let compiled = try device.makeLibrary(source: sourceText, options: options)
        return (compiled, false)
    }

    static func loadMetalSourceText() throws -> String {
        if let url = Bundle.module.url(
            forResource: "DokiVideoEnhanceShaders",
            withExtension: "metal",
            subdirectory: "Shaders"
        ) ?? Bundle.module.url(forResource: "DokiVideoEnhanceShaders", withExtension: "metal") {
            return try String(contentsOf: url, encoding: .utf8)
        }
        throw NSError(
            domain: "DokiVideoEnhance",
            code: 100,
            userInfo: [NSLocalizedDescriptionKey: "Missing bundled DokiVideoEnhanceShaders.metal resource"]
        )
    }
}
