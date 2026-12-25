import Foundation

/// Wire protocol family used to talk to an AI provider endpoint.
public enum AIProtocolFormat: String, Codable, Sendable, CaseIterable, Hashable {
    case openAICompatible
    case openAIResponses
    case anthropicMessages
    case geminiGenerateContent
    case appleFoundationModels
}

/// First-class provider presets, ordered with DeepSeek first for immediate testing.
public enum AIProviderKind: String, Codable, Sendable, CaseIterable, Identifiable, Hashable {
    case deepseek
    case openai
    case anthropic
    case gemini
    case kimi
    case qwen
    case zhipu
    case doubao
    case grok
    case openrouter
    case siliconflow
    case ollama
    case appleFoundation
    case customOpenAI

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .deepseek: "DeepSeek"
        case .openai: "OpenAI"
        case .anthropic: "Anthropic Claude"
        case .gemini: "Google Gemini"
        case .kimi: "Kimi (Moonshot)"
        case .qwen: "通义千问 (DashScope)"
        case .zhipu: "智谱 GLM"
        case .doubao: "火山方舟 (豆包)"
        case .grok: "xAI Grok"
        case .openrouter: "OpenRouter"
        case .siliconflow: "硅基流动 (SiliconFlow)"
        case .ollama: "Ollama 本地模型"
        case .appleFoundation: "Apple 端侧模型"
        case .customOpenAI: "自定义 OpenAI 兼容"
        }
    }

    public var subtitle: String {
        switch self {
        case .deepseek: "推荐首测 · V4.1-Flash 原生看图 / 思考 / 联网"
        case .openai: "Responses API · GPT-6 系列原生多模态"
        case .anthropic: "Messages API · Claude 5 系列长上下文"
        case .gemini: "GenerateContent · Gemini 4 原生多模态"
        case .kimi: "K3.1 Pro · 1M 上下文与视觉理解"
        case .qwen: "Qwen 3.7 / 3.8 系列 · 阿里云百炼"
        case .zhipu: "GLM-5.4 / 5.3-Flash · 1M 上下文"
        case .doubao: "Doubao-Seed-2.1 · 火山引擎"
        case .grok: "Grok 4.7 / 4.3 · 原生多模态"
        case .openrouter: "聚合 800+ 模型 · 单 Key 统一路由"
        case .siliconflow: "高速推理云 · 聚合多款开源与旗舰模型"
        case .ollama: "局域网 / 本机免费离线（Gemma 4 / Qwen3-VL）"
        case .appleFoundation: "iOS 26+ 系统端侧免 Key 试玩（无需联网）"
        case .customOpenAI: "兼容任意 OneAPI / NewAPI / LiteLLM 网关"
        }
    }

    public var protocolFormat: AIProtocolFormat {
        switch self {
        case .openai:
            return .openAIResponses
        case .anthropic:
            return .anthropicMessages
        case .gemini:
            return .geminiGenerateContent
        case .appleFoundation:
            return .appleFoundationModels
        case .deepseek, .kimi, .qwen, .zhipu, .doubao, .grok, .openrouter, .siliconflow, .ollama, .customOpenAI:
            return .openAICompatible
        }
    }

    public var defaultBaseURL: String {
        switch self {
        case .deepseek: "https://api.deepseek.com"
        case .openai: "https://api.openai.com/v1"
        case .anthropic: "https://api.anthropic.com/v1"
        case .gemini: "https://generativelanguage.googleapis.com/v1beta"
        case .kimi: "https://api.moonshot.cn/v1"
        case .qwen: "https://dashscope.aliyuncs.com/compatible-mode/v1"
        case .zhipu: "https://open.bigmodel.cn/api/paas/v4"
        case .doubao: "https://ark.cn-beijing.volces.com/api/v3"
        case .grok: "https://api.x.ai/v1"
        case .openrouter: "https://openrouter.ai/api/v1"
        case .siliconflow: "https://api.siliconflow.cn/v1"
        case .ollama: "http://127.0.0.1:11434/v1"
        case .appleFoundation: ""
        case .customOpenAI: "https://api.example.com/v1"
        }
    }

    public var requiresAPIKey: Bool {
        switch self {
        case .ollama, .appleFoundation:
            return false
        default:
            return true
        }
    }

    public var allowsInsecureLocalHTTP: Bool {
        switch self {
        case .ollama, .customOpenAI:
            return true
        default:
            return false
        }
    }

    public var supportsModelDiscovery: Bool {
        switch self {
        case .appleFoundation:
            return false
        default:
            return true
        }
    }

    /// Whether `AIProviderClient` sends a real provider-native server-side web search tool.
    public var supportsNativeWebSearchProtocol: Bool {
        switch self {
        case .deepseek, .openai, .anthropic, .gemini, .qwen:
            return true
        default:
            return false
        }
    }

    public var recommendedModels: [AIModelDescriptor] {
        switch self {
        case .deepseek:
            return [
                AIModelDescriptor(
                    id: "deepseek-flash",
                    displayName: "DeepSeek Flash (V4.1)",
                    contextWindow: 1_000_000,
                    supportsVision: true,
                    supportsNativeWebSearch: true,
                    supportsThinking: true,
                    supportsToolCalling: true
                ),
                AIModelDescriptor(
                    id: "deepseek-v4-pro",
                    displayName: "DeepSeek V4 Pro",
                    contextWindow: 1_000_000,
                    supportsVision: false,
                    supportsNativeWebSearch: true,
                    supportsThinking: true,
                    supportsToolCalling: true
                )
            ]
        case .openai:
            return [
                AIModelDescriptor(
                    id: "gpt-6.3-astra",
                    displayName: "GPT-6.3 Astra",
                    contextWindow: 1_000_000,
                    supportsVision: true,
                    supportsNativeWebSearch: true,
                    supportsThinking: true,
                    supportsToolCalling: true
                ),
                AIModelDescriptor(
                    id: "gpt-6.2-sol",
                    displayName: "GPT-6.2 Sol",
                    contextWindow: 500_000,
                    supportsVision: true,
                    supportsNativeWebSearch: true,
                    supportsThinking: true,
                    supportsToolCalling: true
                ),
                AIModelDescriptor(
                    id: "gpt-6.1-terra",
                    displayName: "GPT-6.1 Terra",
                    contextWindow: 256_000,
                    supportsVision: true,
                    supportsNativeWebSearch: true,
                    supportsThinking: false,
                    supportsToolCalling: true
                )
            ]
        case .anthropic:
            return [
                AIModelDescriptor(
                    id: "claude-sonnet-5-6",
                    displayName: "Claude Sonnet 5.6",
                    contextWindow: 1_000_000,
                    supportsVision: true,
                    supportsNativeWebSearch: true,
                    supportsThinking: true,
                    supportsToolCalling: true
                ),
                AIModelDescriptor(
                    id: "claude-opus-5-6",
                    displayName: "Claude Opus 5.6",
                    contextWindow: 1_000_000,
                    supportsVision: true,
                    supportsNativeWebSearch: true,
                    supportsThinking: true,
                    supportsToolCalling: true
                ),
                AIModelDescriptor(
                    id: "claude-haiku-5-5",
                    displayName: "Claude Haiku 5.5",
                    contextWindow: 500_000,
                    supportsVision: true,
                    supportsNativeWebSearch: true,
                    supportsThinking: true,
                    supportsToolCalling: true
                ),
                AIModelDescriptor(
                    id: "claude-fable-5-2",
                    displayName: "Claude Fable 5.2",
                    contextWindow: 1_000_000,
                    supportsVision: true,
                    supportsNativeWebSearch: true,
                    supportsThinking: true,
                    supportsToolCalling: true
                )
            ]
        case .gemini:
            return [
                AIModelDescriptor(
                    id: "gemini-4-carbon",
                    displayName: "Gemini 4 Carbon",
                    contextWindow: 1_000_000,
                    supportsVision: true,
                    supportsNativeWebSearch: true,
                    supportsThinking: true,
                    supportsToolCalling: true,
                    supportsDisablingThinking: false
                ),
                AIModelDescriptor(
                    id: "gemini-4-neon",
                    displayName: "Gemini 4 Neon",
                    contextWindow: 1_000_000,
                    supportsVision: true,
                    supportsNativeWebSearch: true,
                    supportsThinking: true,
                    supportsToolCalling: true,
                    supportsDisablingThinking: false
                ),
                AIModelDescriptor(
                    id: "gemini-2.5-flash",
                    displayName: "Gemini 2.5 Flash",
                    contextWindow: 1_000_000,
                    supportsVision: true,
                    supportsNativeWebSearch: true,
                    supportsThinking: true,
                    supportsToolCalling: true,
                    supportsDisablingThinking: true
                )
            ]
        case .kimi:
            return [
                AIModelDescriptor(
                    id: "kimi-k3.1-pro",
                    displayName: "Kimi K3.1 Pro",
                    contextWindow: 1_000_000,
                    supportsVision: true,
                    supportsNativeWebSearch: false,
                    supportsThinking: true,
                    supportsToolCalling: true
                ),
                AIModelDescriptor(
                    id: "kimi-k3.1-pro-highspeed",
                    displayName: "Kimi K3.1 Pro Highspeed",
                    contextWindow: 1_000_000,
                    supportsVision: true,
                    supportsNativeWebSearch: false,
                    supportsThinking: true,
                    supportsToolCalling: true
                )
            ]
        case .qwen:
            return [
                AIModelDescriptor(
                    id: "qwen3.7-plus",
                    displayName: "Qwen 3.7 Plus",
                    contextWindow: 1_000_000,
                    supportsVision: true,
                    supportsNativeWebSearch: true,
                    supportsThinking: true,
                    supportsToolCalling: true
                ),
                AIModelDescriptor(
                    id: "qwen3.5-flash",
                    displayName: "Qwen 3.5 Flash",
                    contextWindow: 1_000_000,
                    supportsVision: true,
                    supportsNativeWebSearch: true,
                    supportsThinking: true,
                    supportsToolCalling: true
                ),
                AIModelDescriptor(
                    id: "qwen3-vl-plus",
                    displayName: "Qwen 3 VL Plus",
                    contextWindow: 256_000,
                    supportsVision: true,
                    supportsNativeWebSearch: false,
                    supportsThinking: true,
                    supportsToolCalling: true
                )
            ]
        case .zhipu:
            return [
                AIModelDescriptor(
                    id: "glm-5.4",
                    displayName: "GLM-5.4",
                    contextWindow: 1_000_000,
                    supportsVision: true,
                    supportsNativeWebSearch: false,
                    supportsThinking: true,
                    supportsToolCalling: true
                ),
                AIModelDescriptor(
                    id: "glm-5.3-flash",
                    displayName: "GLM-5.3 Flash",
                    contextWindow: 1_000_000,
                    supportsVision: true,
                    supportsNativeWebSearch: false,
                    supportsThinking: true,
                    supportsToolCalling: true
                )
            ]
        case .doubao:
            return [
                AIModelDescriptor(
                    id: "doubao-seed-2.1-pro",
                    displayName: "Doubao-Seed-2.1 Pro",
                    contextWindow: 256_000,
                    supportsVision: true,
                    supportsNativeWebSearch: false,
                    supportsThinking: true,
                    supportsToolCalling: true
                ),
                AIModelDescriptor(
                    id: "doubao-seed-2.1-turbo",
                    displayName: "Doubao-Seed-2.1 Turbo",
                    contextWindow: 256_000,
                    supportsVision: true,
                    supportsNativeWebSearch: false,
                    supportsThinking: false,
                    supportsToolCalling: true
                )
            ]
        case .grok:
            return [
                AIModelDescriptor(
                    id: "grok-4.7",
                    displayName: "Grok 4.7",
                    contextWindow: 500_000,
                    supportsVision: true,
                    supportsNativeWebSearch: false,
                    supportsThinking: true,
                    supportsToolCalling: true
                ),
                AIModelDescriptor(
                    id: "grok-4.3",
                    displayName: "Grok 4.3",
                    contextWindow: 1_000_000,
                    supportsVision: true,
                    supportsNativeWebSearch: false,
                    supportsThinking: true,
                    supportsToolCalling: true
                )
            ]
        case .openrouter:
            return [
                AIModelDescriptor(
                    id: "deepseek/deepseek-v4.1-flash",
                    displayName: "DeepSeek V4.1 Flash (OpenRouter)",
                    contextWindow: 1_000_000,
                    supportsVision: true,
                    supportsNativeWebSearch: false,
                    supportsThinking: true,
                    supportsToolCalling: true
                ),
                AIModelDescriptor(
                    id: "anthropic/claude-sonnet-5.6",
                    displayName: "Claude Sonnet 5.6 (OpenRouter)",
                    contextWindow: 1_000_000,
                    supportsVision: true,
                    supportsNativeWebSearch: false,
                    supportsThinking: true,
                    supportsToolCalling: true
                )
            ]
        case .siliconflow:
            return [
                AIModelDescriptor(
                    id: "deepseek-ai/DeepSeek-V4.1-Flash",
                    displayName: "DeepSeek-V4.1-Flash (硅基流动)",
                    contextWindow: 1_000_000,
                    supportsVision: true,
                    supportsNativeWebSearch: false,
                    supportsThinking: true,
                    supportsToolCalling: true
                ),
                AIModelDescriptor(
                    id: "moonshotai/Kimi-K3.1-Pro",
                    displayName: "Kimi-K3.1-Pro (硅基流动)",
                    contextWindow: 1_000_000,
                    supportsVision: true,
                    supportsNativeWebSearch: false,
                    supportsThinking: true,
                    supportsToolCalling: true
                )
            ]
        case .ollama:
            return [
                AIModelDescriptor(
                    id: "gemma4:26b",
                    displayName: "Gemma 4 (26B)",
                    contextWindow: 128_000,
                    supportsVision: true,
                    supportsNativeWebSearch: false,
                    supportsThinking: true,
                    supportsToolCalling: true
                ),
                AIModelDescriptor(
                    id: "qwen3-vl:8b",
                    displayName: "Qwen3-VL (8B)",
                    contextWindow: 128_000,
                    supportsVision: true,
                    supportsNativeWebSearch: false,
                    supportsThinking: true,
                    supportsToolCalling: true
                )
            ]
        case .appleFoundation:
            return [
                AIModelDescriptor(
                    id: "apple-system-language-model",
                    displayName: "Apple 端侧系统语言模型",
                    contextWindow: 32_000,
                    supportsVision: false,
                    supportsNativeWebSearch: false,
                    supportsThinking: false,
                    supportsToolCalling: false
                )
            ]
        case .customOpenAI:
            return [
                AIModelDescriptor(
                    id: "deepseek-flash",
                    displayName: "自定义模型",
                    contextWindow: 128_000,
                    supportsVision: true,
                    supportsNativeWebSearch: false,
                    supportsThinking: true,
                    supportsToolCalling: true
                )
            ]
        }
    }

    public var defaultModelID: String {
        recommendedModels.first?.id ?? "deepseek-flash"
    }
}

