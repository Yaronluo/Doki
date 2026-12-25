import Foundation

public enum DokiVisualEffectsLevel: String, CaseIterable, Codable, Sendable {
    case standard
    case minimal

    public var title: String {
        switch self {
        case .standard: "标准动效与磨砂"
        case .minimal: "极简性能模式"
        }
    }

    public var disablesShadows: Bool { self == .minimal }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        self = Self.fromStoredRawValue(raw) ?? .standard
    }

    public static func fromStoredRawValue(_ raw: String) -> DokiVisualEffectsLevel? {
        switch raw {
        case "standard", "balanced":
            return .standard
        case "minimal":
            return .minimal
        default:
            return nil
        }
    }
}
