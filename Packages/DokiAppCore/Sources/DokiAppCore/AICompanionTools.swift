import Foundation
import DokiCore
import DokiAI
import DokiPlayback
import DokiDanmaku

@MainActor
public protocol AICompanionToolExecuting: AnyObject {
    func availableTools() -> [AIToolDefinition]
    func execute(
        _ call: AIToolCall,
        allowLibrary: Bool,
        allowProgress: Bool
    ) async -> AIToolExecutionOutput
    func execute(
        _ call: AIToolCall,
        allowLibrary: Bool,
        allowProgress: Bool,
        scope: String
    ) async -> AIToolExecutionOutput
    func searchCharacters(query: String) async throws -> [SearchEntityResult]
    func contractCharacter(_ entity: SearchEntityResult) async -> AIPersona
}

public extension AICompanionToolExecuting {
    func execute(
        _ call: AIToolCall,
        allowLibrary: Bool,
        allowProgress: Bool,
        scope: String
    ) async -> AIToolExecutionOutput {
        await execute(call, allowLibrary: allowLibrary, allowProgress: allowProgress)
    }
}

@MainActor
public final class AppModelAIToolExecutor: AICompanionToolExecuting {
    public typealias SubscriptionPreviewer = @MainActor (String, String?) async throws -> SourceSubscriptionPreview

    private weak var model: AppModel?
    private let discoveryService: AISourceDiscoveryService
    private let subscriptionPreviewer: SubscriptionPreviewer?

    public init(
        model: AppModel,
        discoveryService: AISourceDiscoveryService = AISourceDiscoveryService(),
        subscriptionPreviewer: SubscriptionPreviewer? = nil
    ) {
        self.model = model
        self.discoveryService = discoveryService
        self.subscriptionPreviewer = subscriptionPreviewer
    }

