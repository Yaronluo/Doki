import Foundation
import Testing
@testable import DokiCore

@Suite("DokiLoadingAnimationStyle")
struct DokiLoadingAnimationStyleTests {
    @Test func casesTitlesRawValuesAndStoredLookup() {
        #expect(DokiLoadingAnimationStyle.allCases == [.prism, .classic])
        #expect(DokiLoadingAnimationStyle.prism.id == "prism")
        #expect(DokiLoadingAnimationStyle.classic.id == "classic")
        #expect(DokiLoadingAnimationStyle.prism.title == "晶格拼合")
        #expect(DokiLoadingAnimationStyle.classic.title == "简约淡入")
        #expect(DokiLoadingAnimationStyle.fromStoredRawValue("prism") == .prism)
        #expect(DokiLoadingAnimationStyle.fromStoredRawValue("classic") == .classic)
        #expect(DokiLoadingAnimationStyle.fromStoredRawValue("unknown") == nil)
        #expect(DokiLoadingAnimationStyle.fromStoredRawValue("") == nil)
    }

    @Test func codableRoundTripKeepsRawString() throws {
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        for style in DokiLoadingAnimationStyle.allCases {
            let data = try encoder.encode(style)
            #expect(String(decoding: data, as: UTF8.self) == "\"\(style.rawValue)\"")
            let decoded = try decoder.decode(DokiLoadingAnimationStyle.self, from: data)
            #expect(decoded == style)
        }
    }

    @Test func unknownDecodedValueFallsBackToPrism() throws {
        let decoder = JSONDecoder()
        let unknown = try decoder.decode(
            DokiLoadingAnimationStyle.self,
            from: Data("\"future-style\"".utf8)
        )
        #expect(unknown == .prism)
    }
}
