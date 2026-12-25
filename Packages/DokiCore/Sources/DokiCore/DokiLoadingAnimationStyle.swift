import Foundation

/// User-selectable loading / reveal animation language.
/// `prism` is Doki's original rounded micro-crystal tile weave; `classic`
/// keeps the calm static surface with a simple fade.
public enum DokiLoadingAnimationStyle: String, CaseIterable, Codable, Identifiable, Sendable {
    case prism
    case classic

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .prism: "晶格拼合"
        case .classic: "简约淡入"
        }
    }

    public static func fromStoredRawValue(_ raw: String) -> DokiLoadingAnimationStyle? {
        switch raw {
        case "prism":
            return .prism
        case "classic":
            return .classic
        default:
            return nil
        }
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        self = Self.fromStoredRawValue(raw) ?? .prism
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}