    public func availableTools() -> [AIToolDefinition] {
        let webSearchAvailable: Bool = {
            guard let model else { return true }
            let settings = model.ai.webSearchSettings
            let nativeAvailable = settings.allowNativeWebSearch
                && model.ai.activeProfile.currentModelDescriptor.supportsNativeWebSearch
            let fallbackAvailable: Bool = switch settings.fallbackProvider {
            case .githubPublic:
                false
            case .tavily:
                !(model.ai.tavilyAPIKey()?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            case .searxng:
                !settings.searxngBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
            return nativeAvailable || fallbackAvailable
        }()

        var definitions: [AIToolDefinition] = [
            AIToolDefinition(
                name: "search_anime_entities",
                description: "在 Doki 站内按准确名称搜索具体番剧、动画厂牌、声优、制作人员或动漫角色，返回真实评分、年份与可点击卡片。明确知道要查的是角色/声优/制作人员/厂牌时，必须传入对应的精确 scope，严禁拿人名查 subjects 或 all。若只记得模糊线索/半个角色名反查找番，请先调 web_search 锁定准确番名与全名；按题材/年份/评分找番用 browse_anime_catalog；查厂牌代表作用 get_studio_works。",
                parametersSchemaJSON: """
                {
                  "type": "object",
                  "properties": {
                    "query": { "type": "string", "description": "尽量完整的准确名称（如番名、角色全名、声优名或厂牌名）；不要把人名截成 2 字残片盲搜" },
                    "scope": {
                      "type": "string",
                      "enum": ["characters", "voice_actors", "staff", "studios", "subjects", "all"],
                      "description": "必填检索范围：查动漫角色传 characters，查声优传 voice_actors，查监督/编剧等制作人员传 staff，查动画公司传 studios，查番剧名传 subjects；仅在确实无法判断类型时才传 all"
                    },
                    "limit": { "type": "integer", "description": "最多返回条数，1 到 6，默认 5" }
                  },
                  "required": ["query", "scope"]
                }
                """
            ),
            AIToolDefinition(
                name: "get_subject_detail",
                description: "获取某部番剧的完整档案：中文/日文名、评分、年份、总集数、标签、简介、用户追番状态/个人打分/已看进度，并默认返回主要制作公司/监督与主要角色声优，还可按需拉取分集列表与 Bangumi 观众短评口碑。",
                parametersSchemaJSON: """
                {
                  "type": "object",
                  "properties": {
                    "subject_id": { "type": "string", "description": "作品 ID，例如 bgm-400602" },
                    "query": { "type": "string", "description": "当未知 subject_id 时用番名定位" },
                    "include_credits": { "type": "boolean", "description": "是否附带主要角色/声优与制作班底（监督、制作公司等），默认 true" },
                    "include_episodes": { "type": "boolean", "description": "是否拉取分集列表（集号、标题、播出日期），询问某集内容或播到第几集时设为 true，默认 false" },
                    "episode_offset": { "type": "integer", "description": "分集分页偏移量（每页最多 26 集），查询长篇动画后续分集时传入，默认 0" },
                    "include_comments": { "type": "boolean", "description": "是否拉取 Bangumi 真实观众短评（吐槽箱），询问口碑/值不值得看时设为 true，默认 false" }
                  }
                }
                """
            ),
            AIToolDefinition(
                name: "get_studio_works",
                description: "查询某家动画制作公司/厂牌（如京都动画/京阿尼、MAPPA、骨头社、ufotable/飞碟社、WIT STUDIO、CloverWorks、SHAFT、吉卜力、A-1 Pictures 等）的代表作、作品列表以及用户看过的作品交集。回答“这家厂牌有哪些番我看过”时传 only_user_watched: true 即可一步查全，无需再调 get_user_library。",
                parametersSchemaJSON: """
                {
                  "type": "object",
                  "properties": {
                    "studio": { "type": "string", "description": "厂牌名称或常见简称，例如 '京阿尼'、'京都动画'、'MAPPA'、'骨头社'、'飞碟社'" },
                    "sort": {
                      "type": "string",
                      "enum": ["score", "heat", "latest"],
                      "description": "排序方式：score=评分最高（默认），heat=热度最高，latest=最新播出"
                    },
                    "limit": { "type": "integer", "description": "最多返回作品数，1 到 10，默认 6" },
                    "hide_watched": { "type": "boolean", "description": "是否排除用户已看过/在追的作品，默认 false" },
                    "only_user_watched": { "type": "boolean", "description": "是否仅返回用户已看过/在追/搁置的作品交集（适合回答“这家厂牌有哪些番我看过”），默认 false" }
                  },
                  "required": ["studio"]
                }
                """
            ),
            AIToolDefinition(
                name: "browse_anime_catalog",
                description: "按题材标签、年份区间、作品形式（TV/剧场版/OVA/WEB）、最低评分与排序方式筛选站内真实高分/热门番剧，或直接获取全站当前热播榜。适合“推荐高分科幻番”“2026年有什么好看的新番”“最近热门动画”等需求。",
                parametersSchemaJSON: """
                {
                  "type": "object",
                  "properties": {
                    "tags": {
                      "type": "array",
                      "items": { "type": "string" },
                      "description": "Bangumi 题材/风格标签，如 ['科幻'], ['治愈', '日常'], ['悬疑'], ['恋爱'], ['原创'], ['热血']"
                    },
                    "year_from": { "type": "integer", "description": "起始年份，例如 2025 或 2026" },
                    "year_to": { "type": "integer", "description": "结束年份，例如 2026" },
                    "form": {
                      "type": "string",
                      "enum": ["tv", "movie", "ova", "ona"],
                      "description": "作品形式筛选（可选）：tv=电视动画，movie=剧场版，ova=OVA，ona=网络动画"
                    },
                    "sort": {
                      "type": "string",
                      "enum": ["score", "heat", "latest", "popular"],
                      "description": "排序：score=评分最高（默认），heat=热度最高，latest=最新播出，popular=全站当前热播榜"
                    },
                    "min_rating": { "type": "number", "description": "最低 Bangumi 评分，例如 7.5 或 8.0" },
                    "exclude_watched": { "type": "boolean", "description": "是否排除用户已看/在追的作品，默认 true" },
                    "limit": { "type": "integer", "description": "返回条数，1 到 8，默认 6" }
                  }
                }
                """
            ),
            AIToolDefinition(
                name: "web_search",
                description: "通用联网搜索：实时检索最新动画定档/续作/延期情报、声优与制作团队动态、漫画/轻小说原作进度、二次元热梗出处、作品深度评测或站内资料库未收录的信息。",
                parametersSchemaJSON: """
                {
                  "type": "object",
                  "properties": {
                    "query": { "type": "string", "description": "清晰、精准的搜索关键词（可带年份或作品全称）" },
                    "limit": { "type": "integer", "description": "返回结果条数，1 到 6，默认 5" }
                  },
                  "required": ["query"]
                }
                """
            ),
            AIToolDefinition(
                name: "get_broadcast_schedule",
                description: "查询今天、指定星期（1=周一…7=周日）或整周（scope='week'）的动画放送排期，并标注用户是否在追及当前已看进度。",
                parametersSchemaJSON: """
                {
                  "type": "object",
                  "properties": {
                    "scope": {
                      "type": "string",
                      "enum": ["day", "week"],
                      "description": "day=查单日（默认），week=一次返回周一到周日整周排期"
                    },
                    "weekday": { "type": "integer", "description": "当 scope='day' 时的星期 1 到 7；留空表示今天" },
                    "watching_only": { "type": "boolean", "description": "是否仅返回用户正在追的番剧，默认 false" }
                  }
                }
                """
            ),
            AIToolDefinition(
                name: "get_user_library",
                description: "读取用户在 Doki 的追番台账（在看/想看/已看/搁置/抛弃/今日放送/全部），支持按番名关键词、题材标签、最低个人打分、最近观看活跃时段（week/month/year）与排序方式筛选，并返回每部的 last_activity_date（真实最近观看/标记日期）。询问“今年/本月/本周看了哪些高分番”时请传入 activity_period（或直接配合 get_watch_report）；查某声优/厂牌我看过哪些作品请直接调 get_character_or_person 或 get_studio_works 并设 only_user_watched: true。",
                parametersSchemaJSON: """
                {
                  "type": "object",
                  "properties": {
                    "filter": {
                      "type": "string",
                      "enum": ["all", "watching", "today", "planned", "completed", "paused", "dropped"],
                      "description": "台账分类，默认 watching；搁置与抛弃为两个独立分类；查用户是否看过某番或查高分打分时建议用 all 或 completed"
                    },
                    "query": { "type": "string", "description": "可选，按番剧标题关键词过滤（用于查“我看过 XX 吗”）" },
                    "tags": {
                      "type": "array",
                      "items": { "type": "string" },
                      "description": "可选，按题材标签过滤台账，例如 ['科幻']、['日常', '治愈']"
                    },
                    "min_user_rate": { "type": "integer", "description": "可选，按用户个人最低打分筛选（1 到 10）" },
                    "activity_period": {
                      "type": "string",
                      "enum": ["all", "week", "month", "year"],
                      "description": "可选，按真实最近观看/收藏活动日期过滤：week=近7天，month=本月/近30天，year=今年，all=不限（默认）"
                    },
                    "sort": {
                      "type": "string",
                      "enum": ["activity", "user_rate", "rating"],
                      "description": "排序方式：activity=最近活跃（默认），user_rate=个人打分最高，rating=Bangumi评分最高"
                    },
                    "limit": { "type": "integer", "description": "最多返回条数，1 到 40，默认 20" }
                  }
                }
                """
            ),
            AIToolDefinition(
                name: "get_character_or_person",
                description: "查询指定动漫角色、声优、监督或制作人员的 Bangumi 档案简介、配音关系、代表作，以及与用户全量追番台账的精确已看交集（直接传 name 或 bangumi_id 均可）。回答“某声优/某监督有哪些作品我看过”时传入 only_user_watched: true 即可一步查全，无需再调 get_user_library 或 get_subject_detail。",
                parametersSchemaJSON: """
                {
                  "type": "object",
                  "properties": {
                    "name": { "type": "string", "description": "角色名、声优名或制作人员名（如 '花泽香菜'、'丰崎爱生'、'新海诚'、'芙莉莲'）" },
                    "bangumi_id": { "type": "integer", "description": "已知 Bangumi 数字 ID 时可直接传入" },
                    "is_character": { "type": "boolean", "description": "true 表示动漫角色，false 表示现实人物/声优/监督/公司" },
                    "only_user_watched": { "type": "boolean", "description": "是否仅返回用户在追番台账里看过/在追/搁置的作品交集（适合回答“TA 有哪些作品我看过”），默认 false" }
                  }
                }
                """
            ),
            AIToolDefinition(
                name: "discover_source_subscriptions",
                description: "联网搜寻公开的动画在线片源聚合订阅链接（支持 Doki、Kazumi 规则仓、Animeko、MacCMS），并自动在本地用 Doki 解码引擎真拉取校验，过滤失效/HTTP/纯 BT 链接后输出可供用户勾选确认的订阅卡片。",
                parametersSchemaJSON: """
                {
                  "type": "object",
                  "properties": {
                    "query": { "type": "string", "description": "搜索关键词，例如 'kazumi 规则'、'animeko 在线源' 或 '新番聚合订阅'" },
                    "max_results": { "type": "integer", "description": "最多返回通过本地校验的候选订阅数，1 到 6，默认 4" }
                  }
                }
                """
            ),
            AIToolDefinition(
                name: "verify_source_subscription_urls",
                description: "对一个或多个候选 HTTPS 聚合订阅链接执行本地安全与格式实测校验（拦截明文 HTTP/凭据参数/404/纯 BT 链接），仅为实测通过的链接生成可勾选添加卡片。",
                parametersSchemaJSON: """
                {
                  "type": "object",
                  "properties": {
                    "urls": {
                      "type": "array",
                      "items": { "type": "string" },
                      "description": "需要本地实测校验的 HTTPS 订阅链接列表（最多 8 个）"
                    }
                  },
                  "required": ["urls"]
                }
                """
            ),
            AIToolDefinition(
                name: "diagnose_subject_sources",
                description: "片源医生（仅在用户明确询问某番为什么搜不到源或播放失败时调用）：结合当前订阅、站点健康度与分集可用性检测结果诊断原因，并给出改词重搜建议与一键找新源入口。",
                parametersSchemaJSON: """
                {
                  "type": "object",
                  "properties": {
                    "subject_id": { "type": "string", "description": "作品 ID，留空则优先使用当前上下文番剧" },
                    "query": { "type": "string", "description": "未知 subject_id 时用番名定位" }
                  }
                }
                """
            ),
            AIToolDefinition(
                name: "get_series_roadmap",
                description: "读取某部番剧的系列关联作品并按时间顺序生成「系列入坑路线图」原生卡片，标注每部的已看/在看/想看状态。仅在用户明确询问补番顺序/观看顺序/系列续作关系时调用。",
                parametersSchemaJSON: """
                {
                  "type": "object",
                  "properties": {
                    "subject_id": { "type": "string", "description": "作品 ID，留空优先用当前上下文番剧" },
                    "query": { "type": "string", "description": "未知 subject_id 时用番名定位" }
                  }
                }
                """
            ),
            AIToolDefinition(
                name: "get_cast_overlap",
                description: "声优与 Staff 羁绊探测器（仅在用户明确询问某部番的声优/制作班底与已看作品重合时调用）：将某部番的主要声优/制作人员与用户真实追番台账做纯本地精确交集，生成原生羁绊卡片（零幻觉）。",
                parametersSchemaJSON: """
                {
                  "type": "object",
                  "properties": {
                    "subject_id": { "type": "string", "description": "作品 ID，留空优先用当前上下文番剧" },
                    "query": { "type": "string", "description": "未知 subject_id 时用番名定位" }
                  }
                }
                """
            ),
            AIToolDefinition(
                name: "get_taste_recommendations",
                description: "个性化高分荐番：结合用户本地 InterestProfile 口味画像、雷区标签与氛围关键词，通过站内高分标签筛选与个人推荐池选出用户尚未看过的真实高分番剧卡片。",
                parametersSchemaJSON: """
                {
                  "type": "object",
                  "properties": {
                    "mood": { "type": "string", "description": "用户此刻想看的氛围或题材关键词，如 '轻松日常'、'悬疑反转'、'治愈下饭'、'热血燃番'" },
                    "limit": { "type": "integer", "description": "返回推荐条数，1 到 6，默认 5" }
                  }
                }
                """
            ),
            AIToolDefinition(
                name: "save_user_memory",
                description: "将用户明确表达的长期看番喜好、本命角色或明确雷区记录到本地羁绊记忆库，供日后贴心互动。",
                parametersSchemaJSON: """
                {
                  "type": "object",
                  "properties": {
                    "content": { "type": "string", "description": "简洁的一句话记忆内容，如 '喜欢治愈日常、讨厌悲剧刀子'" },
                    "category": { "type": "string", "description": "分类，如 口味偏好 / 本命角色 / 雷区 / 通用" }
                  },
                  "required": ["content"]
                }
                """
            ),
            AIToolDefinition(
                name: "draft_bangumi_review",
                description: "帮写 Bangumi 短评（仅在用户明确要求帮写/润色短评或打分评价时调用）：生成不超过 380 字的润色短评与推荐评分标签，在聊天流渲染一键回填至 Bangumi 评价框的原生卡片。",
                parametersSchemaJSON: """
                {
                  "type": "object",
                  "properties": {
                    "subject_id": { "type": "string", "description": "作品 ID" },
                    "query": { "type": "string", "description": "未知 subject_id 时用番名定位" },
                    "draft_text": { "type": "string", "description": "润色好的短评正文（严格不超过 380 字）" },
                    "suggested_rate": { "type": "integer", "description": "建议 Bangumi 1-10 分评分（可选）" },
                    "tags": { "type": "array", "items": { "type": "string" }, "description": "2-4 个简洁标签（可选）" }
                  },
                  "required": ["draft_text"]
                }
                """
            ),
            AIToolDefinition(
                name: "get_watch_report",
                description: "汇总用户在 Doki 的追番台账与口味画像，按本周/本月/今年等时间窗过滤真实观看活动并生成「月度/年度/阶段宅力报告」原生统计卡片。适合看番统计、宅力报告、以及“今年/本月/本周看了哪些番”的总结。",
                parametersSchemaJSON: """
                {
                  "type": "object",
                  "properties": {
                    "period_title": { "type": "string", "description": "报告标题与时间窗提示，例如 '今年宅力报告'、'本月宅力报告'、'本周追番总结' 或 '个人看番画像'" }
                  }
                }
                """
            ),
            AIToolDefinition(
                name: "propose_collection_update",
                description: "生成一张需用户点击确认的「修改追番状态/评分」提案卡片（不会静默修改数据，支持一键撤销）。当用户说“帮我把某番加入想看/在看/已看/搁置/抛弃”或“帮我给某番打 X 分”时调用。",
                parametersSchemaJSON: """
                {
                  "type": "object",
                  "properties": {
                    "subject_id": { "type": "string", "description": "作品 ID（留空时可传 query 或使用当前关联作品）" },
                    "query": { "type": "string", "description": "番剧名（未知 subject_id 时定位）" },
                    "target_state": {
                      "type": "string",
                      "enum": ["planned", "watching", "completed", "paused", "dropped"],
                      "description": "目标追番状态：planned=想看，watching=在看，completed=已看，paused=搁置，dropped=抛弃"
                    },
                    "rating": { "type": "integer", "description": "可选 1-10 分 Bangumi 个人评分" },
                    "comment": { "type": "string", "description": "可选简短评价（≤200 字）" }
                  },
                  "required": ["target_state"]
                }
                """
            ),
            AIToolDefinition(
                name: "propose_episode_progress",
                description: "生成一张需用户点击确认的「标记看到第 N 话」进度更新提案卡片（不会静默修改数据，支持一键撤销）。当用户说“我已经看到第 N 话了，帮我标记一下”时调用。",
                parametersSchemaJSON: """
                {
                  "type": "object",
                  "properties": {
                    "subject_id": { "type": "string", "description": "作品 ID（留空时可传 query 或使用当前关联作品）" },
                    "query": { "type": "string", "description": "番剧名" },
                    "up_to_episode": { "type": "integer", "description": "标记为已看的截止集数（例如 12 表示将第 1 话至第 12 话标为已看）" }
                  },
                  "required": ["up_to_episode"]
                }
                """
            ),
            AIToolDefinition(
                name: "propose_start_playback",
                description: "生成一张需用户点击确认的「立即播放某部番/第 N 话」提案卡片。当用户说“帮我直接放《XX》/放第 N 话”时调用。",
                parametersSchemaJSON: """
                {
                  "type": "object",
                  "properties": {
                    "subject_id": { "type": "string", "description": "作品 ID（留空时可传 query 或使用当前关联作品）" },
                    "query": { "type": "string", "description": "番剧名" },
                    "episode_number": { "type": "integer", "description": "可选指定集数；留空则按续播/下一话规则起播" }
                  }
                }
                """
            ),
            AIToolDefinition(
                name: "propose_airing_reminder",
                description: "生成一张需用户点击确认的「开启/关闭新番开播提醒」提案卡片（支持一键撤销）。",
                parametersSchemaJSON: """
                {
                  "type": "object",
                  "properties": {
                    "subject_id": { "type": "string", "description": "作品 ID（留空时可传 query 或使用当前关联作品）" },
                    "query": { "type": "string", "description": "番剧名" },
                    "enabled": { "type": "boolean", "description": "true=开启开播提醒，false=关闭开播提醒" }
                  },
                  "required": ["enabled"]
                }
                """
            ),
            AIToolDefinition(
                name: "propose_memory_change",
                description: "生成一张需用户点击确认的「新增/修改/删除长期羁绊记忆」提案卡片（支持一键撤销）。当用户明确要求修改或删除之前记下的偏好记忆时调用。",
                parametersSchemaJSON: """
                {
                  "type": "object",
                  "properties": {
                    "operation": {
                      "type": "string",
                      "enum": ["add", "update", "delete"],
                      "description": "操作类型：add=新增，update=修改现有记忆，delete=删除记忆"
                    },
                    "memory_id": { "type": "string", "description": "目标记忆 ID（update/delete 可选；未提供时按关键词模糊匹配）" },
                    "content": { "type": "string", "description": "新增/更新后的记忆内容，或 delete 时用于定位的关键词" },
                    "category": { "type": "string", "description": "分类：口味偏好 / 本命角色 / 雷区 / 通用" },
                    "persona_only": { "type": "boolean", "description": "是否仅当前看板娘可见，默认 false" }
                  },
                  "required": ["operation"]
                }
                """
            ),
            AIToolDefinition(
                name: "identify_anime_scene",
                description: "通过 trace.moe 帧级以图识番服务精准识别用户刚发送的动画截图，返回高置信度番剧名、具体集数、精确到秒的时间戳（如 04:23）并自动交叉检索 Bangumi 站内档案卡片。仅当用户消息附带了图片且询问这是哪部番/第几集/哪一幕时调用。",
                parametersSchemaJSON: """
                {
                  "type": "object",
                  "properties": {
                    "include_adult": { "type": "boolean", "description": "是否包含成人向结果，默认 false" }
                  }
                }
                """
            ),
            AIToolDefinition(
                name: "get_player_scene_context",
                description: "纯本地读取当前播放器画面附近的字幕台词（±45秒）、实时弹幕内容（±30秒）与弹幕高能热词。仅在用户处于播放器陪看模式并询问“刚才说了什么/弹幕都在刷什么梗/这里发生什么了”时调用。",
                parametersSchemaJSON: """
                {
                  "type": "object",
                  "properties": {}
                }
                """
            )
        ]
        if !webSearchAvailable {
            definitions.removeAll { $0.name == "web_search" }
        }
        return definitions
    }

    public func execute(
        _ call: AIToolCall,
        allowLibrary: Bool,
        allowProgress: Bool
    ) async -> AIToolExecutionOutput {
        let currentScope = model?.ai.currentScope() ?? ""
        return await execute(call, allowLibrary: allowLibrary, allowProgress: allowProgress, scope: currentScope)
    }

    public func execute(
        _ call: AIToolCall,
        allowLibrary: Bool,
        allowProgress: Bool,
        scope: String
    ) async -> AIToolExecutionOutput {
        guard let model else {
            return AIToolExecutionOutput(
                toolCallID: call.id,
                toolName: call.name,
                content: #"{"error":"app_model_unavailable"}"#
            )
        }
        let args: [String: Any]
        switch call.decodeArgumentsResult() {
        case .success(let parsed):
            args = parsed
        case .failure(let err):
            return AIToolExecutionOutput(
                toolCallID: call.id,
                toolName: call.name,
                content: Self.encodeJSON([
                    "error": "invalid_arguments",
                    "message": "工具参数 JSON 解析失败：\(err.localizedDescription)",
                    "hint": "请检查参数类型与合法 JSON 对象格式后重新调用工具。"
                ]),
                summaryNote: "参数解析失败"
            )
        }
        switch call.name {
        case "search_anime_entities":
            return await runSearchEntities(model: model, call: call, args: args, allowLibrary: allowLibrary, allowProgress: allowProgress)
        case "get_subject_detail":
            return await runGetSubjectDetail(model: model, call: call, args: args, allowLibrary: allowLibrary, allowProgress: allowProgress)
        case "get_studio_works":
            return await runGetStudioWorks(model: model, call: call, args: args, allowLibrary: allowLibrary)
        case "browse_anime_catalog":
            return await runBrowseAnimeCatalog(model: model, call: call, args: args, allowLibrary: allowLibrary)
        case "web_search":
            return await runWebSearch(model: model, call: call, args: args)
        case "get_broadcast_schedule":
            return await runGetBroadcastSchedule(model: model, call: call, args: args, allowLibrary: allowLibrary, allowProgress: allowProgress)
        case "get_user_library":
            return runGetUserLibrary(model: model, call: call, args: args, allowLibrary: allowLibrary, allowProgress: allowProgress)
        case "get_character_or_person":
            return await runGetCreditDetail(model: model, call: call, args: args, allowLibrary: allowLibrary, allowProgress: allowProgress)
        case "discover_source_subscriptions":
            return await runDiscoverSourceSubscriptions(model: model, call: call, args: args)
        case "verify_source_subscription_urls":
            return await runVerifySourceSubscriptions(model: model, call: call, args: args)
        case "diagnose_subject_sources":
            return await runDiagnoseSubjectSources(model: model, call: call, args: args)
        case "get_series_roadmap":
            return await runGetSeriesRoadmap(model: model, call: call, args: args, allowLibrary: allowLibrary, allowProgress: allowProgress)
        case "get_cast_overlap":
            return await runGetCastOverlap(model: model, call: call, args: args, allowLibrary: allowLibrary)
        case "get_taste_recommendations":
            return await runGetTasteRecommendations(model: model, call: call, args: args, allowLibrary: allowLibrary)
        case "save_user_memory":
            return runSaveUserMemory(model: model, call: call, args: args, expectedScope: scope)
        case "draft_bangumi_review":
            return await runDraftBangumiReview(model: model, call: call, args: args)
        case "get_watch_report":
            return runGetWatchReport(model: model, call: call, args: args, allowLibrary: allowLibrary)
        case "propose_collection_update":
            return await runProposeCollectionUpdate(model: model, call: call, args: args)
        case "propose_episode_progress":
            return await runProposeEpisodeProgress(model: model, call: call, args: args)
        case "propose_start_playback":
            return await runProposeStartPlayback(model: model, call: call, args: args)
        case "propose_airing_reminder":
            return await runProposeAiringReminder(model: model, call: call, args: args)
        case "propose_memory_change":
            return runProposeMemoryChange(model: model, call: call, args: args)
        case "identify_anime_scene":
            return await runIdentifyAnimeScene(model: model, call: call, args: args)
        case "get_player_scene_context":
            return runGetPlayerSceneContext(model: model, call: call)
        default:
            return AIToolExecutionOutput(
                toolCallID: call.id,
                toolName: call.name,
                content: #"{"error":"unknown_tool"}"#
            )
        }
    }

    // MARK: - Character Contract Search & Hydration

    public func searchCharacters(query: String) async throws -> [SearchEntityResult] {
        guard let model else { return [] }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        if model.usesFixtures {
            return model.library.searchEntities(trimmed, scope: .characters)
        }

        let remoteQuery = (trimmed.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? trimmed)
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")

        let client = model.catalogClient
        let page = try await client.searchCharacters(remoteQuery, limit: 18, offset: 0, force: false)
        return page.data.map { item in
            EntitySearchMatcher.makeResult(from: item, query: trimmed, resolveImage: { raw in
                CatalogCredit.approvedCreditImage(raw)
            })
        }
    }

    public func contractCharacter(_ entity: SearchEntityResult) async -> AIPersona {
        guard let model else {
            return AIPersona(
                name: entity.displayName,
                sourceCharacterID: entity.bangumiID,
                avatarURL: entity.imageURL?.absoluteString,
                summary: entity.subtitle
            )
        }

        let creditModel = CreditDetailModel()
        await creditModel.load(model: model, id: entity.bangumiID, character: true, force: false)

        let cleanedSummary = creditModel.cleanedSummary.trimmingCharacters(in: .whitespacesAndNewlines)
        let workTitle = creditModel.works.first?.title
        let voiceActor = creditModel.voiceActors.first?.name ?? creditModel.actors.first?.name
        let detailImage = creditModel.detail?.images?.large ?? creditModel.detail?.images?.medium
        let avatar = detailImage ?? entity.imageURL?.absoluteString
        let displayName = creditModel.detail?.name.isEmpty == false ? creditModel.detail!.name : entity.displayName

        var summaryPieces: [String] = []
        if !cleanedSummary.isEmpty {
            summaryPieces.append(String(cleanedSummary.prefix(480)))
        } else if !entity.subtitle.isEmpty {
            summaryPieces.append(entity.subtitle)
        }
        let factSnippet = creditModel.displayFacts.prefix(4).map { "\($0.label)：\($0.value)" }.joined(separator: "；")
        if !factSnippet.isEmpty {
            summaryPieces.append("基本档案：\(factSnippet)")
        }

        return AIPersona(
            id: "persona-char-\(entity.bangumiID)",
            name: displayName,
            sourceCharacterID: entity.bangumiID,
            avatarURL: avatar,
            workTitle: workTitle,
            voiceActor: voiceActor,
            summary: summaryPieces.joined(separator: "\n"),
            userAddressing: "你",
            speechStyle: "",
            banterIntensity: .balanced,
            isBuiltIn: false
        )
    }

    // MARK: - Tool Implementations

    private func runSearchEntities(
        model: AppModel,
        call: AIToolCall,
        args: [String: Any],
        allowLibrary: Bool,
        allowProgress: Bool
    ) async -> AIToolExecutionOutput {
        let query = (args["query"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            return AIToolExecutionOutput(toolCallID: call.id, toolName: call.name, content: #"{"error":"empty_query"}"#)
        }
        let rawScope = (args["scope"] as? String ?? "all").lowercased()
        let scope: SearchScope = switch rawScope {
        case "subjects": .subjects
        case "studios": .studios
        case "voice_actors": .voiceActors
        case "staff": .staff
        case "characters": .characters
        default: .all
        }
        let limit = min(6, max(1, Self.intArg(args["limit"]) ?? 5))

        // Fetch subjects and entities concurrently when scope == .all.
        let fetchedSubjects: [Subject]
        let fetchedEntities: [SearchEntityResult]
        if scope == .all {
            async let subjectsTask: [Subject] = {
                var hits = await fetchSubjects(model: model, query: query, limit: limit)
                if hits.isEmpty {
                    let normalized = Self.cleanSearchQuery(query)
                    if !normalized.isEmpty && normalized != query {
                        hits = await fetchSubjects(model: model, query: normalized, limit: limit)
                    }
                }
                return hits
            }()
            async let entitiesTask = fetchEntities(model: model, query: query, scope: scope, limit: limit)
            fetchedSubjects = await subjectsTask
            fetchedEntities = await entitiesTask
        } else if scope == .subjects {
            var hits = await fetchSubjects(model: model, query: query, limit: limit)
            if hits.isEmpty {
                let normalized = Self.cleanSearchQuery(query)
                if !normalized.isEmpty && normalized != query {
                    hits = await fetchSubjects(model: model, query: normalized, limit: limit)
                }
            }
            fetchedSubjects = hits
            fetchedEntities = []
        } else {
            fetchedSubjects = []
            fetchedEntities = await fetchEntities(model: model, query: query, scope: scope, limit: limit)
        }

        // Re-rank subjects by literal title/alias match strength (preserving upstream order on ties).
        let rankedSubjects: [(subject: Subject, tier: SubjectSearch.Tier)] = fetchedSubjects
            .enumerated()
            .map { idx, subject in (idx, subject, SubjectSearch.tier(query: query, subject: subject)) }
            .sorted { lhs, rhs in
                if lhs.2 != rhs.2 { return lhs.2 > rhs.2 }
                return lhs.0 < rhs.0
            }
            .map { ($0.1, $0.2) }

        let promoteEntities = scope == .all && EntitySearchMatcher.shouldPromoteEntities(
            entities: fetchedEntities,
            subjects: rankedSubjects.map(\.subject),
            query: query
        )

        var subjectPayload: [[String: Any]] = []
        var subjectCards: [AIRichCard] = []
        for (s, tier) in rankedSubjects {
            model.catalogSubjects[s.id] = model.catalogSubjects[s.id] ?? s
            var dict: [String: Any] = [
                "id": s.id,
                "title": s.title,
                "original_title": s.originalTitle,
                "year": s.year,
                "total_episodes": s.totalEpisodes,
                "genres": Array(s.genres.prefix(5)),
                "literal_match": tier > .none
            ]
            if allowProgress && allowLibrary {
                dict["watched_episodes"] = model.aiWatchedEpisodeCount(for: s.id)
            }
            if let rating = s.rating { dict["rating"] = rating }
            if !s.synopsis.isEmpty { dict["synopsis"] = String(s.synopsis.prefix(240)) }
            subjectPayload.append(dict)

            // When entities strongly match the query in `.all` scope, skip pure fuzzy noise subjects.
            if promoteEntities && tier == .none {
                continue
            }
            subjectCards.append(.subject(AISubjectCardData(
                id: s.id,
                title: s.title,
                originalTitle: s.originalTitle.isEmpty ? nil : s.originalTitle,
                subtitle: s.genres.prefix(2).joined(separator: " · "),
                posterURL: s.preferredCardPosterURL?.absoluteString,
                rating: s.rating,
                year: s.year > 0 ? s.year : nil,
                totalEpisodes: s.totalEpisodes > 0 ? s.totalEpisodes : nil,
                section: .search,
                groupLabel: "「\(query)」"
            )))
        }

        var entityPayload: [[String: Any]] = []
        var entityCards: [AIRichCard] = []
        for e in fetchedEntities {
            entityPayload.append([
                "kind": e.kind.rawValue,
                "bangumi_id": e.bangumiID,
                "name": e.displayName,
                "subtitle": e.subtitle,
                "curated_studio_id": e.curatedStudioID ?? "",
                "match_strength": e.matchStrength
            ])
            if e.kind == .studio {
                let canonicalStudioID = e.curatedStudioID.map { "curated:\($0)" } ?? "studio-\(e.bangumiID)"
                entityCards.append(.studio(AIStudioCardData(
                    id: canonicalStudioID,
                    curatedStudioID: e.curatedStudioID,
                    bangumiPersonID: e.bangumiID,
                    name: e.displayName,
                    subtitle: e.subtitle.isEmpty ? nil : e.subtitle,
                    artworkURL: e.imageURL?.absoluteString,
                    isExploratory: true
                )))
            } else {
                let canonicalCreditID = "\(e.kind == .character ? "character" : "person")-\(e.bangumiID)"
                entityCards.append(.credit(AICreditCardData(
                    id: canonicalCreditID,
                    bangumiID: e.bangumiID,
                    isCharacter: e.kind == .character,
                    name: e.displayName,
                    subtitle: e.subtitle.isEmpty ? nil : e.subtitle,
                    avatarURL: e.imageURL?.absoluteString,
                    isExploratory: true
                )))
            }
        }

        let cards: [AIRichCard] = promoteEntities
            ? Array((entityCards + subjectCards).prefix(6))
            : Array((subjectCards + entityCards).prefix(6))

        let bestSubjectTier = rankedSubjects.first?.tier ?? .none
        let bestEntityStrength = fetchedEntities.map(\.matchStrength).max() ?? 0
        let matchQuality: String
        if bestSubjectTier == .exact || bestEntityStrength >= 3 {
            matchQuality = "exact"
        } else if bestSubjectTier >= .contains || bestEntityStrength >= 1 {
            matchQuality = "partial"
        } else {
            matchQuality = "weak"
        }

        let totalCount = subjectPayload.count + entityPayload.count
        var payload: [String: Any] = [
            "query": query,
            "scope": rawScope,
            "match_quality": matchQuality,
            "subjects": subjectPayload,
            "entities": entityPayload
        ]
        if totalCount == 0 {
            payload["hint"] = "站内未直接命中该词；若是在按角色名/模糊线索找番，请直接调用 web_search 锁定准确作品名与角色全名，勿反复在站内拆词盲搜。"
        } else if matchQuality == "weak" {
            payload["hint"] = "站内仅返回弱模糊关联条目，标题/名字并未字面命中「\(query)」；请勿强行套用无关结果，建议改用 web_search 核实准确名称或更换精确 scope。"
        }
        let note = totalCount > 0 ? "已查询站内「\(query)」· \(totalCount) 条结果" : "站内未找到「\(query)」相关条目"
        return AIToolExecutionOutput(
            toolCallID: call.id,
            toolName: call.name,
            content: Self.encodeJSON(payload),
            summaryNote: note,
            cards: cards
        )
    }

    private func runGetSubjectDetail(
        model: AppModel,
        call: AIToolCall,
        args: [String: Any],
        allowLibrary: Bool,
        allowProgress: Bool
    ) async -> AIToolExecutionOutput {
        let includeCredits = Self.boolArg(args["include_credits"]) ?? true
        let includeEpisodes = Self.boolArg(args["include_episodes"]) ?? false
        let includeComments = Self.boolArg(args["include_comments"]) ?? false

        // Strict target precedence: explicit subject_id -> explicit query -> activePageContext.
        var resolvedID = Self.canonicalSubjectID(args["subject_id"] as? String)
        let explicitQuery = (args["query"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if resolvedID == nil, !explicitQuery.isEmpty {
            var matches = await fetchSubjects(model: model, query: explicitQuery, limit: 5)
            var matched = Self.bestSubjectMatch(in: matches, query: explicitQuery)
            if matched == nil {
                let cleaned = Self.cleanSearchQuery(explicitQuery)
                if !cleaned.isEmpty && cleaned != explicitQuery {
                    matches = await fetchSubjects(model: model, query: cleaned, limit: 5)
                    matched = Self.bestSubjectMatch(in: matches, query: cleaned)
                }
            }
            if let first = matched {
                model.catalogSubjects[first.id] = model.catalogSubjects[first.id] ?? first
                resolvedID = first.id
            }
        }
        if resolvedID == nil && explicitQuery.isEmpty {
            switch model.ai.activePageContext {
            case .subject(let id, _, _, _, _, _, _, _, _), .player(let id, _, _, _, _, _, _):
                resolvedID = id
            default:
                break
            }
        }
        guard let subjectID = resolvedID, !subjectID.isEmpty else {
            return AIToolExecutionOutput(
                toolCallID: call.id,
                toolName: call.name,
                content: #"{"error":"subject_not_found","hint":"未在站内定位到该番剧，请先用 search_anime_entities 换更精准的核心词/原名搜索，或使用 web_search 联网查询。"}"#
            )
        }

        var subject = model.subject(id: subjectID)
        let bgmID = Self.parseBangumiID(subjectID) ?? subject?.bgmSubjectId
        if !model.usesFixtures, let bgmID, bgmID > 0 {
            if subject == nil || subject?.synopsis.isEmpty == true || (subject?.genres.isEmpty ?? true) {
                if let raw = try? await model.catalogClient.subject(bgmID, force: false) {
                    // Use mergeCatalog so existing followState, broadcast time, and TMDB artwork stay intact.
                    model.mergeCatalog(raw)
                    subject = model.subject(id: "bgm-\(raw.id)") ?? raw.subject()
                }
            }
        }
        guard let subject else {
            return AIToolExecutionOutput(
                toolCallID: call.id,
                toolName: call.name,
                content: #"{"error":"subject_not_found","hint":"未能拉取该作品详情，请检查 subject_id 或改用 search_anime_entities 重新定位。"}"#
            )
        }

        // Episodes: hydrate from remote when requested or missing locally
        var episodes = model.episodes(for: subject)
        if episodes.isEmpty && includeEpisodes && !model.usesFixtures, let bgmID, bgmID > 0 {
            if let remoteEps = try? await model.catalogClient.episodes(bgmID, force: false) {
                episodes = remoteEps.map { $0.episode(subjectID: subject.id) }
            }
        }

        let progress = model.aiEpisodeProgress(for: subject.id)
        let watched = allowProgress ? progress.count : 0
        var dict: [String: Any] = [
            "id": subject.id,
            "title": subject.title,
            "original_title": subject.originalTitle,
            "year": subject.year,
            "season": subject.season,
            "total_episodes": subject.totalEpisodes > 0 ? subject.totalEpisodes : episodes.count,
            "genres": Array(subject.genres.prefix(8)),
            "synopsis": String(subject.synopsis.prefix(600))
        ]
        if let rating = subject.rating { dict["rating"] = rating }
        if allowLibrary {
            let resolvedFollow = model.resolvedFollowState(for: subject.id)
            let tracked = model.hasCollection(for: subject)
            dict["follow_state"] = tracked ? resolvedFollow.rawValue : "untracked"
            if let userRate = model.accountCollectionRates[subject.id], userRate > 0 {
                dict["user_rate"] = userRate
            }
        }
        if allowProgress {
            dict["watched_episodes"] = watched
            dict["furthest_watched_episode"] = progress.furthest
            if let pos = model.latestPosition(for: subject.id) {
                dict["latest_position_seconds"] = Int(pos.positionSeconds)
            }
        }

        // Credits: studio/director/key staff + top characters & voice actors
        if includeCredits {
            if !model.usesFixtures && (model.characterCredits[subject.id]?.isEmpty ?? true) && (model.staffCredits[subject.id]?.isEmpty ?? true) {
                await model.loadCredits(subject.id)
            }
            let staffPriority = ["动画制作", "导演", "监督", "原作", "系列构成", "脚本", "音乐", "人物设定"]
            let rawStaff = model.staffCredits[subject.id] ?? []
            let sortedStaff = rawStaff.sorted { lhs, rhs in
                let li = staffPriority.firstIndex(where: { (lhs.relation ?? "").contains($0) }) ?? 99
                let ri = staffPriority.firstIndex(where: { (rhs.relation ?? "").contains($0) }) ?? 99
                return li < ri
            }
            let staffSummary = sortedStaff.prefix(10).map { s -> [String: Any] in
                ["id": s.id, "name": s.name, "role": s.relation ?? "制作人员"]
            }
            // Return a generous cast slice (24) with character_id & voice_actor_id so
            // follow-up credit queries can target exact Bangumi IDs without fuzzy re-search.
            let castSummary = (model.characterCredits[subject.id] ?? []).prefix(24).map { ch -> [String: Any] in
                var entry: [String: Any] = [
                    "character_id": ch.id,
                    "character": ch.name,
                    "role": ch.relation ?? "",
                    "voice_actor": ch.actors?.first?.name ?? ""
                ]
                if let vaID = ch.actors?.first?.id, vaID > 0 {
                    entry["voice_actor_id"] = vaID
                }
                return entry
            }
            if !staffSummary.isEmpty { dict["staff"] = staffSummary }
            if !castSummary.isEmpty { dict["main_characters"] = castSummary }
        }

        // Player anti-spoiler guard: when actively watching this exact anime, never leak
        // synopses of future episodes or unscreened audience comments.
        let activePlayerSpoilerSort: Double? = {
            if case .player(let playerSID, _, _, _, _, let epSort, _) = model.ai.activePageContext,
               playerSID == subject.id,
               epSort > 0 {
                return epSort
            }
            return nil
        }()

        // Episodes detail when requested
        if includeEpisodes && !episodes.isEmpty {
            let today = Date.now
            let airedCount = episodes.filter { ep in
                if let air = ep.airDate { return air <= today }
                return ep.availability == .available
            }.count
            let hasPerEpisodeStates = model.remoteEpisodeStatesFetchedAt[subject.id] != nil
                || episodes.contains(where: { model.manualWatchOverrides[$0.id] != nil })
            let episodeOffset = max(0, Self.intArg(args["episode_offset"]) ?? 0)
            let pageLimit = 26
            let slicedEpisodes = Array(episodes.dropFirst(episodeOffset).prefix(pageLimit))
            let epItems = slicedEpisodes.map { ep -> [String: Any] in
                let epPos = max(0, Int(ep.sort.rounded(.down)))
                let isFutureSpoiler = activePlayerSpoilerSort.map { ep.sort > $0 } ?? false
                var item: [String: Any] = [
                    "number": ep.number,
                    "title": isFutureSpoiler ? "第 \(ep.number) 话（尚未看到，标题已防剧透隐藏）" : ep.title
                ]
                if isFutureSpoiler {
                    item["spoiler_guard_redacted"] = true
                }
                if let air = ep.airDate {
                    item["air_date"] = DiscoveryPolicy.day(air)
                }
                if allowProgress {
                    item["watched"] = hasPerEpisodeStates
                        ? model.isWatched(ep)
                        : (progress.furthest > 0 && epPos > 0 && epPos <= progress.furthest)
                }
                if !ep.synopsis.isEmpty {
                    if isFutureSpoiler {
                        item["synopsis"] = "（当前播放进度之后的剧集，已防剧透隐藏）"
                    } else {
                        item["synopsis"] = String(ep.synopsis.prefix(100))
                    }
                }
                return item
            }
            dict["aired_episode_count"] = airedCount
            dict["total_episode_entries"] = episodes.count
            dict["episode_offset"] = episodeOffset
            if episodeOffset + slicedEpisodes.count < episodes.count {
                dict["episodes_truncated"] = true
            }
            dict["episodes"] = epItems
        }

        // Bangumi audience short reviews when requested
        if includeComments && !model.usesFixtures, let bgmID, bgmID > 0 {
            if activePlayerSpoilerSort != nil {
                dict["comments_redacted_for_spoiler_guard"] = true
                dict["spoiler_guard_note"] = "用户正在播放本剧，已屏蔽可能含剧透的观众短评。"
            } else if let page = try? await model.catalogClient.comments(bgmID, offset: 0) {
                let reviews = page.data
                    .filter { !$0.comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                    .prefix(8)
                    .map { c -> [String: Any] in
                        var item: [String: Any] = [
                            "comment": String(c.comment.trimmingCharacters(in: .whitespacesAndNewlines).prefix(140))
                        ]
                        if let score = c.score { item["rate"] = score }
                        return item
                    }
                if !reviews.isEmpty {
                    dict["audience_comments"] = reviews
                }
            }
        }

        let card = AIRichCard.subject(AISubjectCardData(
            id: subject.id,
            title: subject.title,
            originalTitle: subject.originalTitle.isEmpty ? nil : subject.originalTitle,
            subtitle: subject.genres.prefix(2).joined(separator: " · "),
            posterURL: subject.preferredCardPosterURL?.absoluteString,
            rating: subject.rating,
            year: subject.year > 0 ? subject.year : nil,
            totalEpisodes: subject.totalEpisodes > 0 ? subject.totalEpisodes : (episodes.isEmpty ? nil : episodes.count),
            section: .detail
        ))
        return AIToolExecutionOutput(
            toolCallID: call.id,
            toolName: call.name,
            content: Self.encodeJSON(dict),
            summaryNote: "已读取《\(subject.title)》完整档案",
            cards: [card]
        )
    }

    private func runGetStudioWorks(
        model: AppModel,
        call: AIToolCall,
        args: [String: Any],
        allowLibrary: Bool
    ) async -> AIToolExecutionOutput {
        let studioQuery = (args["studio"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !studioQuery.isEmpty else {
            return AIToolExecutionOutput(toolCallID: call.id, toolName: call.name, content: #"{"error":"empty_studio"}"#)
        }
        let rawSort = (args["sort"] as? String ?? "score").lowercased()
        let sort: DiscoveryStudioSort = switch rawSort {
        case "heat": .heat
        case "latest": .latest
        default: .score
        }
        let limit = min(10, max(1, Self.intArg(args["limit"]) ?? 6))
        let hideWatched = Self.boolArg(args["hide_watched"]) ?? false
        let onlyUserWatched = Self.boolArg(args["only_user_watched"]) ?? false

        if onlyUserWatched && !allowLibrary {
            return AIToolExecutionOutput(
                toolCallID: call.id,
                toolName: call.name,
                content: #"{"error":"library_access_disabled","message":"用户已在设置中关闭 AI 读取追番台账权限，无法查询该厂牌已看作品交集。"}"#,
                summaryNote: "未授权读取追番台账"
            )
        }

        let allLibraryEntries = allowLibrary ? model.libraryEntries(filter: .all, sort: .activity) : []
        let libraryByID: [String: LibraryEntry] = Dictionary(
            uniqueKeysWithValues: allLibraryEntries.map { ($0.subject.id, $0) }
        )
        let watchedStatuses: Set<Subject.FollowState> = [.completed, .watching, .paused]
        let existingIDs: Set<String> = (hideWatched && allowLibrary && !onlyUserWatched)
            ? Set(allLibraryEntries.filter { $0.follow == .completed || $0.follow == .watching }.map(\.subject.id))
            : []

        let curated = DiscoveryCuration.studio(matchingName: studioQuery)
            ?? DiscoveryCuration.studio(id: studioQuery.lowercased())

        var studioName = curated?.name ?? studioQuery
        var studioTagline = curated?.tagline ?? ""
        let curatedID = curated?.id
        var personID = curated?.bangumiPersonID
        var studioArtworkURL: String?
        var studioAliases: [String] = [studioQuery]
        if let cid = curatedID {
            studioAliases.append(contentsOf: DiscoveryCuration.studioAliases(for: cid))
        }
        var works: [Subject] = []

        if model.usesFixtures {
            let lower = studioQuery.lowercased()
            works = model.library.subjects.filter { s in
                s.title.lowercased().contains(lower) || s.genres.contains { $0.lowercased().contains(lower) }
            }
            if works.isEmpty && curated != nil {
                works = model.library.subjects
            }
        } else if let curated {
            let fetchLimit = onlyUserWatched ? 50 : max(20, limit * 3)
            if let page = try? await model.catalogClient.discoverySearch(curated.query(sort: sort), offset: 0, limit: fetchLimit) {
                works = page.data.map { $0.subject() }
            }
            if onlyUserWatched && works.count >= fetchLimit {
                if let page2 = try? await model.catalogClient.discoverySearch(curated.query(sort: sort), offset: fetchLimit, limit: 50) {
                    var seenIDs = Set(works.map(\.id))
                    for item in page2.data.map({ $0.subject() }) where seenIDs.insert(item.id).inserted {
                        works.append(item)
                    }
                }
            }
        } else {
            // Arbitrary non-curated studio: resolve via Bangumi persons search with literal match check.
            if let page = try? await model.catalogClient.searchPersons(studioQuery, careers: ["producer"], limit: 6, offset: 0, force: false) {
                let candidates = page.data.compactMap {
                    EntitySearchMatcher.makeResult(from: $0, query: studioQuery, resolveImage: { raw in
                        CatalogCredit.approvedCreditImage(raw)
                    })
                }
                if let matched = Self.bestEntityMatch(in: candidates, query: studioQuery, isCharacter: false) {
                    personID = matched.bangumiID
                    studioName = matched.displayName
                    let creditModel = CreditDetailModel()
                    await creditModel.load(model: model, id: matched.bangumiID, character: false, force: false)
                    if let detail = creditModel.detail {
                        studioName = detail.name.isEmpty ? studioName : detail.name
                        studioArtworkURL = Self.approvedCreditImageURL(detail.images)
                        studioAliases.append(contentsOf: Self.chineseAliases(from: detail, extraQuery: studioQuery))
                    }
                    let prioritizedWorks: [Subject]
                    if onlyUserWatched {
                        prioritizedWorks = creditModel.works.filter { work in
                            if let entry = libraryByID[work.id] {
                                return watchedStatuses.contains(entry.follow)
                            }
                            return false
                        }
                    } else {
                        prioritizedWorks = sort == .latest
                            ? creditModel.works.sorted { $0.bgmSubjectId > $1.bgmSubjectId }
                            : creditModel.works
                    }
                    works = await Self.enrichSubjectsWithRatings(prioritizedWorks, model: model, limit: 24)
                    if studioTagline.isEmpty {
                        studioTagline = String(creditModel.cleanedSummary.prefix(120))
                    }
                }
            }
        }

        // Deduplicate & apply sort / watched filter
        var seen = Set<String>()
        var allDeduped = works.filter { seen.insert($0.id).inserted }
        // Hydrate watched works from local library snapshot so ratings/posters are rich.
        allDeduped = allDeduped.map { work in
            if let local = libraryByID[work.id]?.subject {
                return work.rating == nil ? local : work
            }
            return work
        }

        let watchedIntersection: [(subject: Subject, entry: LibraryEntry)] = allowLibrary
            ? allDeduped.compactMap { work -> (Subject, LibraryEntry)? in
                guard let entry = libraryByID[work.id], watchedStatuses.contains(entry.follow) else { return nil }
                return (work, entry)
            }.sorted { lhs, rhs in
                let lRate = model.accountCollectionRates[lhs.subject.id] ?? 0
                let rRate = model.accountCollectionRates[rhs.subject.id] ?? 0
                if lRate != rRate { return lRate > rRate }
                return (lhs.subject.rating ?? 0) > (rhs.subject.rating ?? 0)
            }
            : []

        var filtered: [Subject]
        if onlyUserWatched {
            filtered = watchedIntersection.map(\.subject)
        } else {
            filtered = allDeduped
            if hideWatched && !existingIDs.isEmpty {
                // Respect the explicit "hide watched" request: never silently re-introduce watched works.
                filtered = filtered.filter { !existingIDs.contains($0.id) }
            }
            switch sort {
            case .score:
                filtered.sort { ($0.rating ?? 0) > ($1.rating ?? 0) }
            case .latest:
                filtered.sort {
                    if $0.year != $1.year { return $0.year > $1.year }
                    return ($0.rating ?? 0) > ($1.rating ?? 0)
                }
            case .heat:
                break
            }
        }

        let chosen = Array(filtered.prefix(limit))
        let dedupedAliases = Self.deduplicatedAliases(studioAliases, excluding: studioName)
        var cards: [AIRichCard] = []
        if let pid = personID, pid > 0 {
            cards.append(.studio(AIStudioCardData(
                id: curatedID.map { "curated:\($0)" } ?? "studio-\(pid)",
                curatedStudioID: curatedID,
                bangumiPersonID: pid,
                name: studioName,
                subtitle: studioTagline.isEmpty ? nil : studioTagline,
                artworkURL: studioArtworkURL,
                aliases: dedupedAliases.isEmpty ? nil : dedupedAliases
            )))
        }
        let studioAction: AISubjectGroupAction? = {
            if let curatedID, !curatedID.isEmpty {
                return AISubjectGroupAction(
                    kind: .studio,
                    title: "查看\(studioName)的全部作品",
                    curatedStudioID: curatedID,
                    studioPersonID: personID,
                    studioName: studioName
                )
            }
            if let pid = personID, pid > 0 {
                return AISubjectGroupAction(
                    kind: .studio,
                    title: "查看\(studioName)的全部作品",
                    studioPersonID: pid,
                    studioName: studioName
                )
            }
            return nil
        }()
        let sectionHeadline = onlyUserWatched ? "我看过的作品" : "代表作品"
        var items: [[String: Any]] = []
        for s in chosen {
            model.catalogSubjects[s.id] = model.catalogSubjects[s.id] ?? s
            let entryMatch = libraryByID[s.id]
            var entry: [String: Any] = [
                "id": s.id,
                "title": s.title,
                "year": s.year,
                "total_episodes": s.totalEpisodes,
                "genres": Array(s.genres.prefix(4))
            ]
            if let r = s.rating { entry["rating"] = r }
            let audience = CreditDetailModel.audienceCount(for: s)
            if audience > 0 { entry["popularity_count"] = audience }
            if allowLibrary {
                entry["user_status"] = entryMatch?.follow.rawValue ?? "untracked"
                if let userRate = model.accountCollectionRates[s.id], userRate > 0 {
                    entry["user_rate"] = userRate
                }
            }
            if !s.synopsis.isEmpty { entry["synopsis"] = String(s.synopsis.prefix(140)) }
            items.append(entry)

            let cardSubtitle: String? = {
                if onlyUserWatched {
                    var parts: [String] = []
                    if let ur = model.accountCollectionRates[s.id], ur > 0 {
                        parts.append("个人 \(ur) 分")
                    }
                    if let genre = s.genres.first, !genre.isEmpty {
                        parts.append(genre)
                    }
                    if parts.isEmpty, let em = entryMatch {
                        parts.append(em.follow.title)
                    }
                    return parts.isEmpty ? nil : parts.joined(separator: " · ")
                }
                let joined = s.genres.prefix(2).joined(separator: " · ")
                return joined.isEmpty ? nil : joined
            }()

            if cards.count < 7 {
                cards.append(.subject(AISubjectCardData(
                    id: s.id,
                    title: s.title,
                    originalTitle: s.originalTitle.isEmpty ? nil : s.originalTitle,
                    subtitle: cardSubtitle,
                    posterURL: s.preferredCardPosterURL?.absoluteString,
                    rating: s.rating,
                    year: s.year > 0 ? s.year : nil,
                    totalEpisodes: s.totalEpisodes > 0 ? s.totalEpisodes : nil,
                    section: .studio,
                    groupLabel: studioName,
                    popularityCount: audience > 0 ? audience : nil,
                    groupAction: studioAction,
                    listHeadline: sectionHeadline
                )))
            }
        }

        let watchedPayload: [[String: Any]] = watchedIntersection.prefix(20).map { pair in
            var dict: [String: Any] = [
                "id": pair.subject.id,
                "title": pair.subject.title,
                "year": pair.subject.year,
                "status": pair.entry.follow.rawValue
            ]
            if let r = pair.subject.rating { dict["rating"] = r }
            if let ur = model.accountCollectionRates[pair.subject.id], ur > 0 {
                dict["user_rate"] = ur
            }
            return dict
        }

        var payload: [String: Any] = [
            "studio": studioName,
            "tagline": studioTagline,
            "sort": sort.rawValue,
            "only_user_watched": onlyUserWatched,
            "library_filter_applied": allowLibrary,
            "count": items.count,
            "works": items
        ]
        if allowLibrary {
            payload["watched_count"] = watchedIntersection.count
            payload["watched_works"] = watchedPayload
        }
        if items.isEmpty {
            if onlyUserWatched {
                payload["hint"] = "在你的已看/在追台账中暂未找到该厂牌的作品，请如实告知用户，不要凭空编造。"
            } else if hideWatched && !existingIDs.isEmpty {
                payload["hint"] = "该厂牌的作品均已被你看过或在追；可关闭 hide_watched 后重新查询，不要把已看作品当成新作介绍。"
            } else {
                payload["hint"] = "站内未检索到该厂牌的作品，可尝试英文/日文原名或改用 web_search 查询。"
            }
        }
        let summaryNote = onlyUserWatched
            ? "已比对厂牌「\(studioName)」与你的追番台账 · 看过 \(watchedIntersection.count) 部"
            : "已查阅厂牌「\(studioName)」\(sort.title)作品 · \(items.count) 部"
        return AIToolExecutionOutput(
            toolCallID: call.id,
            toolName: call.name,
            content: Self.encodeJSON(payload),
            summaryNote: summaryNote,
            cards: cards
        )
    }

    private func runBrowseAnimeCatalog(
        model: AppModel,
        call: AIToolCall,
        args: [String: Any],
        allowLibrary: Bool
    ) async -> AIToolExecutionOutput {
        let rawTags = Self.stringArrayArg(args["tags"])
        let yearFrom = Self.intArg(args["year_from"])
        let yearTo = Self.intArg(args["year_to"])
        let rawForm = (args["form"] as? String)?.lowercased()
        let form: CatalogLibraryForm? = rawForm.flatMap {
            switch $0 {
            case "tv": .tv
            case "movie": .movie
            case "ova": .ova
            case "ona", "web": .ona
            default: nil
            }
        }
        let rawSort = (args["sort"] as? String ?? "score").lowercased()
        let minRating = Self.doubleArg(args["min_rating"])
        let excludeWatched = Self.boolArg(args["exclude_watched"]) ?? true
        let limit = min(8, max(1, Self.intArg(args["limit"]) ?? 6))

        let existingIDs: Set<String> = (excludeWatched && allowLibrary)
            ? Set(model.libraryEntries(filter: .all, sort: .activity).filter {
                $0.follow == .completed || $0.follow == .watching
            }.map(\.subject.id))
            : []

        var fetched: [Subject] = []

        if model.usesFixtures {
            fetched = model.library.subjects.filter { s in
                if !rawTags.isEmpty {
                    let matchedTag = rawTags.contains { tag in
                        s.genres.contains { $0.localizedCaseInsensitiveContains(tag) } || s.synopsis.localizedCaseInsensitiveContains(tag)
                    }
                    if !matchedTag { return false }
                }
                if let yf = yearFrom, s.year > 0, s.year < yf { return false }
                if let yt = yearTo, s.year > 0, s.year > yt { return false }
                if let mr = minRating, (s.rating ?? 0) < mr { return false }
                return true
            }
        } else if rawSort == "popular" && rawTags.isEmpty && yearFrom == nil && yearTo == nil && form == nil {
            if let page = try? await model.catalogClient.popular(force: false) {
                fetched = page.data.map { $0.subject() }
            }
            if fetched.isEmpty {
                fetched = model.popularSubjects
            }
            if let mr = minRating {
                fetched = fetched.filter { ($0.rating ?? 0) >= mr }
            }
        } else {
            let bangumiSort: String = switch rawSort {
            case "heat", "latest", "popular": "heat"
            default: "rank"
            }
            var airDates: [String] = []
            if let yf = yearFrom, yf >= 1950 {
                airDates.append(">=\(yf)-01-01")
            }
            if let yt = yearTo, yt >= 1950 {
                airDates.append("<=\(yt)-12-31")
            } else if rawSort == "latest" {
                airDates.append("<=\(DiscoveryPolicy.day(.now))")
            }
            let ratingFilter: [String]? = minRating.map { [">=\(String(format: "%.1f", $0))"] }
            let metaTags: [String]? = form.map { [$0.metaTag] }
            let defaultVoteFloor: [String]? = (bangumiSort == "rank") ? [">=80"] : nil

            let primaryFilter = DiscoveryQuery.Filter(
                type: [2],
                nsfw: false,
                air_date: airDates.isEmpty ? nil : airDates,
                rating: ratingFilter,
                rating_count: defaultVoteFloor,
                tag: rawTags.isEmpty ? nil : rawTags,
                meta_tags: metaTags
            )
            if let page = try? await model.catalogClient.discoverySearch(
                DiscoveryQuery(sort: bangumiSort, filter: primaryFilter),
                offset: 0,
                limit: 30
            ) {
                fetched = page.data.map { $0.subject() }
            }

            func remainingCount(_ list: [Subject]) -> Int {
                list.filter { item in
                    if excludeWatched && existingIDs.contains(item.id) { return false }
                    if let mr = minRating, (item.rating ?? 0) < mr { return false }
                    return true
                }.count
            }

            // Paginate when watched exclusions leave too few fresh items.
            if remainingCount(fetched) < limit && fetched.count >= 30 {
                if let page2 = try? await model.catalogClient.discoverySearch(
                    DiscoveryQuery(sort: bangumiSort, filter: primaryFilter),
                    offset: 30,
                    limit: 30
                ) {
                    var seen = Set(fetched.map(\.id))
                    for item in page2.data.map({ $0.subject() }) where seen.insert(item.id).inserted {
                        fetched.append(item)
                    }
                }
            }

            // Relax ONLY vote floor (preserve explicit `min_rating`) if niche tag/year combination returned too few items.
            if remainingCount(fetched) < limit && defaultVoteFloor != nil {
                let relaxedVoteFilter = DiscoveryQuery.Filter(
                    type: [2],
                    nsfw: false,
                    air_date: airDates.isEmpty ? nil : airDates,
                    rating: ratingFilter,
                    rating_count: nil,
                    tag: rawTags.isEmpty ? nil : rawTags,
                    meta_tags: metaTags
                )
                if let page = try? await model.catalogClient.discoverySearch(
                    DiscoveryQuery(sort: bangumiSort, filter: relaxedVoteFilter),
                    offset: 0,
                    limit: 30
                ) {
                    var seen = Set(fetched.map(\.id))
                    for item in page.data.map({ $0.subject() }) where seen.insert(item.id).inserted {
                        fetched.append(item)
                    }
                }
            }
        }

        if let mr = minRating {
            fetched = fetched.filter { ($0.rating ?? 0) >= mr }
        }
        if excludeWatched && !existingIDs.isEmpty {
            // Respect the explicit exclusion instead of falling back to already-watched titles.
            fetched = fetched.filter { !existingIDs.contains($0.id) }
        }
        if rawSort == "latest" {
            fetched.sort {
                if $0.year != $1.year { return $0.year > $1.year }
                return ($0.rating ?? 0) > ($1.rating ?? 0)
            }
        } else if rawSort == "score" {
            fetched.sort { ($0.rating ?? 0) > ($1.rating ?? 0) }
        }

        let chosen = Array(fetched.prefix(limit))
        let filterDesc = [
            rawTags.isEmpty ? nil : rawTags.joined(separator: "/"),
            yearFrom.map { "\($0)年起" },
            form?.title
        ].compactMap { $0 }.joined(separator: " · ")
        var cards: [AIRichCard] = []
        var items: [[String: Any]] = []
        for s in chosen {
            model.catalogSubjects[s.id] = model.catalogSubjects[s.id] ?? s
            var entry: [String: Any] = [
                "id": s.id,
                "title": s.title,
                "year": s.year,
                "total_episodes": s.totalEpisodes,
                "genres": Array(s.genres.prefix(5))
            ]
            if let r = s.rating { entry["rating"] = r }
            if !s.synopsis.isEmpty { entry["synopsis"] = String(s.synopsis.prefix(160)) }
            items.append(entry)

            cards.append(.subject(AISubjectCardData(
                id: s.id,
                title: s.title,
                originalTitle: s.originalTitle.isEmpty ? nil : s.originalTitle,
                subtitle: s.genres.prefix(2).joined(separator: " · "),
                posterURL: s.preferredCardPosterURL?.absoluteString,
                rating: s.rating,
                year: s.year > 0 ? s.year : nil,
                totalEpisodes: s.totalEpisodes > 0 ? s.totalEpisodes : nil,
                section: .catalog,
                groupLabel: filterDesc.isEmpty ? nil : filterDesc
            )))
        }

        let note = filterDesc.isEmpty
            ? "已筛选站内片库 · \(items.count) 部"
            : "已按「\(filterDesc)」筛选站内片库 · \(items.count) 部"

        var catalogPayload: [String: Any] = [
            "tags": rawTags,
            "year_from": yearFrom as Any,
            "year_to": yearTo as Any,
            "sort": rawSort,
            "library_filter_applied": allowLibrary,
            "count": items.count,
            "items": items
        ]
        if items.isEmpty {
            catalogPayload["hint"] = excludeWatched
                ? "在排除已看/在追作品后没有命中结果；可放宽题材、年份或降低最低评分再试，不要推荐用户已经看过的作品。"
                : "站内未筛选到符合条件的作品，可放宽题材、年份或评分条件。"
        }
        return AIToolExecutionOutput(
            toolCallID: call.id,
            toolName: call.name,
            content: Self.encodeJSON(catalogPayload),
            summaryNote: note,
            cards: cards
        )
    }

    private func runWebSearch(
        model: AppModel,
        call: AIToolCall,
        args: [String: Any]
    ) async -> AIToolExecutionOutput {
        let query = (args["query"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            return AIToolExecutionOutput(toolCallID: call.id, toolName: call.name, content: #"{"error":"empty_query"}"#)
        }
        let limit = min(6, max(1, Self.intArg(args["limit"]) ?? 5))
        let outcome = await model.ai.runGeneralWebSearch(query: query, limit: limit)

        if outcome.results.isEmpty && (outcome.summary?.isEmpty ?? true) {
            return AIToolExecutionOutput(
                toolCallID: call.id,
                toolName: call.name,
                content: Self.encodeJSON([
                    "query": query,
                    "results": [],
                    "note": "当前模型联网未返回结果（可能是设置关闭了模型原生联网、未配置 Tavily/SearXNG，或网络暂时不可达）。请明确告知用户暂无法联网核实，不要编造事实。"
                ]),
                summaryNote: "联网检索暂未返回结果"
            )
        }

        var payload: [String: Any] = [
            "query": query,
            "origins": outcome.usedOrigins,
            "results": outcome.results.map { r in
                [
                    "title": r.title,
                    "url": r.url,
                    "snippet": r.snippet,
                    "origin": r.origin
                ]
            }
        ]
        if let summary = outcome.summary, !summary.isEmpty {
            payload["summary"] = summary
        }

        let originText = outcome.usedOrigins.first ?? "联网"
        return AIToolExecutionOutput(
            toolCallID: call.id,
            toolName: call.name,
            content: Self.encodeJSON(payload),
            summaryNote: "已通过\(originText)检索「\(String(query.prefix(18)))」"
        )
    }

    private func runGetBroadcastSchedule(
        model: AppModel,
        call: AIToolCall,
        args: [String: Any],
        allowLibrary: Bool,
        allowProgress: Bool
    ) async -> AIToolExecutionOutput {
        let rawScope = (args["scope"] as? String ?? "day").lowercased()
        let rawWeekday = Self.intArg(args["weekday"])
        let requestedWeekday = rawWeekday.flatMap { (1...7).contains($0) ? $0 : nil }
        let watchingOnly = Self.boolArg(args["watching_only"]) ?? false

        if watchingOnly && !allowLibrary {
            return AIToolExecutionOutput(
                toolCallID: call.id,
                toolName: call.name,
                content: #"{"error":"library_access_disabled","message":"用户关闭了追番台账访问权限，仅可查询全站放送。"}"#,
                summaryNote: "追番台账权限已关闭"
            )
        }

        let watchingSet: Set<String> = allowLibrary
            ? Set(model.libraryEntries(filter: .watching, sort: .activity).map(\.subject.id))
            : []
        let weekdayNames = ["周一", "周二", "周三", "周四", "周五", "周六", "周日"]
        let now = Date.now
        let cal = model.broadcastCalendar
        let todayISO = Self.isoWeekday(for: now, calendar: cal)
        let todayDateStr = Self.localDayString(for: now, calendar: cal)

        if !model.usesFixtures {
            await model.loadCalendarTimes(force: false)
        }

        if rawScope == "week" {
            if model.calendarSubjects(for: now).isEmpty && !model.usesFixtures {
                await model.refreshCalendar(revalidate: false)
            }
            var weekDaysPayload: [[String: Any]] = []
            var cards: [AIRichCard] = []
            var totalShows = 0
            for day in 1...7 {
                let d = Self.dateForWeekday(day, relativeTo: now, calendar: cal)
                var daySubjects = model.calendarSubjects(for: d)
                if watchingOnly {
                    daySubjects = daySubjects.filter { watchingSet.contains($0.id) }
                }
                totalShows += daySubjects.count
                let dayItems: [[String: Any]] = daySubjects.prefix(10).map { s in
                    let airingTime = model.calendarAiringDisplay(for: s, on: d)?.shortLabel ?? s.broadcastTime
                    var dict: [String: Any] = [
                        "id": s.id,
                        "title": s.title,
                        "broadcast_time": airingTime,
                        "is_watching": watchingSet.contains(s.id)
                    ]
                    if let r = s.rating { dict["rating"] = r }
                    if allowLibrary && allowProgress && watchingSet.contains(s.id) {
                        dict["watched_episodes"] = model.aiWatchedEpisodeCount(for: s.id)
                    }
                    return dict
                }
                weekDaysPayload.append([
                    "weekday": day,
                    "label": weekdayNames[day - 1],
                    "is_today": day == todayISO,
                    "items": dayItems
                ])
                for s in daySubjects where cards.count < 6 && (!watchingOnly || watchingSet.contains(s.id)) {
                    if day == todayISO || (allowLibrary && watchingSet.contains(s.id)) {
                        let airingTime = model.calendarAiringDisplay(for: s, on: d)?.shortLabel ?? s.broadcastTime
                        cards.append(.subject(AISubjectCardData(
                            id: s.id,
                            title: s.title,
                            subtitle: "\(weekdayNames[day - 1]) \(airingTime)",
                            posterURL: s.preferredCardPosterURL?.absoluteString,
                            rating: s.rating,
                            year: s.year > 0 ? s.year : nil,
                            totalEpisodes: s.totalEpisodes > 0 ? s.totalEpisodes : nil,
                            section: .broadcast
                        )))
                    }
                }
            }
            return AIToolExecutionOutput(
                toolCallID: call.id,
                toolName: call.name,
                content: Self.encodeJSON([
                    "today": todayDateStr,
                    "today_weekday": todayISO,
                    "scope": "week",
                    "watching_only": watchingOnly,
                    "total_count": totalShows,
                    "days": weekDaysPayload
                ]),
                summaryNote: "已查询本周\(watchingOnly ? "在追" : "")放送排期 · 共 \(totalShows) 部",
                cards: cards
            )
        }

        let targetDate = Self.dateForWeekday(requestedWeekday, relativeTo: now, calendar: cal)
        var subjects = model.calendarSubjects(for: targetDate)
        if subjects.isEmpty, !model.usesFixtures {
            await model.refreshCalendar(revalidate: false)
            subjects = model.calendarSubjects(for: targetDate)
        }

        if watchingOnly {
            subjects = subjects.filter { watchingSet.contains($0.id) }
        }
        // Put user's actively watched shows first, then sort by Bangumi rating descending so top shows lead cards.
        subjects.sort { lhs, rhs in
            let lw = watchingSet.contains(lhs.id)
            let rw = watchingSet.contains(rhs.id)
            if lw != rw { return lw }
            return (lhs.rating ?? 0) > (rhs.rating ?? 0)
        }

        var items: [[String: Any]] = []
        var cards: [AIRichCard] = []
        for s in subjects.prefix(14) {
            let airingTime = model.calendarAiringDisplay(for: s, on: targetDate)?.shortLabel ?? s.broadcastTime
            var entry: [String: Any] = [
                "id": s.id,
                "title": s.title,
                "broadcast_time": airingTime,
                "is_watching": watchingSet.contains(s.id)
            ]
            if let r = s.rating { entry["rating"] = r }
            if allowLibrary && allowProgress && watchingSet.contains(s.id) {
                entry["watched_episodes"] = model.aiWatchedEpisodeCount(for: s.id)
            }
            items.append(entry)
            if cards.count < 6 {
                cards.append(.subject(AISubjectCardData(
                    id: s.id,
                    title: s.title,
                    subtitle: airingTime.isEmpty ? "当日放送" : "放送 \(airingTime)",
                    posterURL: s.preferredCardPosterURL?.absoluteString,
                    rating: s.rating,
                    year: s.year > 0 ? s.year : nil,
                    totalEpisodes: s.totalEpisodes > 0 ? s.totalEpisodes : nil,
                    section: .broadcast
                )))
            }
        }

        let targetISO = requestedWeekday ?? todayISO
        let label = requestedWeekday.map { weekdayNames[$0 - 1] } ?? "今日（\(weekdayNames[todayISO - 1])）"
        let scopeLabel = watchingOnly ? "在追放送" : "放送排期"
        return AIToolExecutionOutput(
            toolCallID: call.id,
            toolName: call.name,
            content: Self.encodeJSON([
                "today": todayDateStr,
                "today_weekday": todayISO,
                "queried_weekday": targetISO,
                "day": label,
                "watching_only": watchingOnly,
                "count": items.count,
                "items": items
            ]),
            summaryNote: "已查询\(label)\(scopeLabel) · \(items.count) 部",
            cards: cards
        )
    }

    private func runGetUserLibrary(
        model: AppModel,
        call: AIToolCall,
        args: [String: Any],
        allowLibrary: Bool,
        allowProgress: Bool
    ) -> AIToolExecutionOutput {
        guard allowLibrary else {
            return AIToolExecutionOutput(
                toolCallID: call.id,
                toolName: call.name,
                content: #"{"error":"library_access_disabled","message":"用户已在设置中关闭 AI 读取追番台账权限。"}"#,
                summaryNote: "未授权读取追番台账"
            )
        }

        let rawFilter = (args["filter"] as? String ?? "watching").lowercased()
        let filter: LibraryFilter = switch rawFilter {
        case "all": .all
        case "today": .today
        case "planned": .planned
        case "completed": .completed
        case "paused": .paused
        case "dropped": .dropped
        default: .watching
        }
        let query = (args["query"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let rawTags = Self.stringArrayArg(args["tags"])
        let minUserRate = Self.intArg(args["min_user_rate"]).map { max(1, min(10, $0)) }
        let rawPeriod = (args["activity_period"] as? String ?? "all").lowercased()
        let rawSort = (args["sort"] as? String ?? "activity").lowercased()
        let limit = min(40, max(1, Self.intArg(args["limit"]) ?? 20))

        var allEntries = model.libraryEntries(filter: filter, sort: .activity)
        if !query.isEmpty {
            allEntries = allEntries.filter { entry in
                SubjectSearch.tier(query: query, subject: entry.subject) > .none
            }
        }
        if !rawTags.isEmpty {
            allEntries = allEntries.filter { entry in
                rawTags.contains { tag in
                    entry.subject.genres.contains { $0.localizedCaseInsensitiveContains(tag) }
                }
            }
        }
        if let minUserRate {
            allEntries = allEntries.filter { entry in
                (model.accountCollectionRates[entry.subject.id] ?? 0) >= minUserRate
            }
        }
        let periodCutoff: (date: Date, label: String)? = {
            let now = Date.now
            let cal = Calendar.current
            switch rawPeriod {
            case "week":
                return (now.addingTimeInterval(-7 * 86_400), "近 7 天")
            case "month":
                let start = cal.date(from: cal.dateComponents([.year, .month], from: now)) ?? now.addingTimeInterval(-30 * 86_400)
                return (min(start, now.addingTimeInterval(-30 * 86_400)), "本月 / 近 30 天")
            case "year":
                if let start = cal.date(from: cal.dateComponents([.year], from: now)) {
                    return (start, "今年")
                }
                return nil
            default:
                return nil
            }
        }()
        if let periodCutoff {
            allEntries = allEntries.filter { entry in
                entry.activityAt > .distantPast && entry.activityAt >= periodCutoff.date
            }
        }
        if rawSort == "user_rate" {
            allEntries.sort { lhs, rhs in
                let lr = model.accountCollectionRates[lhs.subject.id] ?? 0
                let rr = model.accountCollectionRates[rhs.subject.id] ?? 0
                if lr != rr { return lr > rr }
                return (lhs.subject.rating ?? 0) > (rhs.subject.rating ?? 0)
            }
        } else if rawSort == "rating" {
            allEntries.sort { ($0.subject.rating ?? 0) > ($1.subject.rating ?? 0) }
        }
        let isExplicitFilter = !query.isEmpty || !rawTags.isEmpty || minUserRate != nil || periodCutoff != nil
        let totalMatching = allEntries.count
        let entries = Array(allEntries.prefix(limit))

        let summaryCounts: [String: Int] = [
            "watching": model.libraryEntries(filter: .watching, sort: .activity).count,
            "completed": model.libraryEntries(filter: .completed, sort: .activity).count,
            "planned": model.libraryEntries(filter: .planned, sort: .activity).count,
            "paused": model.libraryEntries(filter: .paused, sort: .activity).count,
            "dropped": model.libraryEntries(filter: .dropped, sort: .activity).count
        ]

        var items: [[String: Any]] = []
        var cards: [AIRichCard] = []
        for entry in entries {
            var dict: [String: Any] = [
                "id": entry.subject.id,
                "title": entry.subject.title,
                "status": entry.follow.rawValue,
                "year": entry.subject.year,
                "genres": Array(entry.subject.genres.prefix(4)),
                "is_today": entry.isToday
            ]
            if allowProgress {
                dict["watched_episodes"] = entry.watchedCount ?? 0
                dict["total_episodes"] = entry.totalEpisodes ?? entry.subject.totalEpisodes
            }
            if let rating = entry.subject.rating { dict["rating"] = rating }
            if let userRate = model.accountCollectionRates[entry.subject.id], userRate > 0 {
                dict["user_rate"] = userRate
            }
            if entry.activityAt > .distantPast {
                dict["last_activity_date"] = DiscoveryPolicy.day(entry.activityAt)
            }
            items.append(dict)

            if cards.count < 6 {
                let progressSub: String?
                if allowProgress, let watched = entry.watchedCount {
                    if let total = entry.totalEpisodes, total > 0 {
                        progressSub = "已看 \(watched)/\(total) 集"
                    } else {
                        progressSub = "已看 \(watched) 集"
                    }
                } else {
                    progressSub = entry.follow.title
                }
                cards.append(.subject(AISubjectCardData(
                    id: entry.subject.id,
                    title: entry.subject.title,
                    originalTitle: entry.subject.originalTitle.isEmpty ? nil : entry.subject.originalTitle,
                    subtitle: progressSub,
                    posterURL: entry.subject.preferredCardPosterURL?.absoluteString,
                    rating: entry.subject.rating,
                    year: entry.subject.year > 0 ? entry.subject.year : nil,
                    totalEpisodes: entry.totalEpisodes,
                    section: .library,
                    isBackgroundContext: isExplicitFilter ? nil : true
                )))
            }
        }

        let note: String
        if !query.isEmpty {
            note = "已在追番台账检索「\(query)」· 命中 \(items.count) 部"
        } else if !rawTags.isEmpty {
            note = "已按「\(rawTags.joined(separator: "/"))」筛选追番台账 · 命中 \(items.count)/\(totalMatching) 部"
        } else {
            note = "已读取你的「\(filter.title)」清单 · \(items.count)/\(totalMatching) 部"
        }
        return AIToolExecutionOutput(
            toolCallID: call.id,
            toolName: call.name,
            content: Self.encodeJSON([
                "filter": filter.rawValue,
                "filter_title": filter.title,
                "query": query,
                "total_matching": totalMatching,
                "counts": summaryCounts,
                "count": items.count,
                "items": items
            ]),
            summaryNote: note,
            cards: cards
        )
    }

    private func runGetCreditDetail(
        model: AppModel,
        call: AIToolCall,
        args: [String: Any],
        allowLibrary: Bool,
        allowProgress: Bool
    ) async -> AIToolExecutionOutput {
        var resolvedID = Self.intArg(args["bangumi_id"])
        var isCharacter = Self.boolArg(args["is_character"])
        let nameQuery = (args["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let onlyUserWatched = Self.boolArg(args["only_user_watched"]) ?? false

        if onlyUserWatched && !allowLibrary {
            return AIToolExecutionOutput(
                toolCallID: call.id,
                toolName: call.name,
                content: #"{"error":"library_access_disabled","message":"用户已在设置中关闭 AI 读取追番台账权限，无法查询该人物与已看作品的交集。"}"#,
                summaryNote: "未授权读取追番台账"
            )
        }

        // Bangumi character IDs and person IDs are overlapping integer namespaces:
        // when `bangumi_id` is passed without `is_character`, require disambiguation instead of guessing.
        if let rawID = resolvedID, rawID > 0, isCharacter == nil, nameQuery.isEmpty {
            return AIToolExecutionOutput(
                toolCallID: call.id,
                toolName: call.name,
                content: #"{"error":"ambiguous_credit_type","hint":"传入 bangumi_id 时请同时指定 is_character（true=动漫角色，false=声优/监督/制作人员），或直接传入 name 查询。"}"#
            )
        }

        if (resolvedID == nil || (resolvedID ?? 0) <= 0), !nameQuery.isEmpty {
            let hits: [SearchEntityResult]
            if isCharacter == true {
                hits = await fetchEntities(model: model, query: nameQuery, scope: .characters, limit: 6)
            } else if isCharacter == false {
                // Search persons (voice actors, directors, staff, studios) without fetching characters.
                hits = await fetchNonCharacterEntities(model: model, query: nameQuery, limit: 6)
            } else {
                hits = await fetchEntities(model: model, query: nameQuery, scope: .all, limit: 6)
            }
            if let match = Self.bestEntityMatch(in: hits, query: nameQuery, isCharacter: isCharacter) {
                resolvedID = match.bangumiID
                isCharacter = (match.kind == .character)
            }
        }

        guard let bangumiID = resolvedID, bangumiID > 0, let resolvedIsCharacter = isCharacter else {
            return AIToolExecutionOutput(
                toolCallID: call.id,
                toolName: call.name,
                content: #"{"error":"credit_not_found","hint":"未找到字面匹配的对应角色或人物，请检查名字或 is_character 类型，或改用 web_search 核实全名。"}"#
            )
        }
        let creditModel = CreditDetailModel()
        await creditModel.load(model: model, id: bangumiID, character: resolvedIsCharacter, force: false)

        guard let detail = creditModel.detail else {
            return AIToolExecutionOutput(toolCallID: call.id, toolName: call.name, content: #"{"error":"credit_not_found"}"#)
        }

        let allLibraryEntries = allowLibrary ? model.libraryEntries(filter: .all, sort: .activity) : []
        let libraryByID: [String: LibraryEntry] = Dictionary(
            uniqueKeysWithValues: allLibraryEntries.map { ($0.subject.id, $0) }
        )
        let watchedStatuses: Set<Subject.FollowState> = [.completed, .watching, .paused]

        // Full local library intersection across ALL works of this person/character
        // (never truncated to top 12 popular works!).
        let matchedWatchedRaw: [(work: Subject, entry: LibraryEntry)] = allowLibrary
            ? creditModel.works.compactMap { work -> (Subject, LibraryEntry)? in
                guard let entry = libraryByID[work.id], watchedStatuses.contains(entry.follow) else { return nil }
                let hydrated = (work.rating == nil && entry.subject.rating != nil) ? entry.subject : work
                return (hydrated, entry)
            }
            : []
        let matchedPlannedRaw: [(work: Subject, entry: LibraryEntry)] = allowLibrary
            ? creditModel.works.compactMap { work -> (Subject, LibraryEntry)? in
                guard let entry = libraryByID[work.id], entry.follow == .planned else { return nil }
                let hydrated = (work.rating == nil && entry.subject.rating != nil) ? entry.subject : work
                return (hydrated, entry)
            }
            : []

        let sortedWatched: [(work: Subject, entry: LibraryEntry)] = matchedWatchedRaw.sorted { lhs, rhs in
            let lRate = model.accountCollectionRates[lhs.work.id] ?? 0
            let rRate = model.accountCollectionRates[rhs.work.id] ?? 0
            if lRate != rRate { return lRate > rRate }
            let lWeight = Self.creditRoleWeight(for: creditModel.rolesBySubjectID[lhs.work.id] ?? [])
            let rWeight = Self.creditRoleWeight(for: creditModel.rolesBySubjectID[rhs.work.id] ?? [])
            if lWeight != rWeight { return lWeight > rWeight }
            return (lhs.work.rating ?? 0) > (rhs.work.rating ?? 0)
        }

        // `/persons/{id}/subjects` omits ratings/collection counts and mixes minor
        // cameos with starring roles. Prioritize starring roles and locally cached
        // subjects first so classic hits from earlier years enter the enrichment pool.
        let rankedWorks: [Subject]
        let featuredWorks: [Subject]
        if onlyUserWatched {
            let watchedSubjects = sortedWatched.map(\.work)
            let enrichedWatched = await Self.enrichSubjectsWithRatings(watchedSubjects, model: model, limit: 24)
            rankedWorks = enrichedWatched
            featuredWorks = Self.selectDiverseRepresentativeWorks(enrichedWatched, limit: 6)
        } else {
            let prioritizedWorks = Self.prioritizeCreditWorksForEnrichment(
                creditModel.works,
                rolesBySubjectID: creditModel.rolesBySubjectID
            )
            let enrichedWorks = await Self.enrichSubjectsWithRatings(prioritizedWorks, model: model, limit: 42)
            rankedWorks = Self.rankCreditRepresentativeWorks(
                enrichedWorks,
                rolesBySubjectID: creditModel.rolesBySubjectID
            )
            featuredWorks = Self.selectDiverseRepresentativeWorks(rankedWorks, limit: 5)
        }

        let works = rankedWorks.prefix(12).map { work -> [String: Any] in
            model.catalogSubjects[work.id] = model.catalogSubjects[work.id] ?? work
            var dict: [String: Any] = ["id": work.id, "title": work.title, "year": work.year]
            if let r = work.rating { dict["rating"] = r }
            let audience = CreditDetailModel.audienceCount(for: work)
            if audience > 0 { dict["popularity_count"] = audience }
            if let roles = creditModel.rolesBySubjectID[work.id], !roles.isEmpty {
                dict["roles"] = Array(roles.prefix(3))
            }
            if allowLibrary {
                dict["user_status"] = libraryByID[work.id]?.follow.rawValue ?? "untracked"
                if let ur = model.accountCollectionRates[work.id], ur > 0 {
                    dict["user_rate"] = ur
                }
            }
            return dict
        }

        let watchedPayload: [[String: Any]] = sortedWatched.prefix(24).map { pair in
            model.catalogSubjects[pair.work.id] = model.catalogSubjects[pair.work.id] ?? pair.work
            var dict: [String: Any] = [
                "id": pair.work.id,
                "title": pair.work.title,
                "year": pair.work.year,
                "status": pair.entry.follow.rawValue
            ]
            if let r = pair.work.rating { dict["rating"] = r }
            if let ur = model.accountCollectionRates[pair.work.id], ur > 0 {
                dict["user_rate"] = ur
            }
            if allowProgress, let watchedCount = pair.entry.watchedCount, watchedCount > 0 {
                dict["watched_episodes"] = watchedCount
            }
            if let roles = creditModel.rolesBySubjectID[pair.work.id], !roles.isEmpty {
                dict["roles"] = Array(roles.prefix(3))
            }
            return dict
        }

        let totalWorkCount = creditModel.works.count
        let primaryVAName: String? = resolvedIsCharacter
            ? (creditModel.voiceActors.first?.name ?? creditModel.actors.first?.name)
            : nil
        let creditSubtitle: String? = {
            if resolvedIsCharacter {
                var parts: [String] = []
                if let leadWork = featuredWorks.first?.title, !leadWork.isEmpty {
                    parts.append("《\(leadWork)》")
                }
                if let va = primaryVAName, !va.isEmpty {
                    parts.append("CV \(va)")
                }
                if !parts.isEmpty { return parts.joined(separator: " · ") }
                return totalWorkCount > 0 ? "登场 \(totalWorkCount) 部作品" : nil
            }
            if onlyUserWatched {
                if sortedWatched.isEmpty {
                    return totalWorkCount > 0 ? "共 \(totalWorkCount) 部作品 · 暂未看过" : "暂未在追番台账命中"
                }
                return "看过 \(sortedWatched.count) 部 · 共 \(totalWorkCount) 部作品"
            }
            let leadTitles = featuredWorks.prefix(2).map(\.title)
            if !leadTitles.isEmpty {
                let joined = leadTitles.joined(separator: "、")
                return totalWorkCount > 2 ? "\(joined) 等 \(totalWorkCount) 部作品" : joined
            }
            return totalWorkCount > 0 ? "共 \(totalWorkCount) 部作品" : nil
        }()
        let seeAllAction = AISubjectGroupAction(
            kind: .credit,
            title: totalWorkCount > featuredWorks.count
                ? "查看\(detail.name)的全部 \(totalWorkCount) 部作品"
                : "查看\(detail.name)的完整档案",
            creditID: bangumiID,
            isCharacter: resolvedIsCharacter
        )

        let creditAliases = Self.deduplicatedAliases(
            Self.chineseAliases(from: detail, extraQuery: nameQuery),
            excluding: detail.name
        )
        let sectionHeadline = onlyUserWatched ? "我看过的作品" : "代表作品"
        var cards: [AIRichCard] = [
            .credit(AICreditCardData(
                id: "\(resolvedIsCharacter ? "character" : "person")-\(bangumiID)",
                bangumiID: bangumiID,
                isCharacter: resolvedIsCharacter,
                name: detail.name,
                subtitle: creditSubtitle,
                avatarURL: Self.approvedCreditImageURL(detail.images),
                totalWorkCount: totalWorkCount > 0 ? totalWorkCount : nil,
                aliases: creditAliases.isEmpty ? nil : creditAliases
            ))
        ]
        for work in featuredWorks {
            let audience = CreditDetailModel.audienceCount(for: work)
            let primaryRole = creditModel.rolesBySubjectID[work.id]?.first
            var subParts: [String] = []
            if let primaryRole, !primaryRole.isEmpty {
                subParts.append(primaryRole)
            }
            if onlyUserWatched {
                if let ur = model.accountCollectionRates[work.id], ur > 0 {
                    subParts.append("个人 \(ur) 分")
                } else if let formattedAudience = Self.formattedAudienceLabel(audience) {
                    subParts.append(formattedAudience)
                }
            } else if let formattedAudience = Self.formattedAudienceLabel(audience) {
                subParts.append(formattedAudience)
            } else {
                subParts.append(contentsOf: work.genres.prefix(2))
            }
            cards.append(.subject(AISubjectCardData(
                id: work.id,
                title: work.title,
                originalTitle: work.originalTitle.isEmpty ? nil : work.originalTitle,
                subtitle: subParts.isEmpty ? nil : subParts.joined(separator: " · "),
                posterURL: work.preferredCardPosterURL?.absoluteString,
                rating: work.rating,
                year: work.year > 0 ? work.year : nil,
                totalEpisodes: work.totalEpisodes > 0 ? work.totalEpisodes : nil,
                section: .credit,
                groupLabel: detail.name,
                popularityCount: audience > 0 ? audience : nil,
                groupAction: seeAllAction,
                listHeadline: sectionHeadline
            )))
        }

        var payload: [String: Any] = [
            "bangumi_id": bangumiID,
            "is_character": resolvedIsCharacter,
            "name": detail.name,
            "only_user_watched": onlyUserWatched,
            "total_work_count": totalWorkCount,
            "summary": String(creditModel.cleanedSummary.prefix(500)),
            "works": works
        ]
        if allowLibrary {
            payload["watched_count"] = sortedWatched.count
            payload["watched_works"] = watchedPayload
            if onlyUserWatched && sortedWatched.isEmpty {
                let plannedPayload = matchedPlannedRaw.prefix(8).map { pair -> [String: Any] in
                    ["id": pair.work.id, "title": pair.work.title, "year": pair.work.year]
                }
                if !plannedPayload.isEmpty {
                    payload["planned_works"] = plannedPayload
                }
                payload["hint"] = "已拿该人物全部 \(totalWorkCount) 部作品与用户追番台账精确比对，暂未命中已看/在追作品；请如实告知用户（如有 planned_works 可顺带提及想看清单），不要再去重复调 get_user_library 或编造。"
            }
        }
        if resolvedIsCharacter {
            let vas: [String] = !creditModel.voiceActors.isEmpty
                ? Array(creditModel.voiceActors.prefix(4).map(\.name))
                : Array(creditModel.actors.prefix(4).map(\.name))
            if !vas.isEmpty { payload["voice_actors"] = vas }
        }
        let facts = creditModel.displayFacts.prefix(6).map { "\($0.label)：\($0.value)" }
        if !facts.isEmpty { payload["facts"] = facts }

        let note = onlyUserWatched
            ? "已比对「\(detail.name)」与你的追番台账 · 看过 \(sortedWatched.count) 部"
            : "已读取「\(detail.name)」档案与代表作"
        return AIToolExecutionOutput(
            toolCallID: call.id,
            toolName: call.name,
            content: Self.encodeJSON(payload),
            summaryNote: note,
            cards: cards
        )
    }

    // MARK: - Search Helpers

    private func fetchSubjects(model: AppModel, query: String, limit: Int) async -> [Subject] {
        if model.usesFixtures {
            return Array(model.library.search(query).prefix(limit))
        }
        do {
            let page = try await model.catalogClient.search(query, offset: 0, force: false)
            return page.data.prefix(limit).map { $0.subject() }
        } catch {
            // Fallback to local catalog subjects match when offline.
            let lower = query.lowercased()
            return model.catalogSubjects.values
                .filter { $0.title.lowercased().contains(lower) || $0.originalTitle.lowercased().contains(lower) }
                .prefix(limit)
                .map { $0 }
        }
    }

    public nonisolated static func approvedCreditImageURL(_ images: CatalogCredit.Images?) -> String? {
        [images?.large, images?.medium, images?.small]
            .compactMap { CatalogCredit.approvedCreditImage($0) }
            .first?
            .absoluteString
    }

    private func fetchNonCharacterEntities(
        model: AppModel,
        query: String,
        limit: Int
    ) async -> [SearchEntityResult] {
        if model.usesFixtures {
            return Array(model.library.searchEntities(query, scope: .all).filter { $0.kind != .character }.prefix(limit))
        }
        let local = EntitySearchMatcher.localCuratedMatches(for: query, scope: .all, limit: limit)
            .filter { $0.kind != .character }
        let resolveImage: @Sendable (String?) -> URL? = { raw in
            CatalogCredit.approvedCreditImage(raw)
        }
        var remote: [SearchEntityResult] = []
        if let page = try? await model.catalogClient.searchPersons(query, careers: nil, limit: limit, offset: 0, force: false) {
            remote += page.data.compactMap {
                EntitySearchMatcher.makeResult(from: $0, query: query, resolveImage: resolveImage)
            }
        }
        return Array(EntitySearchMatcher.merge(local: local, remote: remote, scope: .all)
            .filter { $0.kind != .character }
            .prefix(limit))
    }

    private func fetchEntities(
        model: AppModel,
        query: String,
        scope: SearchScope,
        limit: Int
    ) async -> [SearchEntityResult] {
        if model.usesFixtures {
            return Array(model.library.searchEntities(query, scope: scope).prefix(limit))
        }

        let local = EntitySearchMatcher.localCuratedMatches(for: query, scope: scope, limit: limit)
        let resolveImage: @Sendable (String?) -> URL? = { raw in
            CatalogCredit.approvedCreditImage(raw)
        }
        let careers: [String]? = switch scope {
        case .voiceActors: ["seiyu"]
        case .studios: ["producer"]
        default: nil
        }

        var remote: [SearchEntityResult] = []
        if scope == .all {
            let client = model.catalogClient
            async let charPage = try? client.searchCharacters(query, limit: limit, offset: 0, force: false)
            async let personPage = try? client.searchPersons(query, careers: nil, limit: limit, offset: 0, force: false)
            if let page = await charPage {
                remote += page.data.map { EntitySearchMatcher.makeResult(from: $0, query: query, resolveImage: resolveImage) }
            }
            if let page = await personPage {
                remote += page.data.compactMap {
                    EntitySearchMatcher.makeResult(from: $0, query: query, resolveImage: resolveImage)
                }
            }
        } else if scope == .characters {
            if let page = try? await model.catalogClient.searchCharacters(query, limit: limit, offset: 0, force: false) {
                remote += page.data.map { EntitySearchMatcher.makeResult(from: $0, query: query, resolveImage: resolveImage) }
            }
        } else {
            if let page = try? await model.catalogClient.searchPersons(query, careers: careers, limit: limit, offset: 0, force: false) {
                remote += page.data.compactMap {
                    EntitySearchMatcher.makeResult(from: $0, query: query, resolveImage: resolveImage)
                }
            }
        }
        return Array(EntitySearchMatcher.merge(local: local, remote: remote, scope: scope).prefix(limit))
    }

    // MARK: - Batch 3: Dual-Track Source Discovery, Anti-Hallucination Verification & Source Doctor

    private func runDiscoverSourceSubscriptions(
        model: AppModel,
        call: AIToolCall,
        args: [String: Any]
    ) async -> AIToolExecutionOutput {
        let query = (args["query"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let maxResults = min(6, max(1, Self.intArg(args["max_results"]) ?? 4))
        let settings = model.ai.webSearchSettings
        let tavilyKey = model.ai.tavilyAPIKey()

        let discovery = await discoveryService.discover(
            query: query,
            settings: settings,
            tavilyAPIKey: tavilyKey,
            nativeSearchProvider: { [weak model] in
                guard let model else { return [] }
                return await model.ai.runNativeWebSearch(query: query)
            },
            maxCandidates: 10
        )

        let verification = await verifyCandidates(
            discovery.candidates,
            model: model,
            maxVerified: maxResults
        )

        var payload: [String: Any] = [
            "query": query,
            "used_origins": discovery.usedOrigins,
            "discovered_count": discovery.candidates.count,
            "verified_count": verification.verified.count,
            "rejected_count": verification.rejected.count,
            "verified": verification.verified.map { card in
                [
                    "url": card.url,
                    "name": card.suggestedName,
                    "usable_rule_count": card.usableRuleCount,
                    "total_rule_count": card.totalRuleCount,
                    "format": card.formatSummary,
                    "sample_sites": card.sampleSiteNames,
                    "skipped_summary": card.skippedSummary ?? "",
                    "already_subscribed": card.alreadySubscribed,
                    "origin": card.discoveryOrigin
                ]
            },
            "rejected_samples": Array(verification.rejected.prefix(5))
        ]
        if !discovery.notes.isEmpty {
            payload["notes"] = discovery.notes
        }

        let summaryNote: String
        if !verification.verified.isEmpty {
            summaryNote = "本地实测通过 \(verification.verified.count) 个片源订阅（已过滤 \(verification.rejected.count) 个无效链接）"
        } else if discovery.candidates.isEmpty {
            summaryNote = "暂未检索到公开聚合订阅链接"
        } else {
            summaryNote = "已校验 \(discovery.candidates.count) 个候选链接，均未通过格式/可用性检测"
        }

        return AIToolExecutionOutput(
            toolCallID: call.id,
            toolName: call.name,
            content: Self.encodeJSON(payload),
            summaryNote: summaryNote,
            cards: verification.verified.map(AIRichCard.sourceCandidate)
        )
    }

    private func runVerifySourceSubscriptions(
        model: AppModel,
        call: AIToolCall,
        args: [String: Any]
    ) async -> AIToolExecutionOutput {
        let rawURLs = Self.stringArrayArg(args["urls"])
        guard !rawURLs.isEmpty else {
            return AIToolExecutionOutput(
                toolCallID: call.id,
                toolName: call.name,
                content: #"{"error":"empty_urls"}"#,
                summaryNote: "未提供需要校验的订阅链接"
            )
        }

        var preRejected: [[String: String]] = []
        var sanitizedCandidates: [AIWebDiscoveryCandidate] = []
        var seen = Set<String>()

        let boundedURLs = Array(rawURLs.prefix(8))
        for raw in boundedURLs {
            guard let clean = AISourceURLSanitizer.sanitizePublicHTTPSURL(raw),
                  SourceSubscriptionURL.validate(clean) != nil else {
                preRejected.append([
                    "url": Self.redactedURLForLog(raw),
                    "reason": "链接不合规（仅允许不含账号凭据/Token 参数的公开 HTTPS 链接）"
                ])
                continue
            }
            if seen.insert(clean).inserted {
                sanitizedCandidates.append(
                    AIWebDiscoveryCandidate(url: clean, origin: "本地实测校验")
                )
            }
        }

        let verification = await verifyCandidates(
            sanitizedCandidates,
            model: model,
            maxVerified: 8
        )
        let allRejected = preRejected + verification.rejected

        let payload: [String: Any] = [
            "checked_count": boundedURLs.count,
            "verified_count": verification.verified.count,
            "rejected_count": allRejected.count,
            "verified": verification.verified.map { card in
                [
                    "url": card.url,
                    "name": card.suggestedName,
                    "usable_rule_count": card.usableRuleCount,
                    "format": card.formatSummary,
                    "sample_sites": card.sampleSiteNames,
                    "skipped_summary": card.skippedSummary ?? "",
                    "already_subscribed": card.alreadySubscribed
                ]
            },
            "rejected": allRejected
        ]

        let note = verification.verified.isEmpty
            ? "校验 \(boundedURLs.count) 个链接均未通过（已拦截明文 HTTP/失效/无在线源链接）"
            : "实测通过 \(verification.verified.count) 个订阅（拦截 \(allRejected.count) 个无效链接）"

        return AIToolExecutionOutput(
            toolCallID: call.id,
            toolName: call.name,
            content: Self.encodeJSON(payload),
            summaryNote: note,
            cards: verification.verified.map(AIRichCard.sourceCandidate)
        )
    }

    private func verifyCandidates(
        _ candidates: [AIWebDiscoveryCandidate],
        model: AppModel,
        maxVerified: Int
    ) async -> (verified: [AISourceCandidateCardData], rejected: [[String: String]]) {
        var verified: [AISourceCandidateCardData] = []
        var rejected: [[String: String]] = []
        var seenURLs = Set<String>()

        for candidate in candidates.prefix(10) {
            if verified.count >= maxVerified { break }
            try? Task.checkCancellation()
            if Task.isCancelled { break }

            guard let cleanURL = AISourceURLSanitizer.sanitizePublicHTTPSURL(candidate.url),
                  SourceSubscriptionURL.validate(cleanURL) != nil else {
                rejected.append(["url": Self.redactedURLForLog(candidate.url), "reason": "非公开 HTTPS 或包含敏感参数"])
                continue
            }
            guard seenURLs.insert(cleanURL).inserted else { continue }

            do {
                let preview: SourceSubscriptionPreview
                if let customPreviewer = subscriptionPreviewer {
                    preview = try await customPreviewer(cleanURL, candidate.title.isEmpty ? nil : candidate.title)
                } else {
                    preview = try await model.previewSourceSubscription(
                        cleanURL,
                        preferredName: candidate.title.isEmpty ? nil : candidate.title
                    )
                }

                guard preview.platformSupportedCount > 0 else {
                    rejected.append([
                        "url": cleanURL,
                        "reason": "未包含当前平台可用的在线片源（可能是纯 BT/RSS 或空目录）"
                    ])
                    continue
                }

                let formatSummary = Self.summarizeSubscriptionFormat(preview: preview, url: cleanURL)
                let sampleSites = Array(preview.report.rules.prefix(4).map(\.name))

                verified.append(
                    AISourceCandidateCardData(
                        url: preview.url,
                        suggestedName: preview.suggestedName,
                        usableRuleCount: preview.platformSupportedCount,
                        totalRuleCount: preview.report.rules.count,
                        formatSummary: formatSummary,
                        skippedSummary: preview.report.skippedSummary,
                        sampleSiteNames: sampleSites,
                        discoveryOrigin: candidate.origin,
                        alreadySubscribed: preview.alreadySubscribed
                    )
                )
            } catch {
                let reason = (error as? any LocalizedError)?.errorDescription ?? error.localizedDescription
                rejected.append(["url": cleanURL, "reason": String(reason.prefix(120))])
            }
        }

        return (verified, rejected)
    }

    private static func summarizeSubscriptionFormat(preview: SourceSubscriptionPreview, url: String) -> String {
        let rules = preview.report.rules
        if url.lowercased().contains("index.json") || rules.contains(where: { $0.factoryId.lowercased().contains("kazumi") }) {
            return "Kazumi 规则仓"
        }
        if rules.contains(where: { $0.factoryId.lowercased().contains("maccms") }) {
            return "MacCMS / 苹果 CMS"
        }
        if rules.contains(where: { $0.factoryId.lowercased().contains("animeko") || $0.factoryId.lowercased().contains("web-selector") }) {
            return "Animeko 在线源"
        }
        return "Doki 聚合源"
    }

    private func runDiagnoseSubjectSources(
        model: AppModel,
        call: AIToolCall,
        args: [String: Any]
    ) async -> AIToolExecutionOutput {
        let query = (args["query"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let subject = await resolveTargetSubject(model: model, args: args)
        let subjectTitle = subject?.title
            ?? (query?.isEmpty == false ? query! : nil)
            ?? "当前作品"

        let totalSubscriptions = model.sourceSubscriptions.count
        let enabledSubscriptions = model.sourceSubscriptions.filter(\.enabled)
        let subscriptionErrors = model.sourceSubscriptions.compactMap { sub -> String? in
            guard let err = sub.lastError, !err.isEmpty else { return nil }
            return "\(sub.name)：\(err)"
        }
        let activeRules = model.onlineRules.filter { $0.supported && model.isOnlineRuleEnabled($0.id) }
        let disabledCount = model.onlineRules.count - activeRules.count

        // Inspect real episode audit statuses ONLY when the current audit belongs to this subject.
        let auditMatchesSubject = subject.map { subj in
            model.sourceAuditKey?.hasPrefix("\(subj.id)|") == true
        } ?? false
        var availableCount = 0
        var notFoundCount = 0
        var timeoutOrRateLimitCount = 0
        var failedCount = 0
        var failingSiteReasons: [String] = []

        if auditMatchesSubject {
            for rule in activeRules {
                guard let check = model.episodeSourceChecks[rule.id] else { continue }
                switch check.status {
                case .played, .ready, .sampled:
                    availableCount += 1
                case .noSearchResults, .nameNeedsConfirmation, .seasonConflict, .episodeUnmapped, .ambiguous:
                    notFoundCount += 1
                case .timedOut, .rateLimited:
                    timeoutOrRateLimitCount += 1
                    if failingSiteReasons.count < 3 {
                        failingSiteReasons.append("\(rule.name)（\(check.status == .timedOut ? "超时" : "限流")）")
                    }
                case .searchFailed, .mediaFailed, .failed:
                    failedCount += 1
                    if failingSiteReasons.count < 3 {
                        let msg = check.reason.isEmpty ? check.status.label : check.reason
                        failingSiteReasons.append("\(rule.name)（\(msg)）")
                    }
                case .untested, .checking, .unsupported, .disabled:
                    break
                }
            }
        }

        // Also check historical sourceHealth if no active episode audit exists yet.
        let unhealthyRulesCount = activeRules.filter { rule in
            guard let h = model.sourceHealth[rule.id] else { return false }
            return h.qualityScore() < 0.25
        }.count

        let keywords = subject.map(Self.buildAlternativeSearchKeywords(for:)) ?? []
        let severity: AISourceDoctorCardData.Severity
        let headline: String
        let detail: String

        if model.onlineRules.isEmpty {
            severity = .missingSubscriptions
            headline = "尚未添加片源订阅"
            detail = "Doki 开源版本不内置任何站点规则。你可以直接点下方「帮我找新片源」联网检索并通过本地实测添加聚合订阅。"
        } else if activeRules.isEmpty {
            severity = .missingSubscriptions
            headline = "所有已安装站点均处于停用状态"
            detail = "当前共收录 \(model.onlineRules.count) 个片源，但全部被停用（\(disabledCount) 个）；请前往「设置 → 播放源」重新启用至少一个站点。"
        } else if availableCount > 0 {
            severity = .healthy
            headline = "检测到 \(availableCount) 个可用线路"
            var extra = "当前共启用 \(activeRules.count) 个在线站点，其中 \(availableCount) 个已确认可播。"
            if failedCount + timeoutOrRateLimitCount > 0 {
                extra += " 另有 \(failedCount + timeoutOrRateLimitCount) 个站点异常（\(failingSiteReasons.joined(separator: "、"))），建议优先切换健康线路。"
            }
            detail = extra
        } else if notFoundCount > 0 && notFoundCount * 2 >= activeRules.count && notFoundCount >= (timeoutOrRateLimitCount + failedCount) {
            severity = .warning
            headline = "现有站点大多未匹配到《\(subjectTitle)》"
            detail = "已有 \(notFoundCount)/\(activeRules.count) 个启用站点返回未找到，常见原因是站内片名缩写、季数写法不同或该片源未收录；建议先试一键「改词重搜」，或联网补充新的聚合订阅。"
        } else if timeoutOrRateLimitCount + failedCount > 0 {
            severity = .warning
            headline = "多个片源站点超时或解析失败"
            detail = "检测到 \(timeoutOrRateLimitCount) 个超时/限流、\(failedCount) 个解析/实播失败（\(failingSiteReasons.joined(separator: "、"))）。可尝试改词重搜、检查网络代理，或联网补充更稳的聚合订阅。"
        } else if !subscriptionErrors.isEmpty {
            severity = .warning
            headline = "部分片源订阅刷新失败"
            detail = "共 \(totalSubscriptions) 个订阅（启用 \(enabledSubscriptions.count) 个），异常：\(subscriptionErrors.prefix(2).joined(separator: "；"))。建议刷新订阅或寻找替代源。"
        } else {
            severity = .warning
            headline = "当前启用 \(activeRules.count) 个片源，尚未完成本集探测"
            var msg = "如果《\(subjectTitle)》直接开播搜不到或匹配错季，建议直接点下方推荐关键词「改词重搜」强制用更精准词搜索。"
            if unhealthyRulesCount > 0 {
                msg += "（历史健康度较低站点：\(unhealthyRulesCount) 个）"
            }
            detail = msg
        }

        let doctorCard = AISourceDoctorCardData(
            subjectID: subject?.id,
            subjectTitle: subjectTitle,
            severity: severity,
            headline: headline,
            detail: detail,
            activeRuleCount: activeRules.count,
            availableCount: availableCount,
            failedCount: failedCount + timeoutOrRateLimitCount + notFoundCount,
            suggestedKeywords: Array(keywords.prefix(4)),
            canTriggerSourceSearch: true
        )

        let payload: [String: Any] = [
            "subject_id": subject?.id ?? "",
            "subject_title": subjectTitle,
            "severity": severity.rawValue,
            "headline": headline,
            "detail": detail,
            "subscription_count": totalSubscriptions,
            "active_rule_count": activeRules.count,
            "available_count": availableCount,
            "not_found_count": notFoundCount,
            "timeout_or_rate_limit_count": timeoutOrRateLimitCount,
            "failed_count": failedCount,
            "subscription_errors": subscriptionErrors,
            "last_playback_error": model.automaticPlaybackError ?? "",
            "suggested_keywords": doctorCard.suggestedKeywords
        ]

        return AIToolExecutionOutput(
            toolCallID: call.id,
            toolName: call.name,
            content: Self.encodeJSON(payload),
            summaryNote: "片源医生：\(headline)",
            cards: [.sourceDoctor(doctorCard)]
        )
    }

    public static func buildAlternativeSearchKeywords(for subject: Subject) -> [String] {
        var candidates: [String] = []
        var seen = Set<String>()

        func push(_ raw: String) {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.count >= 2, trimmed.count <= 36 else { return }
            let key = trimmed.lowercased()
            if seen.insert(key).inserted {
                candidates.append(trimmed)
            }
        }

        let title = subject.title.trimmingCharacters(in: .whitespacesAndNewlines)
        // 1. Strip season/part suffixes like " 第二季" / " Season 2" / " Part 2" / " 第2期"
        let seasonPattern = #"(?i)\s*(第[一二三四五六七八九十0-9]+[季期部]|season\s*\d+|part\s*\d+|cour\s*\d+|s\d+|2nd\s*season|3rd\s*season|\d+期)\s*$"#
        if let regex = try? NSRegularExpression(pattern: seasonPattern) {
            let stripped = regex.stringByReplacingMatches(
                in: title,
                range: NSRange(title.startIndex..<title.endIndex, in: title),
                withTemplate: ""
            ).trimmingCharacters(in: .whitespacesAndNewlines)
            if stripped != title {
                push(stripped)
            }
        }

        // 2. Main title before subtitle separators (`：` / `:` / ` - ` / `～` / `~`)
        for sep in ["：", ":", " - ", "—", "～", "~", "（", "("] {
            if let range = title.range(of: sep) {
                let prefix = String(title[..<range.lowerBound])
                if prefix.count >= 2 && prefix != title {
                    push(prefix)
                }
            }
        }

        // 3. Aliases (prefer shorter Chinese/common nicknames)
        if let aliases = subject.aliases {
            for alias in aliases.sorted(by: { $0.count < $1.count }).prefix(3) {
                push(alias)
            }
        }

        // 4. Original Japanese/foreign title
        if !subject.originalTitle.isEmpty && subject.originalTitle != title {
            push(subject.originalTitle)
        }

        // 5. Fallback to full title if nothing else was generated
        if candidates.isEmpty {
            push(title)
        }
        return Array(candidates.prefix(4))
    }

    // MARK: - Batch 5: Creative Anime Tools (Roadmap, Cast Overlap, Taste Picks, Memory, Review Draft, Report)

    private func resolveTargetSubject(model: AppModel, args: [String: Any]) async -> Subject? {
        // Strict target precedence: explicit subject_id -> explicit query -> activePageContext (.subject / .player).
        var subjectID = Self.canonicalSubjectID(args["subject_id"] as? String)
        let queryText = (args["query"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if subjectID == nil, !queryText.isEmpty {
            var hits = await fetchSubjects(model: model, query: queryText, limit: 5)
            var matched = Self.bestSubjectMatch(in: hits, query: queryText)
            if matched == nil {
                let cleaned = Self.cleanSearchQuery(queryText)
                if !cleaned.isEmpty && cleaned != queryText {
                    hits = await fetchSubjects(model: model, query: cleaned, limit: 5)
                    matched = Self.bestSubjectMatch(in: hits, query: cleaned)
                }
            }
            if let first = matched {
                model.catalogSubjects[first.id] = model.catalogSubjects[first.id] ?? first
                subjectID = first.id
            }
            if subjectID == nil, !model.usesFixtures {
                if let local = Self.bestSubjectMatch(in: Array(model.catalogSubjects.values), query: queryText) {
                    subjectID = local.id
                }
            }
        }
        if subjectID == nil && queryText.isEmpty {
            switch model.ai.activePageContext {
            case .subject(let id, _, _, _, _, _, _, _, _):
                subjectID = id
            case .player(let id, _, _, _, _, _, _):
                subjectID = id
            default:
                break
            }
        }
        guard let subjectID, !subjectID.isEmpty else { return nil }
        if let existing = model.subject(id: subjectID) {
            return existing
        }
        if !model.usesFixtures, let bgmID = Self.parseBangumiID(subjectID),
           let raw = try? await model.catalogClient.subject(bgmID, force: false) {
            model.mergeCatalog(raw)
            return model.subject(id: "bgm-\(raw.id)") ?? raw.subject()
        }
        return nil
    }

    private func runGetSeriesRoadmap(
        model: AppModel,
        call: AIToolCall,
        args: [String: Any],
        allowLibrary: Bool,
        allowProgress: Bool
    ) async -> AIToolExecutionOutput {
        guard let subject = await resolveTargetSubject(model: model, args: args) else {
            return AIToolExecutionOutput(toolCallID: call.id, toolName: call.name, content: #"{"error":"subject_not_found"}"#)
        }
        if !model.usesFixtures && model.series(for: subject.id).count <= 1 {
            await model.loadSeries(subject.id, more: false)
        }
        var items = model.series(for: subject.id)
        if items.isEmpty {
            items = [subject]
        }
        // Long franchises (Fate / Monogatari / Gundam / Conan) exceed 8 entries; keep up to 24.
        let maxSteps = 24
        let shownItems = Array(items.prefix(maxSteps))

        // Resolve relation labels from Bangumi's explicit relation graph (正传/续集/前传/剧场版/衍生…).
        var relationLabels: [String: String] = [:]
        if !model.usesFixtures, let rootBGM = Self.parseBangumiID(subject.id), rootBGM > 0 {
            let rootRelations = (try? await model.catalogClient.relations(rootBGM)) ?? []
            for rel in rootRelations where rel.type == 2 {
                relationLabels["bgm-\(rel.id)"] = rel.relation
            }
            if relationLabels.isEmpty {
                // Fallback: inspect each item's relations to locate the root or a parent relation.
                for item in shownItems where item.id != subject.id {
                    guard let bgm = Self.parseBangumiID(item.id), bgm > 0,
                          let rels = try? await model.catalogClient.relations(bgm) else { continue }
                    if let direct = rels.first(where: { $0.type == 2 && $0.id == rootBGM }) {
                        // Bangumi `/v0/subjects/{item}/subjects` expresses root's relation to item;
                        // invert directional labels so Season 2 is labeled "续集", not "前传".
                        relationLabels[item.id] = Self.invertedRelationLabel(direct.relation)
                    }
                }
            }
        }
        let seasonIDs = Set(model.seasonSeries(for: subject.id).map(\.id))

        let steps: [AISeriesRoadmapCardData.Step] = shownItems.map { item in
            let status: AISeriesRoadmapCardData.WatchStatus
            if !allowLibrary {
                status = .unwatched
            } else {
                let follow = model.resolvedFollowState(for: item.id)
                let watchedCount = allowProgress ? model.aiWatchedEpisodeCount(for: item.id) : 0
                if !model.hasCollection(for: item) {
                    if watchedCount > 0 {
                        status = (item.totalEpisodes > 0 && watchedCount >= item.totalEpisodes) ? .completed : .watching
                    } else {
                        status = .unwatched
                    }
                } else {
                    switch follow {
                    case .completed: status = .completed
                    case .watching: status = .watching
                    case .planned: status = .planned
                    default: status = .unwatched
                    }
                }
            }
            let relationLabel: String
            if item.id == subject.id {
                relationLabel = "当前作品"
            } else if let rel = relationLabels[item.id], !rel.isEmpty {
                relationLabel = rel
            } else if item.isFilm {
                relationLabel = "剧场版"
            } else if !seasonIDs.isEmpty && !seasonIDs.contains(item.id) {
                relationLabel = "衍生 / 番外"
            } else {
                relationLabel = "正传"
            }
            let episodeText = item.totalEpisodes > 0 ? "共 \(item.totalEpisodes) 话" : nil
            let note = [relationLabel, episodeText].compactMap { $0 }.joined(separator: " · ")
            return AISeriesRoadmapCardData.Step(
                id: item.id,
                title: item.title,
                year: item.year > 0 ? item.year : nil,
                note: note,
                status: status,
                posterURL: item.preferredCardPosterURL?.absoluteString
            )
        }

        let card = AISeriesRoadmapCardData(seriesTitle: subject.title, steps: steps)
        let jsonSteps = steps.map { [
            "id": $0.id,
            "title": $0.title,
            "year": $0.year ?? 0,
            "relation": $0.note ?? "",
            "status": $0.status.badgeText
        ] }
        let truncatedNote = items.count > maxSteps ? "（共 \(items.count) 部，已列出前 \(maxSteps) 部）" : ""
        return AIToolExecutionOutput(
            toolCallID: call.id,
            toolName: call.name,
            content: Self.encodeJSON([
                "series_title": subject.title,
                "total_count": items.count,
                "count": steps.count,
                "steps": jsonSteps
            ]),
            summaryNote: "已梳理《\(subject.title)》系列路线图 · \(steps.count) 部\(truncatedNote)",
            cards: [.seriesRoadmap(card)]
        )
    }

    private func runGetCastOverlap(
        model: AppModel,
        call: AIToolCall,
        args: [String: Any],
        allowLibrary: Bool
    ) async -> AIToolExecutionOutput {
        guard allowLibrary else {
            return AIToolExecutionOutput(
                toolCallID: call.id,
                toolName: call.name,
                content: #"{"error":"library_access_disabled","message":"用户已关闭追番台账访问权限，无法比对已看作品交集。"}"#,
                summaryNote: "追番台账权限已关闭"
            )
        }
        guard let subject = await resolveTargetSubject(model: model, args: args) else {
            return AIToolExecutionOutput(toolCallID: call.id, toolName: call.name, content: #"{"error":"subject_not_found"}"#)
        }
        if !model.usesFixtures && (model.characterCredits[subject.id]?.isEmpty ?? true) {
            await model.loadCredits(subject.id)
        }

        let userEntries = model.libraryEntries(filter: .all, sort: .activity)
        let userSubjectsByID: [String: Subject] = Dictionary(
            uniqueKeysWithValues: userEntries
                .filter { $0.subject.id != subject.id && ($0.follow == .completed || $0.follow == .watching || $0.follow == .paused) }
                .map { ($0.subject.id, $0.subject) }
        )
        guard !userSubjectsByID.isEmpty else {
            return AIToolExecutionOutput(
                toolCallID: call.id,
                toolName: call.name,
                content: Self.encodeJSON([
                    "subject": subject.title,
                    "overlaps": [],
                    "note": "用户追番台账为空，暂无可比对的已看作品。"
                ]),
                summaryNote: "追番台账为空，暂无羁绊交集"
            )
        }

        // Collect unique top VAs & key staff (bounded to 5 people so lookups stay snappy).
        var people: [(id: Int, name: String, role: String)] = []
        var seenPerson = Set<Int>()
        for char in (model.characterCredits[subject.id] ?? []).prefix(8) {
            if let actor = char.actors?.first, seenPerson.insert(actor.id).inserted {
                people.append((actor.id, actor.name, "声优（饰 \(char.name)）"))
                if people.count >= 4 { break }
            }
        }
        for staff in (model.staffCredits[subject.id] ?? []).prefix(4) {
            if seenPerson.insert(staff.id).inserted {
                let role = staff.relation?.isEmpty == false ? staff.relation! : "制作人员"
                people.append((staff.id, staff.name, role))
                if people.count >= 5 { break }
            }
        }

        let overlaps: [AICastOverlapCardData.OverlapItem] = await withTaskGroup(
            of: (Int, AICastOverlapCardData.OverlapItem?).self
        ) { group in
            for (index, person) in people.enumerated() {
                let personID = person.id
                let personName = person.name
                let personRole = person.role
                group.addTask {
                    let item = await self.loadCastOverlapItem(
                        model: model,
                        personID: personID,
                        personName: personName,
                        roleLabel: personRole,
                        userSubjectsByID: userSubjectsByID
                    )
                    return (index, item)
                }
            }
            var ordered = Array<AICastOverlapCardData.OverlapItem?>(repeating: nil, count: people.count)
            for await (index, item) in group {
                ordered[index] = item
            }
            return ordered.compactMap { $0 }
        }

        let cards: [AIRichCard] = overlaps.isEmpty ? [] : [
            .castOverlap(AICastOverlapCardData(subjectTitle: subject.title, items: overlaps))
        ]
        return AIToolExecutionOutput(
            toolCallID: call.id,
            toolName: call.name,
            content: Self.encodeJSON([
                "subject": subject.title,
                "checked_people": people.count,
                "overlaps": overlaps.map { item in
                    [
                        "person": item.personName,
                        "role": item.roleLabel,
                        "shared_works": item.sharedWorks.map(\.title)
                    ]
                }
            ]),
            summaryNote: overlaps.isEmpty
                ? "暂未发现《\(subject.title)》与已看片单的重叠声优/Staff"
                : "发现 \(overlaps.count) 位声优/Staff 与你看过的番有羁绊",
            cards: cards
        )
    }

    private func loadCastOverlapItem(
        model: AppModel,
        personID: Int,
        personName: String,
        roleLabel: String,
        userSubjectsByID: [String: Subject]
    ) async -> AICastOverlapCardData.OverlapItem? {
        let creditModel = CreditDetailModel()
        await creditModel.load(model: model, id: personID, character: false, force: false)
        let shared: [AICastOverlapCardData.SharedWork] = creditModel.works
            .filter { userSubjectsByID[$0.id] != nil }
            .prefix(4)
            .map { AICastOverlapCardData.SharedWork(id: $0.id, title: $0.title) }
        guard !shared.isEmpty else { return nil }
        return AICastOverlapCardData.OverlapItem(
            personID: personID,
            personName: personName,
            roleLabel: roleLabel,
            sharedWorks: shared
        )
    }

    private func runGetTasteRecommendations(
        model: AppModel,
        call: AIToolCall,
        args: [String: Any],
        allowLibrary: Bool
    ) async -> AIToolExecutionOutput {
        let mood = (args["mood"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let limit = min(6, max(1, Self.intArg(args["limit"]) ?? 5))
        let profile = allowLibrary ? model.personalInterestProfile() : .empty
        let topTags = profile.likedTags.prefix(4).map(\.name)
        let dislikedTags = Set(profile.dislikedTags.prefix(6).map(\.name))

        let existingIDs: Set<String> = allowLibrary
            ? Set(model.libraryEntries(filter: .all, sort: .activity).map(\.subject.id))
            : []

        let moodTags = Self.mapMoodToBangumiTags(mood)
        if !mood.isEmpty && moodTags.isEmpty {
            return AIToolExecutionOutput(
                toolCallID: call.id,
                toolName: call.name,
                content: Self.encodeJSON([
                    "mood": mood,
                    "matched_tags": [],
                    "recommendations": [],
                    "hint": "未能将「\(mood)」映射到明确的 Bangumi 题材标签；请改传常见氛围/题材词（如 治愈/日常/悬疑/科幻/恋爱/热血），或改用 browse_anime_catalog 按明确标签筛选。"
                ]),
                summaryNote: "未匹配到「\(String(mood.prefix(12)))」对应标签"
            )
        }
        // Explicit mood/genre requests must override historical dislikedTags so asking for
        // e.g. "恋爱" does not discard 100% of matching candidates.
        let effectiveDislikedTags = dislikedTags.subtracting(moodTags)
        let queryTags: [String] = {
            if !moodTags.isEmpty { return moodTags }
            if !topTags.isEmpty { return Array(topTags.prefix(2)) }
            return ["日常", "治愈"]
        }()

        var candidates: [Subject] = []
        var seen = Set<String>()
        func addCandidates(_ list: [Subject]) {
            for s in list where seen.insert(s.id).inserted {
                let hasDisliked = !effectiveDislikedTags.isEmpty && s.genres.contains(where: { effectiveDislikedTags.contains($0) })
                if !hasDisliked {
                    candidates.append(s)
                }
            }
        }

        if model.usesFixtures {
            let matching = model.library.subjects.filter { s in
                queryTags.contains { tag in s.genres.contains { $0.contains(tag) } }
            }
            addCandidates(matching.isEmpty ? model.library.subjects : matching)
        } else {
            // 1. When no specific mood overrides, incorporate Doki's curated personal shelves first.
            if mood.isEmpty && allowLibrary {
                let personalSubjects = model.discoverPersonalShelves
                    .flatMap { $0.picks.compactMap { model.subject(id: $0.subjectID) } }
                addCandidates(personalSubjects)
            }

            // 2. Real tag-filtered, high-rated Bangumi discovery query (never keyword title search!).
            let primaryFilter = DiscoveryQuery.Filter(
                type: [2],
                nsfw: false,
                rating: [">=7.2"],
                rating_count: [">=100"],
                tag: queryTags
            )
            if let page = try? await model.catalogClient.discoverySearch(
                DiscoveryQuery(sort: "rank", filter: primaryFilter),
                offset: 0,
                limit: 30
            ) {
                addCandidates(page.data.map { $0.subject() })
            }

            // 3. Relax to single primary tag if multi-tag intersection was narrow.
            if candidates.filter({ !existingIDs.contains($0.id) }).count < limit, let firstTag = queryTags.first, queryTags.count > 1 {
                let relaxedFilter = DiscoveryQuery.Filter(
                    type: [2],
                    nsfw: false,
                    rating: [">=7.0"],
                    rating_count: [">=80"],
                    tag: [firstTag]
                )
                if let page = try? await model.catalogClient.discoverySearch(
                    DiscoveryQuery(sort: "rank", filter: relaxedFilter),
                    offset: 0,
                    limit: 30
                ) {
                    addCandidates(page.data.map { $0.subject() })
                }
            }
        }

        let sorted = candidates.sorted { ($0.rating ?? 0) > ($1.rating ?? 0) }
        // Never fall back to watched/followed works when the caller asked for fresh picks.
        let fresh = sorted.filter { !existingIDs.contains($0.id) }.prefix(limit)
        let chosen = Array(fresh)

        var cards: [AIRichCard] = []
        var items: [[String: Any]] = []
        let moodLabel = mood.isEmpty ? queryTags.joined(separator: "/") : mood
        for s in chosen {
            model.catalogSubjects[s.id] = model.catalogSubjects[s.id] ?? s
            var entry: [String: Any] = [
                "id": s.id,
                "title": s.title,
                "year": s.year,
                "total_episodes": s.totalEpisodes,
                "genres": Array(s.genres.prefix(5))
            ]
            if let r = s.rating { entry["rating"] = r }
            if !s.synopsis.isEmpty { entry["synopsis"] = String(s.synopsis.prefix(160)) }
            items.append(entry)
            cards.append(.subject(AISubjectCardData(
                id: s.id,
                title: s.title,
                originalTitle: s.originalTitle.isEmpty ? nil : s.originalTitle,
                subtitle: s.genres.prefix(2).joined(separator: " · "),
                posterURL: s.preferredCardPosterURL?.absoluteString,
                rating: s.rating,
                year: s.year > 0 ? s.year : nil,
                totalEpisodes: s.totalEpisodes > 0 ? s.totalEpisodes : nil,
                section: .recommendation,
                groupLabel: moodLabel
            )))
        }

        var tastePayload: [String: Any] = [
            "mood": mood,
            "matched_tags": queryTags,
            "liked_tags": topTags,
            "disliked_tags": Array(effectiveDislikedTags),
            "library_filter_applied": allowLibrary,
            "recommendations": items
        ]
        if items.isEmpty {
            tastePayload["hint"] = allowLibrary
                ? "没有找到未看过的高分匹配作品；可换一个氛围词或题材，切勿把已看/在追作品当成新推荐。"
                : "没有找到符合该题材的高分匹配作品；可换一个氛围词或题材再试。"
        }
        let tasteSummaryNote = allowLibrary
            ? "已按「\(queryTags.joined(separator: "/"))」高分筛选 \(cards.count) 部未看佳作"
            : "已按「\(queryTags.joined(separator: "/"))」高分筛选 \(cards.count) 部佳作"
        return AIToolExecutionOutput(
            toolCallID: call.id,
            toolName: call.name,
            content: Self.encodeJSON(tastePayload),
            summaryNote: tasteSummaryNote,
            cards: cards
        )
    }

    private func runSaveUserMemory(
        model: AppModel,
        call: AIToolCall,
        args: [String: Any],
        expectedScope: String
    ) -> AIToolExecutionOutput {
        guard !Task.isCancelled else {
            return AIToolExecutionOutput(toolCallID: call.id, toolName: call.name, content: #"{"error":"cancelled"}"#)
        }
        let content = (args["content"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let category = (args["category"] as? String ?? "口味偏好").trimmingCharacters(in: .whitespacesAndNewlines)
        let personaOnly = (args["persona_only"] as? Bool) ?? false
        let scopeGuard = expectedScope.isEmpty ? nil : expectedScope
        let sourceHint: String = {
            switch model.ai.activePageContext {
            case .subject(_, let title, _, _, _, _, _, _, _),
                 .player(_, let title, _, _, _, _, _):
                return "聊《\(title)》时记住"
            case .studio(_, _, let name, _),
                 .credit(_, _, let name, _, _):
                return "聊「\(name)」时记住"
            default:
                return "聊天中记住"
            }
        }()
        guard let saved = model.ai.addOrUpdateMemory(
            content: content,
            category: category,
            personaID: personaOnly ? model.ai.activePersona.id : nil,
            sourceHint: sourceHint,
            expectedScope: scopeGuard
        ) else {
            return AIToolExecutionOutput(toolCallID: call.id, toolName: call.name, content: #"{"error":"empty_memory"}"#)
        }
        return AIToolExecutionOutput(
            toolCallID: call.id,
            toolName: call.name,
            content: Self.encodeJSON(["ok": true, "id": saved.id, "category": saved.category, "content": saved.content]),
            summaryNote: "已记下羁绊记忆：「\(String(saved.content.prefix(18)))」"
        )
    }

    private func runDraftBangumiReview(
        model: AppModel,
        call: AIToolCall,
        args: [String: Any]
    ) async -> AIToolExecutionOutput {
        let rawDraft = (args["draft_text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawDraft.isEmpty else {
            return AIToolExecutionOutput(toolCallID: call.id, toolName: call.name, content: #"{"error":"empty_draft"}"#)
        }
        let subject = await resolveTargetSubject(model: model, args: args)
        let rawSubjectID = (args["subject_id"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let validatedRawID = Self.parseBangumiID(rawSubjectID).map { "bgm-\($0)" } ?? ""
        let subjectID = subject?.id ?? validatedRawID
        // Without a resolved subject ID the "一键填入短评框" card cannot open the editor,
        // so return a clear tool error instead of rendering a dead button.
        guard !subjectID.isEmpty else {
            return AIToolExecutionOutput(
                toolCallID: call.id,
                toolName: call.name,
                content: #"{"error":"subject_not_found","hint":"未在站内定位到该番剧，请先用 search_anime_entities 换更精准的核心词/原名搜索，再调用 draft_bangumi_review 传入正确的 subject_id。"}"#,
                summaryNote: "未定位到番剧，无法生成可回填的短评草稿"
            )
        }
        let subjectTitle = subject?.title ?? (args["query"] as? String ?? "这部作品")
        let suggestedRate = Self.intArg(args["suggested_rate"]).map { max(1, min(10, $0)) }
        let tags = ((args["tags"] as? [String]) ?? []).prefix(4).map { String($0.prefix(16)) }
        let clampedDraft = String(rawDraft.prefix(380))

        let card = AIReviewDraftCardData(
            subjectID: subjectID,
            subjectTitle: subjectTitle,
            suggestedRate: suggestedRate,
            draftText: clampedDraft,
            tags: tags
        )
        return AIToolExecutionOutput(
            toolCallID: call.id,
            toolName: call.name,
            content: Self.encodeJSON([
                "subject_id": subjectID,
                "subject_title": subjectTitle,
                "char_count": clampedDraft.count,
                "draft_text": clampedDraft
            ]),
            summaryNote: "已生成《\(subjectTitle)》Bangumi 短评草稿（\(clampedDraft.count)/380 字）",
            cards: [.reviewDraft(card)]
        )
    }

    /// Role prominence weight used to rank representative works for a person/character.
    /// Starring roles (`主角`) and core creators rank above supporting (`配角`) and cameos (`客串`).
    public nonisolated static func creditRoleWeight(for roles: [String]) -> Double {
        if roles.contains(where: {
            $0.contains("主角") || $0.contains("导演") || $0.contains("监督") || $0.contains("原作") || $0.contains("系列构成")
        }) {
            return 1.0
        }
        if roles.contains(where: {
            $0.contains("配角") || $0.contains("声优") || $0.contains("配音") || $0.contains("饰") || $0.contains("人物设定") || $0.contains("动画制作")
        }) {
            return 0.45
        }
        if roles.isEmpty {
            return 0.30
        }
        return 0.15
    }

    /// Orders candidate works before bounded metadata enrichment:
    /// 1) Starring / lead roles first (so prolific voice actors don't lose iconic hits to cameos),
    /// 2) Already-enriched local subjects kept at the front (zero extra network cost),
    /// 3) Within un-enriched starring works, interleave newer and classic IDs so 2015–2020
    ///    breakout series are not starved by recent announcements.
    public nonisolated static func prioritizeCreditWorksForEnrichment(
        _ works: [Subject],
        rolesBySubjectID: [String: [String]]
    ) -> [Subject] {
        let starring = works.filter { creditRoleWeight(for: rolesBySubjectID[$0.id] ?? []) >= 0.99 }
        let supporting = works.filter {
            let w = creditRoleWeight(for: rolesBySubjectID[$0.id] ?? [])
            return w >= 0.40 && w < 0.99
        }
        let minor = works.filter { creditRoleWeight(for: rolesBySubjectID[$0.id] ?? []) < 0.40 }

        func spreadByEra(_ group: [Subject]) -> [Subject] {
            let enriched = group
                .filter { CreditDetailModel.audienceCount(for: $0) > 0 }
                .sorted { CreditDetailModel.audienceCount(for: $0) > CreditDetailModel.audienceCount(for: $1) }
            let unenriched = group
                .filter { CreditDetailModel.audienceCount(for: $0) == 0 }
                .sorted { $0.bgmSubjectId > $1.bgmSubjectId }
            guard unenriched.count > 2 else { return enriched + unenriched }
            // Interleave newer and older halves so both classic franchises and recent hits get fetched.
            let mid = unenriched.count / 2
            let newer = Array(unenriched[..<mid])
            let older = Array(unenriched[mid...].reversed())
            var interleaved: [Subject] = []
            interleaved.reserveCapacity(unenriched.count)
            let maxLen = max(newer.count, older.count)
            for i in 0..<maxLen {
                if i < newer.count { interleaved.append(newer[i]) }
                if i < older.count { interleaved.append(older[i]) }
            }
            return enriched + interleaved
        }

        return spreadByEra(starring) + spreadByEra(supporting) + spreadByEra(minor)
    }

    /// Ranks a person/character's works primarily by role-weighted Bangumi follower count
    /// (`collected + watching + wish`, fallback `ratingCount`), with rating and year as tiebreakers.
    public nonisolated static func rankCreditRepresentativeWorks(
        _ works: [Subject],
        rolesBySubjectID: [String: [String]]
    ) -> [Subject] {
        works.sorted { lhs, rhs in
            let lWeight = creditRoleWeight(for: rolesBySubjectID[lhs.id] ?? [])
            let rWeight = creditRoleWeight(for: rolesBySubjectID[rhs.id] ?? [])
            let lAudience = Double(CreditDetailModel.audienceCount(for: lhs))
            let rAudience = Double(CreditDetailModel.audienceCount(for: rhs))
            let lScore = lAudience * lWeight
            let rScore = rAudience * rWeight
            if lScore != rScore { return lScore > rScore }
            if lWeight != rWeight { return lWeight > rWeight }
            if (lhs.rating ?? 0) != (rhs.rating ?? 0) {
                return (lhs.rating ?? 0) > (rhs.rating ?? 0)
            }
            return lhs.year > rhs.year
        }
    }

    /// Normalizes a series title to deduplicate sequel seasons / movies in representative work cards
    /// (e.g. "摇曳露营△ 第二季" and "摇曳露营△ 第四季" collapse to "摇曳露营△").
    public nonisolated static func seriesDedupKey(for title: String) -> String {
        var s = (title.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? title)
            .lowercased()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let patterns = [
            #"\s*第[一二三四五六七八九十\d]+[季期部章卷].*$"#,
            #"\s*(season\s*\d+|\d+(st|nd|rd|th)\s*season).*$"#,
            #"\s*(剧场版|劇場版|ova|oad|sp|总集篇|總集篇|续篇|續篇|完结篇|完結篇|前篇|后篇|後篇|外传|外傳).*$"#,
            #"\s*[ⅱⅲⅳⅴⅵ]+$"#,
            #"\s+(ii|iii|iv|v|2|3|4|5)$"#
        ]
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) {
                let range = NSRange(s.startIndex..<s.endIndex, in: s)
                let stripped = regex.stringByReplacingMatches(in: s, options: [], range: range, withTemplate: "")
                    .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
                if stripped.count >= 2 {
                    s = stripped
                }
            }
        }
        return s
    }

    /// Picks up to `limit` representative works while preferring distinct franchises first,
    /// backfilling from remaining works only when a person/character has fewer distinct series.
    public nonisolated static func selectDiverseRepresentativeWorks(
        _ rankedWorks: [Subject],
        limit: Int
    ) -> [Subject] {
        guard limit > 0 else { return [] }
        var picked: [Subject] = []
        var overflow: [Subject] = []
        var seenSeries = Set<String>()
        for work in rankedWorks {
            let key = seriesDedupKey(for: work.title)
            if seenSeries.insert(key).inserted {
                picked.append(work)
                if picked.count >= limit { return picked }
            } else {
                overflow.append(work)
            }
        }
        for work in overflow where picked.count < limit {
            picked.append(work)
        }
        return picked
    }

    public nonisolated static func formattedAudienceLabel(_ count: Int) -> String? {
        guard count > 0 else { return nil }
        if count >= 10_000 {
            let wan = Double(count) / 10_000.0
            return String(format: "%.1f 万人追番", wan)
        }
        return "\(count) 人追番"
    }

    /// Fetches real Bangumi ratings & collection statistics for works returned by
    /// `/persons/{id}/subjects` (which omit rating/air date/collection counts) so
    /// representative work ranking by follower count is accurate.
    private static func enrichSubjectsWithRatings(
        _ works: [Subject],
        model: AppModel,
        limit: Int
    ) async -> [Subject] {
        guard !model.usesFixtures else { return works }
        let needsEnrichment = Array(
            works.prefix(limit).filter {
                $0.rating == nil || CreditDetailModel.audienceCount(for: $0) == 0
            }
        )
        guard !needsEnrichment.isEmpty else { return works }
        let client = model.catalogClient
        var fetchedRaw: [CatalogSubject] = []
        var fetched: [String: Subject] = [:]
        // Batch requests (max 6 concurrent) to avoid tripping Bangumi 429 rate limits.
        let batchSize = 6
        var idx = 0
        while idx < needsEnrichment.count {
            if Task.isCancelled { break }
            let slice = needsEnrichment[idx..<min(idx + batchSize, needsEnrichment.count)]
            idx += slice.count
            await withTaskGroup(of: (String, CatalogSubject?).self) { group in
                for work in slice {
                    guard let bgmID = parseBangumiID(work.id), bgmID > 0 else { continue }
                    group.addTask {
                        guard !Task.isCancelled,
                              let raw = try? await client.subject(bgmID, force: false) else {
                            return (work.id, nil)
                        }
                        return (work.id, raw)
                    }
                }
                for await (sid, raw) in group {
                    if let raw {
                        fetchedRaw.append(raw)
                        fetched[sid] = raw.subject()
                    }
                }
            }
        }
        if !fetchedRaw.isEmpty {
            model.mergeCatalog(fetchedRaw)
        }
        guard !fetched.isEmpty else { return works }
        return works.map { work in
            if let merged = model.catalogSubjects[work.id] {
                return merged
            }
            if let enriched = fetched[work.id] {
                return enriched
            }
            return work
        }
    }

    private func runGetWatchReport(
        model: AppModel,
        call: AIToolCall,
        args: [String: Any],
        allowLibrary: Bool
    ) -> AIToolExecutionOutput {
        guard allowLibrary else {
            return AIToolExecutionOutput(
                toolCallID: call.id,
                toolName: call.name,
                content: #"{"error":"library_access_disabled","message":"用户已关闭追番台账访问权限，无法生成宅力报告。"}"#,
                summaryNote: "追番台账权限已关闭"
            )
        }
        let periodTitle = (args["period_title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = (periodTitle?.isEmpty == false) ? periodTitle! : "个人宅力报告"

        let allCompleted = model.libraryEntries(filter: .completed, sort: .activity)
        let allWatching = model.libraryEntries(filter: .watching, sort: .activity)
        let allPlanned = model.libraryEntries(filter: .planned, sort: .activity)
        let profile = model.personalInterestProfile()

        // Detect an explicit time window from `period_title` so "本月/本周/今年" reports reflect
        // real recent activity timestamps instead of silently displaying all-time counts.
        let now = Date.now
        let cal = Calendar.current
        let windowCutoff: (date: Date, label: String)? = {
            if title.contains("本周") || title.contains("近7天") || title.contains("近七天") {
                return (now.addingTimeInterval(-7 * 86_400), "近 7 天")
            }
            if title.contains("本月") || title.contains("近30天") || title.contains("月度") {
                if let startOfMonth = cal.date(from: cal.dateComponents([.year, .month], from: now)) {
                    let cutoff = min(startOfMonth, now.addingTimeInterval(-30 * 86_400))
                    return (cutoff, "本月 / 近 30 天")
                }
                return (now.addingTimeInterval(-30 * 86_400), "近 30 天")
            }
            if title.contains("今年") || title.contains("本年") || title.contains("年度") {
                if let startOfYear = cal.date(from: cal.dateComponents([.year], from: now)) {
                    return (startOfYear, "今年")
                }
            }
            return nil
        }()

        func activityDate(for entry: LibraryEntry) -> Date? {
            let dates = [
                entry.activityAt > .distantPast ? entry.activityAt : nil,
                model.latestPosition(for: entry.subject.id)?.updatedAt,
                model.syncedCollectionRecords[entry.subject.id]?.updatedAt
            ].compactMap { $0 }
            return dates.max()
        }

        let completed: [LibraryEntry]
        let watching: [LibraryEntry]
        let planned = allPlanned
        let usedWindowFilter: Bool
        if let window = windowCutoff {
            let scopedCompleted = allCompleted.filter { entry in
                guard let ts = activityDate(for: entry) else { return false }
                return ts >= window.date
            }
            let scopedWatching = allWatching.filter { entry in
                guard let ts = activityDate(for: entry) else { return false }
                return ts >= window.date
            }
            if !scopedCompleted.isEmpty || !scopedWatching.isEmpty {
                completed = scopedCompleted
                watching = scopedWatching
                usedWindowFilter = true
            } else {
                completed = allCompleted
                watching = allWatching
                usedWindowFilter = false
            }
        } else {
            completed = allCompleted
            watching = allWatching
            usedWindowFilter = false
        }

        let validRates = model.accountCollectionRates.values.filter { $0 > 0 }
        let avgRate: Double? = validRates.isEmpty
            ? nil
            : Double(validRates.reduce(0, +)) / Double(validRates.count)

        var genreCounts: [String: Int] = [:]
        for entry in completed + watching {
            for g in entry.subject.genres.prefix(3) {
                genreCounts[g, default: 0] += 1
            }
        }
        let topGenres: [String] = {
            let fromProfile = profile.likedTags.prefix(4).map(\.name)
            if !fromProfile.isEmpty { return fromProfile }
            return genreCounts.sorted { $0.value > $1.value }.prefix(4).map(\.key)
        }()

        let highlights = (watching.prefix(2) + completed.prefix(2)).map { "《\($0.subject.title)》" }
        let headline: String
        if usedWindowFilter, let window = windowCutoff {
            if let firstGenre = topGenres.first {
                headline = "\(window.label)核心口味偏向「\(firstGenre)」，期间看过 \(completed.count) 部、在追 \(watching.count) 部（累计 \(allCompleted.count) 部）"
            } else {
                headline = "\(window.label)看过 \(completed.count) 部、在追 \(watching.count) 部（累计看过 \(allCompleted.count) 部）"
            }
        } else if let firstGenre = topGenres.first {
            headline = "核心基因偏向「\(firstGenre)」，累计看过 \(completed.count) 部、在追 \(watching.count) 部"
        } else {
            headline = "累计看过 \(completed.count) 部、在追 \(watching.count) 部、想看 \(planned.count) 部"
        }

        let card = AIWatchReportCardData(
            periodTitle: title,
            completedCount: completed.count,
            watchingCount: watching.count,
            plannedCount: planned.count,
            averageRating: avgRate,
            topGenres: topGenres,
            highlights: highlights,
            headline: headline
        )
        var reportPayload: [String: Any] = [
            "period_title": title,
            "window_applied": usedWindowFilter ? (windowCutoff?.label ?? "") : "all_time",
            "completed_count": completed.count,
            "watching_count": watching.count,
            "planned_count": planned.count,
            "all_time_completed_count": allCompleted.count,
            "all_time_watching_count": allWatching.count,
            "average_rating": avgRate as Any,
            "top_genres": topGenres,
            "highlights": highlights
        ]
        if windowCutoff != nil && !usedWindowFilter {
            reportPayload["note"] = "当前本地台账缺少该时间段内的精确更新时间，已回退展示累计统计数据，请如实向用户说明。"
        }
        return AIToolExecutionOutput(
            toolCallID: call.id,
            toolName: call.name,
            content: Self.encodeJSON(reportPayload),
            summaryNote: "已汇总\(title)",
            cards: [.watchReport(card)]
        )
    }

    // MARK: - HITL Action Proposal Tools

    private func runProposeCollectionUpdate(
        model: AppModel,
        call: AIToolCall,
        args: [String: Any]
    ) async -> AIToolExecutionOutput {
        guard let subject = await resolveTargetSubject(model: model, args: args) else {
            return AIToolExecutionOutput(
                toolCallID: call.id,
                toolName: call.name,
                content: #"{"error":"subject_not_found","hint":"未定位到具体番剧，请先传准确番名 query 或先搜索确认 subject_id。"}"#,
                summaryNote: "未定位到目标番剧"
            )
        }
        let rawState = (args["target_state"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let targetState: Subject.FollowState
        switch rawState {
        case "planned", "wish", "想看": targetState = .planned
        case "watching", "do", "在看": targetState = .watching
        case "completed", "collect", "已看", "看过": targetState = .completed
        case "paused", "on_hold", "onhold", "搁置": targetState = .paused
        case "dropped", "抛弃": targetState = .dropped
        default:
            return AIToolExecutionOutput(
                toolCallID: call.id,
                toolName: call.name,
                content: #"{"error":"invalid_target_state","hint":"target_state 必须是 planned / watching / completed / paused / dropped 之一。"}"#
            )
        }
        let rating = Self.intArg(args["rating"]).flatMap { (1...10).contains($0) ? $0 : nil }
        let comment = (args["comment"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanComment = (comment?.isEmpty == false) ? String(comment!.prefix(200)) : nil

        let currentlyCollected = model.hasCollection(for: subject)
        let currentState = model.resolvedFollowState(for: subject.id)
        let currentRate = model.accountCollectionRates[subject.id] ?? 0
        var beforeParts: [String] = [currentlyCollected ? "当前：\(currentState.title)" : "当前：未收藏"]
        if currentRate > 0 { beforeParts.append("\(currentRate) 分") }
        var afterParts: [String] = ["目标：\(targetState.title)"]
        if let rating { afterParts.append("\(rating) 分") }
        if let cleanComment { afterParts.append("评语「\(String(cleanComment.prefix(18)))」") }

        let proposal = AIActionProposalCardData(
            kind: .updateCollection,
            title: "修改追番状态 · 《\(subject.title)》",
            summary: rating != nil ? "设为「\(targetState.title)」并评分 \(rating!) 分" : "将追番状态设为「\(targetState.title)」",
            beforeSummary: beforeParts.joined(separator: " · "),
            afterSummary: afterParts.joined(separator: " · "),
            subjectID: subject.id,
            subjectTitle: subject.title,
            posterURL: subject.preferredCardPosterURL?.absoluteString,
            targetFollowStateRaw: targetState.rawValue,
            targetRating: rating,
            targetComment: cleanComment
        )
        return AIToolExecutionOutput(
            toolCallID: call.id,
            toolName: call.name,
            content: Self.encodeJSON([
                "proposal_emitted": true,
                "requires_user_confirmation": true,
                "subject_id": subject.id,
                "subject_title": subject.title,
                "before": proposal.beforeSummary ?? "",
                "after": proposal.afterSummary,
                "instruction": "已生成原生确认卡片，尚未实际修改数据；请在回复中简明告知用户点击卡片上的「确认执行」即可生效（支持撤销）。"
            ]),
            summaryNote: "已生成修改提案：《\(subject.title)》→ \(targetState.title)",
            cards: [.actionProposal(proposal)]
        )
    }

    private func runProposeEpisodeProgress(
        model: AppModel,
        call: AIToolCall,
        args: [String: Any]
    ) async -> AIToolExecutionOutput {
        guard let subject = await resolveTargetSubject(model: model, args: args) else {
            return AIToolExecutionOutput(
                toolCallID: call.id,
                toolName: call.name,
                content: #"{"error":"subject_not_found","hint":"未定位到具体番剧，请传准确番名 query 或 subject_id。"}"#,
                summaryNote: "未定位到目标番剧"
            )
        }
        guard let upTo = Self.intArg(args["up_to_episode"]), upTo >= 1 else {
            return AIToolExecutionOutput(
                toolCallID: call.id,
                toolName: call.name,
                content: #"{"error":"invalid_episode","hint":"up_to_episode 必须是大于等于 1 的整数集号。"}"#
            )
        }
        if model.episodes(for: subject).isEmpty && !model.usesFixtures {
            await model.refreshSubjectMetadata(subject.id)
        }
        let allEps = model.episodes(for: subject)
        let targetEp = allEps.first(where: { $0.number == upTo })
            ?? allEps.last(where: { $0.number <= upTo })
            ?? allEps.last
        let watchedBefore = allEps.filter { model.isWatched($0) }.count
        let newlyMarkedCount = targetEp.map { ep in
            allEps.filter { $0.sort <= ep.sort && !model.isWatched($0) }.count
        } ?? upTo
        let resolvedNumber = targetEp?.number ?? upTo

        let proposal = AIActionProposalCardData(
            kind: .markEpisodeProgress,
            title: "更新观看进度 · 《\(subject.title)》",
            summary: "将第 1 话至第 \(resolvedNumber) 话标为已看（新增 \(newlyMarkedCount) 话）",
            beforeSummary: "当前已看 \(watchedBefore) 话",
            afterSummary: "标为已看至第 \(resolvedNumber) 话",
            subjectID: subject.id,
            subjectTitle: subject.title,
            posterURL: subject.preferredCardPosterURL?.absoluteString,
            targetUpToEpisodeNumber: resolvedNumber,
            targetEpisodeID: targetEp?.id
        )
        return AIToolExecutionOutput(
            toolCallID: call.id,
            toolName: call.name,
            content: Self.encodeJSON([
                "proposal_emitted": true,
                "requires_user_confirmation": true,
                "subject_id": subject.id,
                "subject_title": subject.title,
                "up_to_episode": resolvedNumber,
                "newly_marked_count": newlyMarkedCount,
                "instruction": "已生成进度确认卡片，尚未写入数据；请提示用户点击卡片「确认执行」（支持撤销）。"
            ]),
            summaryNote: "已生成进度提案：《\(subject.title)》至第 \(resolvedNumber) 话",
            cards: [.actionProposal(proposal)]
        )
    }

    private func runProposeStartPlayback(
        model: AppModel,
        call: AIToolCall,
        args: [String: Any]
    ) async -> AIToolExecutionOutput {
        guard let subject = await resolveTargetSubject(model: model, args: args) else {
            return AIToolExecutionOutput(
                toolCallID: call.id,
                toolName: call.name,
                content: #"{"error":"subject_not_found","hint":"未定位到具体番剧，请传准确番名 query 或 subject_id。"}"#,
                summaryNote: "未定位到目标番剧"
            )
        }
        let epNum = Self.intArg(args["episode_number"]).flatMap { $0 >= 1 ? $0 : nil }
        let afterText = epNum.map { "立即播放第 \($0) 话" } ?? "按续播/下一话规则立即起播"
        let proposal = AIActionProposalCardData(
            kind: .startPlayback,
            title: "立即播放 · 《\(subject.title)》",
            summary: afterText,
            beforeSummary: subject.year > 0 ? "\(subject.year) 年" : nil,
            afterSummary: afterText,
            subjectID: subject.id,
            subjectTitle: subject.title,
            posterURL: subject.preferredCardPosterURL?.absoluteString,
            targetEpisodeNumber: epNum
        )
        return AIToolExecutionOutput(
            toolCallID: call.id,
            toolName: call.name,
            content: Self.encodeJSON([
                "proposal_emitted": true,
                "requires_user_confirmation": true,
                "subject_id": subject.id,
                "subject_title": subject.title,
                "episode_number": epNum as Any,
                "instruction": "已生成起播确认卡片，请提示用户点击卡片按钮即可直接打开播放器。"
            ]),
            summaryNote: "已生成起播提案：《\(subject.title)》",
            cards: [.actionProposal(proposal)]
        )
    }

    private func runProposeAiringReminder(
        model: AppModel,
        call: AIToolCall,
        args: [String: Any]
    ) async -> AIToolExecutionOutput {
        guard let subject = await resolveTargetSubject(model: model, args: args) else {
            return AIToolExecutionOutput(
                toolCallID: call.id,
                toolName: call.name,
                content: #"{"error":"subject_not_found","hint":"未定位到具体番剧，请传准确番名 query 或 subject_id。"}"#,
                summaryNote: "未定位到目标番剧"
            )
        }
        let enabled = (args["enabled"] as? Bool) ?? true
        let currentEnabled = model.reminderOverrides[subject.id] ?? (model.resolvedFollowState(for: subject.id) == .watching)
        let proposal = AIActionProposalCardData(
            kind: .toggleReminder,
            title: "\(enabled ? "开启" : "关闭")开播提醒 · 《\(subject.title)》",
            summary: enabled ? "更新时在本机接收新番开播提醒" : "关闭这部番的本机开播提醒",
            beforeSummary: currentEnabled ? "当前：已开启" : "当前：已关闭",
            afterSummary: enabled ? "目标：开启提醒" : "目标：关闭提醒",
            subjectID: subject.id,
            subjectTitle: subject.title,
            posterURL: subject.preferredCardPosterURL?.absoluteString,
            targetReminderEnabled: enabled
        )
        return AIToolExecutionOutput(
            toolCallID: call.id,
            toolName: call.name,
            content: Self.encodeJSON([
                "proposal_emitted": true,
                "requires_user_confirmation": true,
                "subject_id": subject.id,
                "subject_title": subject.title,
                "enabled": enabled,
                "instruction": "已生成开播提醒确认卡片，请提示用户点击卡片「确认执行」（支持撤销）。"
            ]),
            summaryNote: "已生成提醒提案：《\(subject.title)》",
            cards: [.actionProposal(proposal)]
        )
    }

    private func runProposeMemoryChange(
        model: AppModel,
        call: AIToolCall,
        args: [String: Any]
    ) -> AIToolExecutionOutput {
        let op = (args["operation"] as? String ?? "add").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let content = (args["content"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let category = (args["category"] as? String ?? "口味偏好").trimmingCharacters(in: .whitespacesAndNewlines)
        let personaOnly = (args["persona_only"] as? Bool) ?? false
        let rawMemID = (args["memory_id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)

        let matchedExisting: AIMemoryRecord? = {
            if let rawMemID, !rawMemID.isEmpty, let byID = model.ai.memories.first(where: { $0.id == rawMemID }) {
                return byID
            }
            if !content.isEmpty {
                return model.ai.memories.first(where: { $0.content.localizedCaseInsensitiveContains(content) })
            }
            return nil
        }()

        let title: String
        let summary: String
        let beforeSummary: String?
        let afterSummary: String

        switch op {
        case "delete":
            guard let target = matchedExisting else {
                return AIToolExecutionOutput(
                    toolCallID: call.id,
                    toolName: call.name,
                    content: #"{"error":"memory_not_found","hint":"未在长期记忆库中匹配到要删除的条目。"}"#,
                    summaryNote: "未匹配到要删除的记忆"
                )
            }
            title = "删除羁绊记忆"
            summary = "移除「\(target.category)」记忆条目"
            beforeSummary = "原内容：\(target.content)"
            afterSummary = "操作：删除此记忆"
            let proposal = AIActionProposalCardData(
                kind: .updateMemory,
                title: title,
                summary: summary,
                beforeSummary: beforeSummary,
                afterSummary: afterSummary,
                memoryOperation: "delete",
                memoryID: target.id,
                memoryContent: target.content,
                memoryCategory: target.category,
                memoryPersonaID: target.personaID
            )
            return AIToolExecutionOutput(
                toolCallID: call.id,
                toolName: call.name,
                content: Self.encodeJSON([
                    "proposal_emitted": true,
                    "requires_user_confirmation": true,
                    "operation": "delete",
                    "memory_id": target.id,
                    "before": target.content
                ]),
                summaryNote: "已生成删除记忆提案",
                cards: [.actionProposal(proposal)]
            )

        case "update":
            guard !content.isEmpty else {
                return AIToolExecutionOutput(
                    toolCallID: call.id,
                    toolName: call.name,
                    content: #"{"error":"empty_content"}"#
                )
            }
            title = "更新羁绊记忆"
            summary = "更新「\(category.isEmpty ? "口味偏好" : category)」记忆"
            beforeSummary = matchedExisting.map { "原内容：\($0.content)" }
            afterSummary = "新内容：\(content)"
            let proposal = AIActionProposalCardData(
                kind: .updateMemory,
                title: title,
                summary: summary,
                beforeSummary: beforeSummary,
                afterSummary: afterSummary,
                memoryOperation: matchedExisting != nil ? "update" : "add",
                memoryID: matchedExisting?.id,
                memoryContent: content,
                memoryCategory: category.isEmpty ? (matchedExisting?.category ?? "口味偏好") : category,
                memoryPersonaID: personaOnly ? model.ai.activePersona.id : matchedExisting?.personaID
            )
            return AIToolExecutionOutput(
                toolCallID: call.id,
                toolName: call.name,
                content: Self.encodeJSON([
                    "proposal_emitted": true,
                    "requires_user_confirmation": true,
                    "operation": proposal.memoryOperation ?? "update",
                    "after": content
                ]),
                summaryNote: "已生成更新记忆提案",
                cards: [.actionProposal(proposal)]
            )

        default:
            guard !content.isEmpty else {
                return AIToolExecutionOutput(
                    toolCallID: call.id,
                    toolName: call.name,
                    content: #"{"error":"empty_content"}"#
                )
            }
            let effectiveCat = category.isEmpty ? "口味偏好" : category
            let proposal = AIActionProposalCardData(
                kind: .updateMemory,
                title: "新增羁绊记忆",
                summary: "记入「\(effectiveCat)」\(personaOnly ? "（仅当前看板娘）" : "（全局共享）")",
                beforeSummary: nil,
                afterSummary: content,
                memoryOperation: "add",
                memoryContent: content,
                memoryCategory: effectiveCat,
                memoryPersonaID: personaOnly ? model.ai.activePersona.id : nil
            )
            return AIToolExecutionOutput(
                toolCallID: call.id,
                toolName: call.name,
                content: Self.encodeJSON([
                    "proposal_emitted": true,
                    "requires_user_confirmation": true,
                    "operation": "add",
                    "after": content
                ]),
                summaryNote: "已生成新增记忆提案",
                cards: [.actionProposal(proposal)]
            )
        }
    }

    // MARK: - trace.moe Anime Scene Identification

    private func runIdentifyAnimeScene(
        model: AppModel,
        call: AIToolCall,
        args: [String: Any]
    ) async -> AIToolExecutionOutput {
        guard let latestUserImage = model.ai.messages.reversed().first(where: {
            $0.role == .user && $0.imageAttachment != nil
        })?.imageAttachment else {
            return AIToolExecutionOutput(
                toolCallID: call.id,
                toolName: call.name,
                content: #"{"error":"no_image_attached","hint":"当前对话中未找到用户发送的动画截图，请提醒用户先粘贴或选择一张动画截图再识番。"}"#,
                summaryNote: "未检测到图片附件"
            )
        }

        guard let imageData = Data(base64Encoded: latestUserImage.base64Data), !imageData.isEmpty else {
            return AIToolExecutionOutput(
                toolCallID: call.id,
                toolName: call.name,
                content: #"{"error":"invalid_image_data","hint":"图片附件解码失败，请提醒用户重新选择或粘贴动画截图。"}"#,
                summaryNote: "图片附件解码失败"
            )
        }
        let includeAdult = (args["include_adult"] as? Bool) ?? false
        let client = model.traceMoeClientOverride ?? AITraceMoeClient()
        let matches: [AITraceMoeMatch]
        do {
            matches = try await client.search(
                imageData: imageData,
                mimeType: latestUserImage.mimeType,
                includeAdult: includeAdult
            )
        } catch {
            return AIToolExecutionOutput(
                toolCallID: call.id,
                toolName: call.name,
                content: Self.encodeJSON([
                    "error": "tracemoe_failed",
                    "message": error.localizedDescription,
                    "hint": "trace.moe 暂时不可用，请基于视觉线索结合 web_search 或 get_subject_detail 谨慎作答。"
                ]),
                summaryNote: "trace.moe 识番失败"
            )
        }

        guard let top = matches.first else {
            return AIToolExecutionOutput(
                toolCallID: call.id,
                toolName: call.name,
                content: #"{"hits":[],"note":"trace.moe 未命中匹配画面，可能是非动画截图、同人图或裁剪过大。"}"#,
                summaryNote: "未命中动画画面"
            )
        }

        // Cross-match top hit against Bangumi catalog to emit an actionable Subject card.
        var matchedSubject: Subject?
        let titleCandidates = [top.titleNative, top.titleRomaji, top.titleEnglish]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        for query in titleCandidates {
            let hits = await fetchSubjects(model: model, query: query, limit: 6)
            let qKey = SubjectSearch.key(query)
            let exactHit = hits.first { hit in
                let origKey = SubjectSearch.key(hit.originalTitle)
                let titleKey = SubjectSearch.key(hit.title)
                return (!qKey.isEmpty && (origKey == qKey || titleKey == qKey))
            }
            if let best = exactHit ?? Self.bestSubjectMatch(in: hits, query: query) ?? hits.first {
                model.catalogSubjects[best.id] = model.catalogSubjects[best.id] ?? best
                matchedSubject = best
                break
            }
        }

        var cards: [AIRichCard] = []
        if let subject = matchedSubject {
            cards.append(.subject(AISubjectCardData(
                id: subject.id,
                title: subject.title,
                originalTitle: subject.originalTitle.isEmpty ? nil : subject.originalTitle,
                subtitle: top.episode.map { "第 \($0) 话 · \(top.formattedTimestamp)（相似度 \(top.similarityPercent)%）" }
                    ?? "\(top.formattedTimestamp)（相似度 \(top.similarityPercent)%）",
                posterURL: subject.preferredCardPosterURL?.absoluteString,
                rating: subject.rating,
                year: subject.year > 0 ? subject.year : nil,
                totalEpisodes: subject.totalEpisodes > 0 ? subject.totalEpisodes : nil,
                section: .detail
            )))
        }

        let topItems: [[String: Any]] = matches.prefix(3).map { hit in
            [
                "title_native": hit.titleNative ?? "",
                "title_romaji": hit.titleRomaji ?? "",
                "title_english": hit.titleEnglish ?? "",
                "preferred_title": hit.preferredTitle,
                "episode": hit.episode ?? "",
                "timestamp": hit.formattedTimestamp,
                "from_seconds": Int(hit.fromSeconds.rounded()),
                "similarity_percent": hit.similarityPercent
            ]
        }

        var payload: [String: Any] = [
            "hits": topItems,
            "confidence_warning": top.similarity < 0.85 ? "最高相似度低于 85%，可能是裁剪、滤镜或相似构图，请如实提示用户置信度不高。" : "",
            "instruction": "请清晰汇报命中的番剧名、集数、相似度与精确时间点（直接写纯文本 mm:ss 如 01:21 即可，严禁编造 doki://play 等自定义 Markdown 链接）。"
        ]
        if let subject = matchedSubject {
            payload["bangumi_subject_id"] = subject.id
            payload["bangumi_title"] = subject.title
        }

        let displayTitle = matchedSubject?.title ?? top.preferredTitle
        let epText = top.episode.map { " 第 \($0) 话" } ?? ""
        return AIToolExecutionOutput(
            toolCallID: call.id,
            toolName: call.name,
            content: Self.encodeJSON(payload),
            summaryNote: "识番命中：《\(displayTitle)》\(epText) \(top.formattedTimestamp)（\(top.similarityPercent)%）",
            cards: cards
        )
    }

    // MARK: - Local Player Scene Context (Subtitles + Danmaku)

    private func runGetPlayerSceneContext(
        model: AppModel,
        call: AIToolCall
    ) -> AIToolExecutionOutput {
        guard let snapshot = model.activePlayerSceneSnapshotProvider?() else {
            return AIToolExecutionOutput(
                toolCallID: call.id,
                toolName: call.name,
                content: #"{"available":false,"message":"当前没有活跃的播放器画面上下文；仅在播放器陪看模式中可读取附近字幕与弹幕。"}"#,
                summaryNote: "当前未在播放视频"
            )
        }

        func formatSec(_ sec: Int) -> String {
            let s = max(0, sec)
            let h = s / 3600
            let m = (s % 3600) / 60
            let r = s % 60
            return h > 0 ? String(format: "%d:%02d:%02d", h, m, r) : String(format: "%02d:%02d", m, r)
        }

        let hotspotLabels: [String] = snapshot.durationSeconds > 0
            ? snapshot.danmakuHotspotFractions.prefix(5).map { frac in
                formatSec(Int((frac * Double(snapshot.durationSeconds)).rounded()))
            }
            : []

        let payload: [String: Any] = [
            "available": true,
            "subject_id": snapshot.subjectID,
            "subject_title": snapshot.subjectTitle,
            "episode_label": snapshot.episodeLabel,
            "current_timestamp": formatSec(snapshot.currentTimeSeconds),
            "duration_timestamp": snapshot.durationSeconds > 0 ? formatSec(snapshot.durationSeconds) : "",
            "nearby_subtitles": Array(snapshot.nearbySubtitles.prefix(12)),
            "nearby_danmaku": Array(snapshot.nearbyDanmaku.prefix(24)),
            "top_danmaku_keywords": Array(snapshot.topDanmakuKeywords.prefix(8)),
            "danmaku_hotspot_timestamps": hotspotLabels,
            "instruction": "以上为纯本地读取的当前画面附近字幕与弹幕快照；若引用具体时间点，直接写出纯文本 `mm:ss` 格式（如 \(formatSec(snapshot.currentTimeSeconds))）即可，界面会自动在气泡底部渲染原生圆角跳转按钮，严禁自行编造 doki://play 等任何 Markdown 链接。仍须严守防剧透纪律，不剧透后续剧情。"
        ]
        let subCount = snapshot.nearbySubtitles.count
        let dmCount = snapshot.nearbyDanmaku.count
        return AIToolExecutionOutput(
            toolCallID: call.id,
            toolName: call.name,
            content: Self.encodeJSON(payload),
            summaryNote: "已读取 \(formatSec(snapshot.currentTimeSeconds)) 附近字幕 \(subCount) 条、弹幕 \(dmCount) 条"
        )
    }

    private static func isoWeekday(for date: Date, calendar: Calendar = .current) -> Int {
        let sysWeekday = calendar.component(.weekday, from: date)
        return sysWeekday == 1 ? 7 : sysWeekday - 1
    }

    private static func localDayString(for date: Date, calendar: Calendar = .current) -> String {
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", comps.year ?? 2026, comps.month ?? 1, comps.day ?? 1)
    }

    private static func dateForWeekday(_ weekday: Int?, relativeTo reference: Date = .now, calendar: Calendar = .current) -> Date {
        guard let weekday, (1...7).contains(weekday) else { return reference }
        let isoToday = isoWeekday(for: reference, calendar: calendar)
        let delta = weekday - isoToday
        return calendar.date(byAdding: .day, value: delta, to: reference) ?? reference
    }

    private static func invertedRelationLabel(_ label: String) -> String {
        switch label.trimmingCharacters(in: .whitespacesAndNewlines) {
        case "前传": return "续集"
        case "续集": return "前传"
        case "主线故事": return "番外篇"
        case "番外篇": return "主线故事"
        case "主线": return "衍生"
        case "衍生": return "主线"
        case "总集篇": return "正篇"
        default: return label
        }
    }

    private static func redactedURLForLog(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var comps = URLComponents(string: trimmed) else {
            return String(trimmed.prefix(80))
        }
        comps.user = nil
        comps.password = nil
        comps.query = nil
        comps.fragment = nil
        let safe = comps.url?.absoluteString ?? String(trimmed.prefix(80))
        return String(safe.prefix(120))
    }

    private static func intArg(_ value: Any?) -> Int? {
        if let i = value as? Int { return i }
        if let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() { return n.intValue }
        if let s = value as? String { return Int(s.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return nil
    }

    private static func doubleArg(_ value: Any?) -> Double? {
        if let d = value as? Double { return d }
        if let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() { return n.doubleValue }
        if let s = value as? String { return Double(s.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return nil
    }

    private static func stringArrayArg(_ value: Any?) -> [String] {
        if let arr = value as? [String] {
            return arr
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        }
        if let arr = value as? [Any] {
            return arr.compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        }
        if let single = value as? String {
            return single
                .components(separatedBy: CharacterSet(charactersIn: ",，、;；\n "))
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        }
        return []
    }

    private static func boolArg(_ value: Any?) -> Bool? {
        if let b = value as? Bool { return b }
        if let n = value as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() { return n.boolValue }
        if let s = value as? String {
            switch s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "true", "1", "yes": return true
            case "false", "0", "no": return false
            default: return nil
            }
        }
        return nil
    }

    /// Picks the highest-tier literal subject match from upstream results, rejecting pure
    /// `.none` fuzzy noise so unrelated Bangumi entries never hijack detail/roadmap/doctor cards.
    public nonisolated static func bestSubjectMatch(in candidates: [Subject], query: String) -> Subject? {
        guard !candidates.isEmpty else { return nil }
        let queryKey = SubjectSearch.key(query)
        guard !queryKey.isEmpty else { return nil }
        let ranked = candidates.enumerated()
            .map { idx, subject in (idx, subject, SubjectSearch.tier(query: query, subject: subject)) }
            .sorted { lhs, rhs in
                if lhs.2 != rhs.2 { return lhs.2 > rhs.2 }
                return lhs.0 < rhs.0
            }
        if let best = ranked.first, best.2 > .none {
            return best.1
        }
        // Allow partial-token match only when a multi-word/subtitled query shares a meaningful
        // >= 2-char token with the candidate's title/originalTitle/aliases (e.g. "芙莉莲 第二季").
        let tokens = query
            .components(separatedBy: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
            .map { SubjectSearch.key($0) }
            .filter { $0.count >= 2 }
        if !tokens.isEmpty {
            for candidate in candidates {
                let candidateKeys = candidate.allNames.map { SubjectSearch.key($0) }.filter { !$0.isEmpty }
                if candidateKeys.contains(where: { ck in tokens.contains(where: { ck.contains($0) || $0.contains(ck) }) }) {
                    return candidate
                }
            }
        }
        return nil
    }

    /// Picks the best literal entity match (person/character/studio), rejecting unrelated fuzzy hits.
    public nonisolated static func bestEntityMatch(
        in hits: [SearchEntityResult],
        query: String,
        isCharacter: Bool?
    ) -> SearchEntityResult? {
        let filtered = hits.filter { hit in
            guard let isCharacter else { return true }
            return isCharacter ? (hit.kind == .character) : (hit.kind != .character)
        }
        guard !filtered.isEmpty else { return nil }
        if let strong = filtered.first(where: { $0.matchStrength >= 1 }) {
            return strong
        }
        let queryKey = SubjectSearch.key(query)
        guard !queryKey.isEmpty else { return nil }
        return filtered.first { hit in
            let nameKey = SubjectSearch.key(hit.displayName)
            let subKey = SubjectSearch.key(hit.subtitle)
            return (!nameKey.isEmpty && (nameKey.contains(queryKey) || queryKey.contains(nameKey)))
                || (!subKey.isEmpty && subKey.contains(queryKey))
        }
    }

    private nonisolated static func chineseAliases(from detail: CatalogPersonDetail, extraQuery: String) -> [String] {
        var result: [String] = []
        let trimmedQuery = extraQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedQuery.isEmpty {
            result.append(trimmedQuery)
        }
        let aliasKeys: Set<String> = ["简体中文名", "中文名", "第二中文名", "别名", "昵称", "英文名"]
        for box in detail.infobox ?? [] where aliasKeys.contains(box.key) {
            for pair in box.value.pairs {
                let cleaned = BangumiBBCodeCleaner.clean(pair.value)
                    .replacingOccurrences(of: "\n", with: " ")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                guard cleaned.count >= 2, cleaned.count <= 48 else { continue }
                result.append(cleaned)
            }
        }
        return result
    }

    private nonisolated static func deduplicatedAliases(_ raw: [String], excluding primaryName: String) -> [String] {
        let primaryLower = primaryName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var seen = Set<String>([primaryLower])
        var result: [String] = []
        for item in raw {
            let trimmed = item.trimmingCharacters(in: .whitespacesAndNewlines)
            let lowered = trimmed.lowercased()
            guard !trimmed.isEmpty, seen.insert(lowered).inserted else { continue }
            result.append(trimmed)
            if result.count >= 6 { break }
        }
        return result
    }

    private nonisolated static func cleanSearchQuery(_ raw: String) -> String {
        let half = raw.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? raw
        let stripped = half
            .replacingOccurrences(of: "《", with: "")
            .replacingOccurrences(of: "》", with: "")
            .replacingOccurrences(of: "「", with: "")
            .replacingOccurrences(of: "」", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        for sep in ["：", ":", " - ", "（", "("] {
            if let range = stripped.range(of: sep) {
                let prefix = String(stripped[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                if prefix.count >= 2 { return prefix }
            }
        }
        return stripped
    }

    /// Maps casual Chinese mood descriptions ("治愈下饭", "烧脑反转") into canonical Bangumi tags
    /// so `get_taste_recommendations` executes real high-rated tag queries instead of title search.
    public static func mapMoodToBangumiTags(_ mood: String) -> [String] {
        let trimmed = mood.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let rules: [(keywords: [String], tag: String)] = [
            (["下饭", "轻松", "日常", "萌", "摸鱼", "放松", "惬意"], "日常"),
            (["治愈", "温暖", "温馨", "放松", "慢节奏"], "治愈"),
            (["搞笑", "喜剧", "沙雕", "爆笑", "欢乐", "喜剧"], "搞笑"),
            (["悬疑", "烧脑", "反转", "推理", "智斗", "解密"], "悬疑"),
            (["推理", "侦探", "破案"], "推理"),
            (["科幻", "赛博", "机甲", "宇宙", "未来", "时间穿越"], "科幻"),
            (["奇幻", "魔法", "异世界", "冒险", "剑与魔法"], "奇幻"),
            (["恋爱", "狗粮", "纯爱", "甜", "发糖", "青春恋爱"], "恋爱"),
            (["校园", "青春", "社团"], "校园"),
            (["热血", "燃", "战斗", "打戏", "爽"], "战斗"),
            (["百合", "贴贴", "轻百"], "百合"),
            (["音乐", "乐队", "偶像"], "音乐"),
            (["运动", "体育", "竞技"], "运动"),
            (["催泪", "致郁", "刀", "感人", "剧情"], "催泪"),
            (["原创"], "原创"),
            (["美食", "做饭", "料理"], "美食"),
            (["机战", "萝卜", "高达"], "萝卜")
        ]
        var tags: [String] = []
        var seen = Set<String>()
        for rule in rules {
            if rule.keywords.contains(where: { trimmed.contains($0) }) {
                if seen.insert(rule.tag).inserted {
                    tags.append(rule.tag)
                }
            }
            if tags.count >= 2 { break }
        }
        if tags.isEmpty && trimmed.count <= 6 && !trimmed.contains(" ") {
            tags.append(trimmed)
        }
        return tags
    }

    private static func parseBangumiID(_ raw: String) -> Int? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let numeric: Int?
        if trimmed.hasPrefix("bgm-") {
            numeric = Int(trimmed.dropFirst(4))
        } else {
            numeric = Int(trimmed)
        }
        guard let id = numeric, id > 0 else { return nil }
        return id
    }

    private static func canonicalSubjectID(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else { return nil }
        if let bgmID = parseBangumiID(trimmed) {
            return "bgm-\(bgmID)"
        }
        return trimmed
    }

    private static func encodeJSON(_ object: Any) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object),
              let text = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return text
    }
}

public extension AppModel {
    /// Number of episodes currently marked watched (used for "已看 N 集" summaries).
    func aiWatchedEpisodeCount(for subjectID: String) -> Int {
        aiEpisodeProgress(for: subjectID).count
    }

    /// Highest watched regular episode position (used as the spoiler red line).
    /// This differs from the watched count when a user skips episodes.
    func aiFurthestWatchedEpisode(for subjectID: String) -> Int? {
        aiEpisodeProgress(for: subjectID).furthestOrNil
    }

    /// Returns (count: watched regular episodes, furthest: highest watched regular episode position,
    /// furthestOrNil: nil when no regular episode is watched).
    func aiEpisodeProgress(for subjectID: String) -> (count: Int, furthest: Int, furthestOrNil: Int?) {
        if let subject = subject(id: subjectID) {
            let eps = episodes(for: subject).filter { !$0.isProvisional && !DanmakuEpisodeNumber.isSpecial($0.title) }
            if !eps.isEmpty {
                let watched = eps.filter { isWatched($0) }
                let count = watched.count
                let hasEpisodeStates = remoteEpisodeStatesFetchedAt[subject.id] != nil
                    || eps.contains(where: { manualWatchOverrides[$0.id] != nil })
                if count > 0 || hasEpisodeStates {
                    // Use `max(0, ...)` so watching Episode 0 / Prologue does not advance the
                    // spoiler redline to Episode 1 and unlock Episode 1 spoilers.
                    let furthest = watched
                        .map { max(0, Int($0.sort.rounded(.down))) }
                        .max() ?? 0
                    return (count, furthest, furthest > 0 ? furthest : nil)
                }
            }
        }
        let fallback = max(0, accountCollectionEpStatus[subjectID] ?? 0)
        return (fallback, fallback, fallback > 0 ? fallback : nil)
    }

    func aiPageContext(for subject: Subject) -> AIPageContext {
        let progress = aiEpisodeProgress(for: subject.id)
        return .subject(
            id: subject.id,
            title: subject.title,
            year: subject.year > 0 ? subject.year : nil,
            rating: subject.rating,
            watchedEpisodes: progress.furthest,
            totalEpisodes: subject.totalEpisodes > 0 ? subject.totalEpisodes : nil,
            isFilm: SubjectSeriesPresentation.isFilm(subject),
            furthestEpisode: progress.furthestOrNil,
            watchedEpisodeCount: progress.count
        )
    }

    func aiPageContext(for studio: DiscoveryStudio) -> AIPageContext {
        .studio(
            curatedID: studio.id,
            personID: studio.bangumiPersonID,
            name: studio.name,
            workCount: 0
        )
    }

    func aiPageContext(forStudioEntity entity: SearchEntityResult) -> AIPageContext {
        .studio(
            curatedID: entity.curatedStudioID,
            personID: entity.bangumiID > 0 ? entity.bangumiID : nil,
            name: entity.displayName,
            workCount: 0
        )
    }

    func aiPageContext(
        forCreditID creditID: Int,
        isCharacter: Bool,
        name: String,
        workCount: Int,
        watchedCount: Int
    ) -> AIPageContext {
        .credit(
            id: creditID,
            isCharacter: isCharacter,
            name: name,
            workCount: workCount,
            watchedCount: watchedCount
        )
    }

    func aiTodayBroadcastContext(now: Date = .now) -> AIPageContext {
        let appleWeekday = Calendar.current.component(.weekday, from: now)
        let isoWeekday = appleWeekday == 1 ? 7 : appleWeekday - 1
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日 EEEE"
        let dateLabel = "今天 · \(formatter.string(from: now))"
        let watchingTodayCount = discoverSchedule.items.filter {
            $0.dayLabel == "今天" && $0.isFollowed
        }.count
        return .broadcast(
            weekday: isoWeekday,
            dateLabel: dateLabel,
            watchingCount: watchingTodayCount
        )
    }

    /// Zero-latency subject suggestions for manual AI context attachment
    /// (continue watching -> watching library -> recent library -> local catalog).
    func aiContextQuickSubjects(limit: Int = 12) -> [Subject] {
        guard limit > 0 else { return [] }
        var seen = Set<String>()
        var result: [Subject] = []
        func append(_ subject: Subject) {
            guard result.count < limit, seen.insert(subject.id).inserted else { return }
            result.append(subject)
        }
        for item in continueWatching {
            append(item.subject)
        }
        for entry in libraryEntries(filter: .watching, sort: .activity) {
            append(entry.subject)
        }
        for entry in libraryEntries(filter: .all, sort: .activity) {
            append(entry.subject)
        }
        if result.count < limit {
            let fallback: [Subject] = usesFixtures
                ? library.subjects
                : catalogSubjects.values.sorted { ($0.rating ?? 0) > ($1.rating ?? 0) }
            for subject in fallback {
                append(subject)
            }
        }
        return result
    }

    func aiContextQuickStudios(limit: Int = 12) -> [DiscoveryStudio] {
        Array(DiscoveryCuration.studios.prefix(max(0, limit)))
    }

    struct AIContextPickerSearchResult: Sendable, Equatable {
        public let subjects: [Subject]
        public let studios: [SearchEntityResult]
        public let error: String?

        public init(subjects: [Subject], studios: [SearchEntityResult], error: String? = nil) {
            self.subjects = subjects
            self.studios = studios
            self.error = error
        }
    }

    /// Searches subjects and animation studios for manual AI context attachment
    /// without mutating the Search tab's state.
    func searchAIContextTargets(
        query rawQuery: String,
        limit: Int = 12
    ) async -> AIContextPickerSearchResult {
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            return AIContextPickerSearchResult(subjects: [], studios: [], error: nil)
        }
        let cappedLimit = max(1, limit)
        if usesFixtures {
            let subjects = Array(library.search(query).prefix(cappedLimit))
            let studios = Array(library.searchEntities(query, scope: .studios).prefix(cappedLimit))
            return AIContextPickerSearchResult(subjects: subjects, studios: studios, error: nil)
        }

        let localStudios = EntitySearchMatcher.localCuratedMatches(
            for: query,
            scope: .studios,
            limit: cappedLimit
        )
        var localSubjectPool: [Subject] = []
        var seenLocalIDs = Set<String>()
        for entry in libraryEntries(filter: .all, sort: .activity) where seenLocalIDs.insert(entry.subject.id).inserted {
            localSubjectPool.append(entry.subject)
        }
        for subject in catalogSubjects.values where seenLocalIDs.insert(subject.id).inserted {
            localSubjectPool.append(subject)
        }
        let localSubjects = localSubjectPool.filter {
            SubjectSearch.tier(query: query, subject: $0) > .none
        }

        async let remoteSubjectsResult: Result<[Subject], any Error> = {
            do {
                let page = try await self.catalogClient.search(query, offset: 0, force: false)
                return .success(page.data.prefix(cappedLimit).map { $0.subject() })
            } catch {
                return .failure(error)
            }
        }()

        async let remoteStudiosResult: Result<[SearchEntityResult], any Error> = {
            do {
                let page = try await self.catalogClient.searchPersons(
                    query,
                    careers: ["producer"],
                    limit: cappedLimit,
                    offset: 0,
                    force: false
                )
                let resolveImage: @Sendable (String?) -> URL? = { raw in
                    CatalogCredit.approvedCreditImage(raw)
                }
                let mapped = page.data.compactMap {
                    EntitySearchMatcher.makeResult(from: $0, query: query, resolveImage: resolveImage)
                }
                return .success(mapped)
            } catch {
                return .failure(error)
            }
        }()

        let (subjectsOutcome, studiosOutcome) = await (remoteSubjectsResult, remoteStudiosResult)
        var remoteSubjects: [Subject] = []
        var subjectFailed = false
        switch subjectsOutcome {
        case .success(let items):
            remoteSubjects = items
            for item in items {
                catalogSubjects[item.id] = catalogSubjects[item.id] ?? item
            }
        case .failure:
            subjectFailed = true
        }

        var remoteStudios: [SearchEntityResult] = []
        var studioFailed = false
        switch studiosOutcome {
        case .success(let items):
            remoteStudios = items
        case .failure:
            studioFailed = true
        }

        var mergedSubjects: [Subject] = []
        var seenSubjectIDs = Set<String>()
        for subject in remoteSubjects + localSubjects where seenSubjectIDs.insert(subject.id).inserted {
            mergedSubjects.append(subject)
        }
        let rankedSubjects = mergedSubjects
            .enumerated()
            .map { idx, subject in (idx, subject, SubjectSearch.tier(query: query, subject: subject)) }
            .sorted { lhs, rhs in
                if lhs.2 != rhs.2 { return lhs.2 > rhs.2 }
                return lhs.0 < rhs.0
            }
            .prefix(cappedLimit)
            .map(\.1)

        let mergedStudios = Array(
            EntitySearchMatcher.merge(local: localStudios, remote: remoteStudios, scope: .studios)
                .prefix(cappedLimit)
        )

        let errorMessage: String? = (subjectFailed && studioFailed && rankedSubjects.isEmpty && mergedStudios.isEmpty)
            ? "搜索服务暂时不可用，请检查网络后重试。"
            : nil
        return AIContextPickerSearchResult(
            subjects: Array(rankedSubjects),
            studios: mergedStudios,
            error: errorMessage
        )
    }

    /// Loads a subject by ID into `catalogSubjects` if not yet hydrated in memory (e.g. after app restart).
    func ensureSubjectLoadedForAI(_ subjectID: String) async -> Subject? {
        if let existing = subject(id: subjectID) {
            return existing
        }
        guard !usesFixtures else { return nil }
        await refreshSubjectMetadata(subjectID)
        return subject(id: subjectID)
    }

    /// Primary play action from AI rich cards or Source Doctor. Uses the same
    /// watch-action semantics as the detail page (aired/upcoming/completed),
    /// instead of bypassing them with a raw episode lookup.
    func playSubjectFromAI(_ subject: Subject) async {
        if episodes(for: subject).isEmpty && !usesFixtures {
            await refreshSubjectMetadata(subject.id)
        }
        let latest = self.subject(id: subject.id) ?? subject
        switch subjectWatchAction(for: latest) {
        case .resume(let episode, let seconds):
            presentPlayer(for: latest, episode: episode, startAt: seconds)
        case .play(let episode):
            presentPlayer(for: latest, episode: episode)
        case .upcoming(let date):
            if let date {
                showToast("将于 \(date.formatted(.dateTime.month().day())) 放送，暂未开播")
            } else {
                showToast("下一话尚未更新，暂无可播章节")
            }
        case .completed:
            if let first = episodes(for: latest).first(where: { !$0.isProvisional }) {
                presentPlayer(for: latest, episode: first, startAt: 0)
            } else {
                showToast("已看完，暂无重看章节")
            }
        case .unavailable:
            showToast("当前没有可播放的章节")
        }
    }

    /// Applies a Source Doctor suggested search keyword across active online rules
    /// (loading subject metadata, rules & episodes first if not yet hydrated) and starts playback search.
    func applySourceDoctorKeyword(_ keyword: String, for subjectID: String) {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            guard let subject = await self.ensureSubjectLoadedForAI(subjectID) else {
                self.showToast("未能加载该番剧信息，请稍后再试")
                return
            }
            if self.onlineRules.isEmpty {
                await self.loadOnlineRules()
            }
            let enabledRules = self.onlineRules.filter { $0.supported && self.isOnlineRuleEnabled($0.id) }
            for rule in enabledRules {
                self.rememberSourceKeyword(trimmed, ruleID: rule.id, subjectID: subject.id)
            }
            await self.playSubjectFromAI(subject)
        }
    }

    // MARK: - HITL Action Proposal Execution & Undo

    /// Executes an approved AI Action Proposal card, capturing a rollback snapshot
    /// before mutating any state so the user can undo reversible changes in one tap.
    @discardableResult
    func executeAIActionProposal(messageID: String, proposalID: String) async -> String {
        guard let proposal = ai.actionProposalCard(messageID: messageID, proposalID: proposalID) else {
            return "未找到该操作提案。"
        }
        guard proposal.status == .pending else {
            return proposal.resultMessage ?? "该操作已处理。"
        }

        switch proposal.kind {
        case .updateCollection:
            guard let subjectID = proposal.subjectID,
                  let subject = await ensureSubjectLoadedForAI(subjectID) else {
                showToast("未能加载该番剧信息")
                return "未能加载该番剧信息。"
            }
            let targetRaw = proposal.targetFollowStateRaw ?? Subject.FollowState.watching.rawValue
            let targetState = Subject.FollowState(rawValue: targetRaw) ?? .watching
            let prevHadCollection = hasCollection(for: subject)
            let prevFollowState = resolvedFollowState(for: subject.id)
            let prevDraft = collectionEditorDraft(for: subject)

            setFollowState(subject, state: targetState)
            if proposal.targetRating != nil || (proposal.targetComment?.isEmpty == false) {
                var nextDraft = collectionEditorDraft(for: subject)
                if let r = proposal.targetRating, (1...10).contains(r) {
                    nextDraft.rate = r
                }
                if let c = proposal.targetComment?.trimmingCharacters(in: .whitespacesAndNewlines), !c.isEmpty {
                    nextDraft.comment = String(c.prefix(380))
                }
                _ = saveCollectionEditorDraft(nextDraft, original: prevDraft, subject: subject)
            }

            let ratingPart = proposal.targetRating.map { " · \($0) 分" } ?? ""
            let msg = "已将《\(subject.title)》设为「\(targetState.title)」\(ratingPart)"
            ai.updateActionProposalCard(messageID: messageID, proposalID: proposalID) { card in
                card.status = .executed
                card.resultMessage = msg
                card.previousHadCollection = prevHadCollection
                card.previousFollowStateRaw = prevFollowState.rawValue
                card.previousRating = prevDraft.rate
                card.previousComment = prevDraft.comment
            }
            return msg

        case .markEpisodeProgress:
            guard let subjectID = proposal.subjectID,
                  let subject = await ensureSubjectLoadedForAI(subjectID) else {
                showToast("未能加载该番剧信息")
                return "未能加载该番剧信息。"
            }
            if episodes(for: subject).isEmpty && !usesFixtures {
                await refreshSubjectMetadata(subject.id)
            }
            let allEps = episodes(for: subject)
            let targetNumber = proposal.targetUpToEpisodeNumber ?? 1
            let targetEpisode: Episode? = {
                if let exactID = proposal.targetEpisodeID, let ep = allEps.first(where: { $0.id == exactID }) {
                    return ep
                }
                return allEps.first(where: { $0.number == targetNumber })
                    ?? allEps.last(where: { $0.number <= targetNumber })
                    ?? allEps.last
            }()
            guard let targetEpisode else {
                showToast("暂无可标记的分集数据")
                return "暂无可标记的分集数据。"
            }
            let newlyMarkedIDs = allEps
                .filter { $0.sort <= targetEpisode.sort && !isWatched($0) }
                .map(\.id)
            markEpisodesWatchedUpTo(targetEpisode, in: subject)
            let msg = newlyMarkedIDs.isEmpty
                ? "《\(subject.title)》第 \(targetEpisode.number) 话及之前本来就是已看状态"
                : "已将《\(subject.title)》共 \(newlyMarkedIDs.count) 话标为已看（截至第 \(targetEpisode.number) 话）"
            ai.updateActionProposalCard(messageID: messageID, proposalID: proposalID) { card in
                card.status = .executed
                card.resultMessage = msg
                card.markedEpisodeIDs = newlyMarkedIDs
            }
            return msg

        case .startPlayback:
            guard let subjectID = proposal.subjectID,
                  let subject = await ensureSubjectLoadedForAI(subjectID) else {
                showToast("未能加载该番剧信息")
                return "未能加载该番剧信息。"
            }
            if episodes(for: subject).isEmpty && !usesFixtures {
                await refreshSubjectMetadata(subject.id)
            }
            let latest = self.subject(id: subject.id) ?? subject
            if let epNum = proposal.targetEpisodeNumber,
               let ep = episodes(for: latest).first(where: { $0.number == epNum }) {
                presentPlayer(for: latest, episode: ep)
            } else {
                await playSubjectFromAI(latest)
            }
            let epText = proposal.targetEpisodeNumber.map { " 第 \($0) 话" } ?? ""
            let msg = "已开始播放《\(latest.title)》\(epText)"
            ai.updateActionProposalCard(messageID: messageID, proposalID: proposalID) { card in
                card.status = .executed
                card.resultMessage = msg
            }
            return msg

        case .toggleReminder:
            guard let subjectID = proposal.subjectID,
                  let subject = await ensureSubjectLoadedForAI(subjectID) else {
                showToast("未能加载该番剧信息")
                return "未能加载该番剧信息。"
            }
            let enabled = proposal.targetReminderEnabled ?? true
            let prevOverride = reminderOverrides[subject.id]
            let prevEffective = prevOverride ?? (resolvedFollowState(for: subject.id) == .watching)
            setAiringReminder(enabled, for: subject)
            let msg = enabled
                ? "已开启《\(subject.title)》开播提醒"
                : "已关闭《\(subject.title)》开播提醒"
            showToast(msg)
            ai.updateActionProposalCard(messageID: messageID, proposalID: proposalID) { card in
                card.status = .executed
                card.resultMessage = msg
                card.previousReminderEnabled = prevEffective
            }
            return msg

        case .updateMemory:
            let op = (proposal.memoryOperation ?? "add").lowercased()
            let content = (proposal.memoryContent ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let category = (proposal.memoryCategory ?? "口味偏好").trimmingCharacters(in: .whitespacesAndNewlines)

            if op == "delete" {
                let target = proposal.memoryID.flatMap { id in ai.memories.first(where: { $0.id == id }) }
                    ?? ai.memories.first(where: { !content.isEmpty && $0.content.localizedCaseInsensitiveContains(content) })
                guard let target else {
                    let msg = "未找到对应记忆，无需删除"
                    ai.updateActionProposalCard(messageID: messageID, proposalID: proposalID) { card in
                        card.status = .executed
                        card.resultMessage = msg
                    }
                    return msg
                }
                ai.deleteMemory(target.id)
                let msg = "已删除记忆：「\(String(target.content.prefix(24)))」"
                showToast(msg)
                ai.updateActionProposalCard(messageID: messageID, proposalID: proposalID) { card in
                    card.status = .executed
                    card.resultMessage = msg
                    card.previousMemoryContent = target.content
                    card.previousMemoryCategory = target.category
                    card.previousMemoryPersonaID = target.personaID
                }
                return msg
            } else if op == "update", let memID = proposal.memoryID,
                      let existing = ai.memories.first(where: { $0.id == memID }), !content.isEmpty {
                let prevContent = existing.content
                let prevCategory = existing.category
                let prevPersona = existing.personaID
                ai.deleteMemory(existing.id)
                let saved = ai.addOrUpdateMemory(
                    content: content,
                    category: category.isEmpty ? prevCategory : category,
                    personaID: proposal.memoryPersonaID ?? prevPersona,
                    sourceHint: "由确认卡片修改"
                )
                let msg = "已更新记忆：「\(String(content.prefix(24)))」"
                showToast(msg)
                ai.updateActionProposalCard(messageID: messageID, proposalID: proposalID) { card in
                    card.status = .executed
                    card.resultMessage = msg
                    card.previousMemoryContent = prevContent
                    card.previousMemoryCategory = prevCategory
                    card.previousMemoryPersonaID = prevPersona
                    card.createdMemoryID = saved?.id
                }
                return msg
            } else {
                guard !content.isEmpty else {
                    return "记忆内容为空，未能保存。"
                }
                let saved = ai.addOrUpdateMemory(
                    content: content,
                    category: category.isEmpty ? "口味偏好" : category,
                    personaID: proposal.memoryPersonaID,
                    sourceHint: "由确认卡片记住"
                )
                let msg = "已保存记忆：「\(String(content.prefix(24)))」"
                showToast(msg)
                ai.updateActionProposalCard(messageID: messageID, proposalID: proposalID) { card in
                    card.status = .executed
                    card.resultMessage = msg
                    card.createdMemoryID = saved?.id
                }
                return msg
            }
        }
    }

    /// Reverts a previously executed reversible AI Action Proposal using its saved before-snapshot.
    @discardableResult
    func undoAIActionProposal(messageID: String, proposalID: String) async -> String {
        guard let proposal = ai.actionProposalCard(messageID: messageID, proposalID: proposalID) else {
            return "未找到该操作提案。"
        }
        guard proposal.canUndo else {
            return "该操作不可撤销。"
        }

        switch proposal.kind {
        case .updateCollection:
            guard let subjectID = proposal.subjectID,
                  let subject = await ensureSubjectLoadedForAI(subjectID) else {
                return "未能加载该番剧信息。"
            }
            let currentDraft = collectionEditorDraft(for: subject)
            if proposal.previousHadCollection == false {
                followOverrides.removeValue(forKey: subject.id)
                accountCollectionRates.removeValue(forKey: subject.id)
                if subject.isRealCatalog {
                    catalogSubjects[subject.id]?.followState = .planned
                    persistCatalog()
                }
            } else if let prevRaw = proposal.previousFollowStateRaw,
                      let prevState = Subject.FollowState(rawValue: prevRaw) {
                setFollowState(subject, state: prevState)
            }
            if let prevRate = proposal.previousRating {
                var revertDraft = currentDraft
                revertDraft.rate = prevRate
                revertDraft.comment = proposal.previousComment ?? ""
                _ = saveCollectionEditorDraft(revertDraft, original: currentDraft, subject: subject)
                accountCollectionRates[subject.id] = prevRate > 0 ? prevRate : nil
            }
            let msg = "已撤销对《\(subject.title)》的收藏修改"
            showToast(msg)
            ai.updateActionProposalCard(messageID: messageID, proposalID: proposalID) { card in
                card.status = .undone
                card.resultMessage = msg
            }
            return msg

        case .markEpisodeProgress:
            guard let subjectID = proposal.subjectID,
                  let subject = await ensureSubjectLoadedForAI(subjectID) else {
                return "未能加载该番剧信息。"
            }
            let ids = Set(proposal.markedEpisodeIDs ?? [])
            for ep in episodes(for: subject) where ids.contains(ep.id) {
                markWatched(ep, watched: false)
            }
            let msg = "已撤销《\(subject.title)》共 \(ids.count) 话的已看标记"
            showToast(msg)
            ai.updateActionProposalCard(messageID: messageID, proposalID: proposalID) { card in
                card.status = .undone
                card.resultMessage = msg
            }
            return msg

        case .toggleReminder:
            guard let subjectID = proposal.subjectID,
                  let subject = await ensureSubjectLoadedForAI(subjectID) else {
                return "未能加载该番剧信息。"
            }
            let prev = proposal.previousReminderEnabled ?? false
            setAiringReminder(prev, for: subject)
            let msg = "已恢复《\(subject.title)》的开播提醒状态"
            showToast(msg)
            ai.updateActionProposalCard(messageID: messageID, proposalID: proposalID) { card in
                card.status = .undone
                card.resultMessage = msg
            }
            return msg

        case .updateMemory:
            let op = (proposal.memoryOperation ?? "add").lowercased()
            if op == "delete", let prevContent = proposal.previousMemoryContent {
                _ = ai.addOrUpdateMemory(
                    content: prevContent,
                    category: proposal.previousMemoryCategory ?? "口味偏好",
                    personaID: proposal.previousMemoryPersonaID,
                    sourceHint: "撤销删除后恢复"
                )
            } else if op == "update" {
                if let createdID = proposal.createdMemoryID {
                    ai.deleteMemory(createdID)
                }
                if let prevContent = proposal.previousMemoryContent {
                    _ = ai.addOrUpdateMemory(
                        content: prevContent,
                        category: proposal.previousMemoryCategory ?? "口味偏好",
                        personaID: proposal.previousMemoryPersonaID,
                        sourceHint: "撤销修改后恢复"
                    )
                }
            } else if let createdID = proposal.createdMemoryID {
                ai.deleteMemory(createdID)
            }
            let msg = "已撤销该条记忆变更"
            showToast(msg)
            ai.updateActionProposalCard(messageID: messageID, proposalID: proposalID) { card in
                card.status = .undone
                card.resultMessage = msg
            }
            return msg

        case .startPlayback:
            return "起播操作不支持撤销。"
        }
    }

    func cancelAIActionProposal(messageID: String, proposalID: String) {
        ai.updateActionProposalCard(messageID: messageID, proposalID: proposalID) { card in
            guard card.status == .pending else { return }
            card.status = .cancelled
            card.resultMessage = "已取消，未做任何修改"
        }
    }
}

/// Pure local builder for `AIPlayerSceneSnapshot` from already-loaded `DanmakuTimeline`
/// and `ExternalSubtitleTrack` data (zero extra network requests).
public enum AIPlayerSceneSnapshotBuilder {
    public static func hotspotFractions(
        from timeline: DanmakuTimeline?,
        duration: Double
    ) -> [Double] {
        guard let timeline, timeline.items.count >= 12 else { return [] }
        let curve = DanmakuEnergyCurve.compute(from: timeline, duration: max(duration, 60), binCount: 36)
        guard !curve.isEmpty, curve.bins.count >= 12 else { return [] }
        let n = curve.bins.count
        let ranges: [Range<Int>] = [
            1..<max(2, n / 3),
            max(2, n / 3)..<max(3, (2 * n) / 3),
            max(3, (2 * n) / 3)..<max(4, n - 1)
        ]
        var picks: [Double] = []
        for range in ranges {
            if let bestIdx = range.max(by: { curve.counts[$0] < curve.counts[$1] }),
               curve.counts[bestIdx] > 0 {
                let frac = (Double(bestIdx) + 0.5) / Double(n)
                picks.append(min(0.92, max(0.05, frac)))
            }
        }
        return picks.count == 3 ? picks : []
    }

    public static func build(
        subjectID: String,
        subjectTitle: String,
        episodeID: String,
        episodeLabel: String,
        currentTimeSeconds: Double,
        durationSeconds: Double,
        danmakuTimeline: DanmakuTimeline?,
        externalSubtitles: ExternalSubtitleTrack?,
        subtitleOffsetSeconds: Double = 0
    ) -> AIPlayerSceneSnapshot {
        let now = max(0, currentTimeSeconds.isFinite ? currentTimeSeconds : 0)
        let dur = max(0, durationSeconds.isFinite ? durationSeconds : 0)

        // Nearby external subtitles within ±45s
        var nearbySubtitles: [String] = []
        if let track = externalSubtitles, !track.cues.isEmpty {
            let shiftedNow = now - subtitleOffsetSeconds
            let lo = shiftedNow - 45
            let hi = shiftedNow + 45
            for cue in track.cues where cue.endTime >= lo && cue.startTime <= hi {
                let clean = cue.text
                    .replacingOccurrences(of: "\n", with: " ")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !clean.isEmpty {
                    let ts = formatSec(Int(max(0, cue.startTime).rounded()))
                    nearbySubtitles.append("[\(ts)] \(String(clean.prefix(80)))")
                    if nearbySubtitles.count >= 12 { break }
                }
            }
        }

        // Nearby danmaku within ±30s + frequency-ranked meme/keyword terms
        var nearbyDanmaku: [String] = []
        var keywordCounts: [String: Int] = [:]
        if let timeline = danmakuTimeline, !timeline.items.isEmpty {
            let lo = max(0, now - 30)
            let hi = now + 30
            var seenLines = Set<String>()
            for item in timeline.items where item.displayable && item.timeSeconds >= lo && item.timeSeconds <= hi {
                let text = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { continue }
                let key = text.lowercased()
                if text.count >= 2 && text.count <= 22 {
                    keywordCounts[text, default: 0] += 1
                }
                if seenLines.insert(key).inserted, nearbyDanmaku.count < 24 {
                    let ts = formatSec(Int(max(0, item.timeSeconds).rounded()))
                    nearbyDanmaku.append("[\(ts)] \(String(text.prefix(48)))")
                }
            }
        }

        let topKeywords = keywordCounts
            .filter { $0.value >= 2 }
            .sorted { lhs, rhs in
                if lhs.value != rhs.value { return lhs.value > rhs.value }
                return lhs.key.count < rhs.key.count
            }
            .prefix(8)
            .map(\.key)

        let hotspots = hotspotFractions(from: danmakuTimeline, duration: dur)

        return AIPlayerSceneSnapshot(
            subjectID: subjectID,
            subjectTitle: subjectTitle,
            episodeID: episodeID,
            episodeLabel: episodeLabel,
            currentTimeSeconds: Int(now.rounded()),
            durationSeconds: Int(dur.rounded()),
            nearbySubtitles: nearbySubtitles,
            nearbyDanmaku: nearbyDanmaku,
            topDanmakuKeywords: topKeywords,
            danmakuHotspotFractions: hotspots
        )
    }

    private static func formatSec(_ seconds: Int) -> String {
        let s = max(0, seconds)
        let m = s / 60
        let r = s % 60
        return String(format: "%02d:%02d", m, r)
    }
}