public struct AIModelDescriptor: Codable, Sendable, Identifiable, Hashable {
    public let id: String
    public let displayName: String
    public let contextWindow: Int?
    public let supportsVision: Bool
    public let supportsNativeWebSearch: Bool
    public let supportsThinking: Bool
    public let supportsToolCalling: Bool
    /// True when the provider accepts an explicit "disable thinking" toggle for this model.
    /// Some providers (e.g. Gemini Pro thinking models) reject `thinkingBudget: 0`.
    public let supportsDisablingThinking: Bool

    public init(
        id: String,
        displayName: String? = nil,
        contextWindow: Int? = nil,
        supportsVision: Bool = false,
        supportsNativeWebSearch: Bool = false,
        supportsThinking: Bool = false,
        supportsToolCalling: Bool = true,
        supportsDisablingThinking: Bool? = nil
    ) {
        self.id = id
        self.displayName = displayName ?? id
        self.contextWindow = contextWindow
        self.supportsVision = supportsVision
        self.supportsNativeWebSearch = supportsNativeWebSearch
        self.supportsThinking = supportsThinking
        self.supportsToolCalling = supportsToolCalling
        self.supportsDisablingThinking = supportsDisablingThinking ?? supportsThinking
    }

    private enum CodingKeys: String, CodingKey {
        case id, displayName, contextWindow, supportsVision, supportsNativeWebSearch
        case supportsThinking, supportsToolCalling, supportsDisablingThinking
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        displayName = try c.decodeIfPresent(String.self, forKey: .displayName) ?? id
        contextWindow = try c.decodeIfPresent(Int.self, forKey: .contextWindow)
        supportsVision = try c.decodeIfPresent(Bool.self, forKey: .supportsVision) ?? false
        supportsNativeWebSearch = try c.decodeIfPresent(Bool.self, forKey: .supportsNativeWebSearch) ?? false
        supportsThinking = try c.decodeIfPresent(Bool.self, forKey: .supportsThinking) ?? false
        supportsToolCalling = try c.decodeIfPresent(Bool.self, forKey: .supportsToolCalling) ?? true
        supportsDisablingThinking = try c.decodeIfPresent(Bool.self, forKey: .supportsDisablingThinking) ?? supportsThinking
    }
}
