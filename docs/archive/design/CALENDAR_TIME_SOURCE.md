# 放送日历 · 具体时间方案（bgmlist / bangumi-data）

> 状态：**已实装，tvOS 模拟器验证**（2026-11-09）。bgmlist live、fixture/UI 测试、焦点恢复、浅/深/减少透明度截图已通过；真实设备/完整旧套件/VoiceOver 未验。本文替代上一版 AniList 方案；与 [CALENDAR_REDESIGN](CALENDAR_REDESIGN.md) 冲突时以本文为准，最终规则回写 [PROJECT_SPEC](../../PROJECT_SPEC.md)。
>
> 你说得对：**bgmlist.com** 就是那个和 Bangumi 联动的放送时刻站；它的上游数据是 **bangumi-data**（CC BY 4.0）。Bgmori 已经把这套接好了：直接请求 `https://bgmlist.com/api/v1/bangumi/onair`，按 `sites.site == "bangumi"` 的 ID 精确匹配，不按标题模糊匹配。
>
> 示意：![带具体时间的放送日历](assets/calendar/01-proposal-times.png)
>
> 实装：![fixture 深色](assets/calendar/02-implemented-dark.png)
>
> live bgmlist 时刻：![live](assets/calendar/05-implemented-live.png)

## 1. 结论

| 问题 | 结论 |
|---|---|
| 时间从哪来 | **bgmlist.com** 的公开 on-air 接口：`GET https://bgmlist.com/api/v1/bangumi/onair`；上游数据来自 [bangumi-data](https://github.com/bangumi-data/bangumi-data)（CC BY 4.0） |
| 怎么匹配 | 用 `sites` 里 `site == "bangumi"` 的 ID 对应 Bangumi subject ID；**不做标题模糊匹配**，不会把同名/续作配错 |
| 格式 | `broadcast` 形如 `R/2026-10-04T07:30:00.000Z/P7D`；只接受 `R/<anchor>/P7D` 的周播；`end` 可判断已结束 |
| 时区 | 统一换算成 **Asia/Shanghai（北京时间）**；若换算后星期与 Bangumi 放送表不同，标签里明确写实际星期（如 `周一 00:05 播出`） |
| 覆盖截图六部 | **5/6**：青之箱 15:30、青之芦苇 16:00、一觉醒来 20:30、极致软弱 22:30、杀手旅店 22:45；《我的幸福婚姻 特别篇》不在 on-air 数据里，**不显示时间** |
| 覆盖当前七日表 | bgmlist 114 条 on-air、其中 111 条可解析周播；与当前 Bangumi 日历 114 个 ID 交集 **75 部**有可靠时刻；39 部没有，不伪造 |
| 能显示集数/已播出吗 | **不建议**。bgmlist 提供的是“周播时钟”，不是逐集发布保证；Bgmori 只显示 `15:30 播出`，不显示 `第 5 话`/`已播出`。Doki 首版照此 |
| 建议 | 直接用 bgmlist，放弃 AniList 那套标题匹配；按 Bangumi ID 精确匹配、6h/48h 缓存、未匹配不加时刻 |

## 2. Bgmori 的实现（直接可复用）

同机 Bgmori 的 `bgmlist` 实现已经在 iPhone/Mac 上跑通，关键点如下：

### 2.1 模型与解析

`BgmlistSchedule` 只保留：

```swift
struct BgmlistSchedule {
    struct Item {
        let broadcast: String?   // R/2026-10-04T07:30:00.000Z/P7D
        let end: String?
        let sites: [Site]        // site == "bangumi", id == "548156"
    }
    let items: [Item]
}
```

`airings(asOf:includeEnded:)`：

- `end` 已过且 `includeEnded == false` 时跳过（放送页不显示已结束时刻；提醒另用 `includeEnded: true`）。
- 只接受 `broadcast` 三段式且 `parts[0] == "R"`、`parts[2] == "P7D"`；不是可靠周播就不显示时刻。
- 只取 `sites` 中 `site == "bangumi"` 的整数 ID；同一 ID 多个 anchor 时取更晚的。
- 用 ISO8601（带/不带领小数秒）解析 anchor。

`BgmlistAiring`：

- 固定 `Asia/Shanghai`  Calendar 取 `weekday/hour/minute`；`weekday` 归一成 1=周一…7=周日。
- `clockTime` 是 `HH:mm`；`label(for: calendarWeekday)`：
  - 与 Bangumi 当天星期相同：`15:30 播出`
  - 不同：`周一 00:05 播出`（不把条目挪到第二天，也不显示 `24:05` 这种写法）。

### 2.2 请求与缓存

Bgmori 的 `APIClient`：

- base `https://bgmlist.com`，path `/api/v1/bangumi/onair`，`GET`，匿名。
- 不携带 Bangumi `Authorization`/Cookie；不经过 Bangumi 镜像或自定义 API 根地址。
- 单独缓存 `bgmlist-onair-v1`：TTL **6 小时**，最多保留 **48 小时**；失败保留旧数据，手动刷新才强制走网络。
- 页面用 `calendarAirings = schedule.airings()`；提醒用 `includeEnded: true`，两者分开。
- 放送页失败时显示“播放时刻更新失败，已保留现有内容”，并保留 bgmlist 网页入口；不阻塞 Bangumi 日历本身。

### 2.3 UI

Bgmori 的放送行：

- 在标题下用粉色等宽字显示 `15:30 播出` / `周一 00:05 播出`。
- 没有匹配/不可靠周播：**不显示时刻行**，不显示 `00:00` 或 `时间未公布` 占位。
- 保留 Bangumi 的开播日期、评分、收藏/进度；时间只是附加行。
- 设置/关于注明：`播放时刻由 bgmlist 提供，数据来自 bangumi-data（CC BY 4.0）`。

### 2.4 Animeko / Izuko 对照

Animeko 的 `AnimeScheduleInfo` 同样使用 `begin` / `recurrence` / `end`，`recurrence` 也是 `R/.../P7D`；`ScheduleViewModel` 按本地日期列和当前时间指示器每分钟刷新。区别是它经由 Animeko 自己的 Schedule API/服务端取数，不直接请求 bgmlist；Izuko TV 是 Animeko 的 TV 分支，沿用同一套。

Doki 没有后台，直接接 bgmlist 更合适：数据协议相同，少一个服务端依赖。Animeko 的日期列/当前时间指示器可以作为未来时间轴的布局参考，但不复制 AGPL 代码；Doki 只实现公开协议的窄客户端。

## 3. 六个截图作品实测

2026-11-08 抓取 `https://bgmlist.com/api/v1/bangumi/onair`（114 条）：

| 作品 | Bangumi ID | `broadcast` anchor (UTC) | 北京时间 | 结果 |
|---|---:|---|---:|---|
| 青之箱 第二季 | 548156 | 2026-10-04T07:30:00Z | **15:30** | `15:30 播出` |
| 青之芦苇 第二季 | 555605 | 2026-10-04T08:00:00Z | **16:00** | `16:00 播出` |
| 一觉醒来… | 536270 | 2026-10-04T12:30:00Z | **20:30** | `20:30 播出` |
| 极致软弱千金… | 596771 | 2026-10-04T14:30:00Z | **22:30** | `22:30 播出` |
| 杀手旅店 第二季 | 589775 | 2026-10-04T14:45:00Z | **22:45** | `22:45 播出` |
| 我的幸福婚姻 特别篇 | 551304 | — | — | on-air 数据无此条；不显示时间 |

这与上一版 AniList 推出来的五部时刻完全一致，但 bgmlist 是 **Bangumi ID 精确匹配**，不依赖日文标题搜索；更符合 Doki 的数据边界。

## 4. 设计更新

### 4.1 日期窗口

- 保留当前 `-2..+4`：今天在第 3 格；每格 `星期 + 日期 + 部数`。
- 今天 `今天` 徽标 + 粉条；明天 `明天` 中性徽标；不再用相对词替代日期。
- 页头 `近 7 天 42 部 · 已追 8 部`；日期轨右侧 `时间：北京时间`。
- 保留昨天/前天：深夜番的放送日仍是前一天。

### 4.2 时间显示

- 海报左下角 18pt 时间胶囊：`15:30`；不显示集数/状态。
- 舞台标题下：`15:30 播出`；下一行保留 `2026 年 10 月 · 全 N 话 · ★ 评分` + `已追`。
- 右侧统计：`6 部 今日条目` / `15:30 最早` / `22:45 最晚`。
- 按时间升序；无时刻条目排最后；同一时刻追番优先。
- 跨星期样本：`周一 00:05 播出`；不显示 `24:05`，不把条目挪走。
- 已结束/未匹配：不显示时间胶囊；舞台显示 `时间未公布` 或直接省略；不伪造 `18:00`。
- 不做 `第 5 话`/`已播出/即将播出`：bgmlist 只给周播时钟，不给逐集发布保证；Bgmori 也不做。后续若要集数，另定数据源，不混进 bgmlist。

### 4.3 视觉

- 时间胶囊/舞台时间用 `DokiTheme.accent` 或白色 90%，不新增大面积玻璃。
- 时间标签是内容信息，不抢焦点；海报/日期焦点模型不变。
- 示意图里《我的幸福婚姻 特别篇》没有时间胶囊；这是正确状态，不是缺图。

## 5. Doki 实现

### 5.1 数据层（DokiCore）

- 新增 `BgmlistSchedule` / `BgmlistAiring`（平台中立，参照 Bgmori 的解析，不复制 AGPL 代码——只复用公开协议/字段）。
- 新增 `DirectBgmlistClient`：
  - `GET https://bgmlist.com/api/v1/bangumi/onair`
  - 匿名、无 Cookie、User-Agent、超时/取消；base 固定，不接自定义根地址。
  - 6h TTL、48h max stale；stale-while-revalidate；失败保留旧数据。
- 不要在 View 内请求；由 AppModel/业务层持有，页面任务重建不取消加载。
- `airings(asOf:)` 只返回可靠周播；`includeEnded` 供未来提醒用，放送页默认 false。

### 5.2 映射

- `sites.site == "bangumi"` 的 ID → `Subject.bgmSubjectId`；精确匹配，不按标题。
- 未匹配/无 `P7D`/已结束：无时刻；不猜测。
- 若换算后的星期与 `Subject.weekday` 不同，UI 用 `BgmlistAiring.label(for:)` 的实际星期前缀；不要强行用 Bangumi 星期。
- 不新增 Bangumi 登录/凭据；不经过 Hub/镜像。

### 5.3 UI

- `CalendarView` 的 section header/海报 cell 读取 `model.calendarAiring(for: subject)`；无值时隐藏时间。
- 卡片时间胶囊；舞台 `15:30 播出`；右侧最早/最晚。
- 排序：有时间的按 `clockTime` 升序；无时间/已结束最后。
- 设置/关于增加 bgmlist/bangumi-data 署名与 CC BY 4.0 链接；页面可加“在 bgmlist 查看”入口（可选）。

### 5.4 测试

- 移植/对应 Bgmori 的 `BgmlistTests`：
  - `R/<anchor>/P7D` 解析、UTC→北京、跨天/跨星期；
  - 无效周期（不是 P7D、不是 R、缺 anchor）不产生时刻；
  - `end` 已过过滤；`includeEnded` 行为；
  - 同一 Bangumi ID 多 anchor 取更晚；
  - 6h/48h 缓存、强制刷新、异常响应不覆盖有效缓存；
  - 请求不带 Authorization/Cookie，base 固定 bgmlist。
- UI fixture：六个截图作品，五个显示时刻、特别篇无时刻；浅/深色、减少透明度、遥控焦点。
- 实时探针：`bgmlist` 114 条/111 周播；与当前日历交集 75；与 UI 验收分开报告。
- 真实接口失败/断网：保留旧时刻或无时刻，页面仍可浏览。

## 6. 覆盖率与边界

- bgmlist on-air 114 条；111 条可解析周播；与当前 Bangumi 日历 114 个 ID 交集 **75 部**。
- 39 部没有可靠时刻：国产/儿童/短片、已完结特别篇、未被 bgmlist 收录的条目等；不显示，不猜。
- 特别篇 `551304` 不在 on-air 数据；没有时间，不能显示 10/25 的 18:00 当成今天。
- 6 部截图作品 5/6 有时刻；第 6 部是已结束特别篇。这个结果符合“时间只作为可靠增强”的边界。
- 没有逐集保证：不显示 `第 N 话`、`已播出`、`正在播出`；避免把周播时钟当成实际发布状态。
- bgmlist 可能不可达/限流；失败时保留旧数据或退化无时刻，不阻塞日历。
- 数据许可：bgmlist + bangumi-data（CC BY 4.0）；设置/关于署名；不把数据再分发成自有数据。

## 6.5 实装与验证（2026-11-09）

- 新增 `BgmlistSchedule`/`BgmlistAiring`/`DirectBgmlistClient`（DokiCore）：只认 `R/<anchor>/P7D`、`sites.site == "bangumi"`、`end` 过滤、Asia/Shanghai。
- `AppModel`：`calendarAirings`、`calendarTimesUpdatedAt/Error`、6h TTL/48h max stale、`ContentSnapshotStore` 缓存；`refreshCalendar` 与日历页面 task 触发，页面渲染不等待。
- UI：日期板 7 天 `-2..+4`；海报按时间升序；`DokiPosterTile` 左下角 18pt 时间胶囊；舞台 `15:30 播出` + 最早/最晚；`时间：北京时间`；未匹配不显示。
- 署名：关于页加入 bgmlist / bangumi-data（CC BY 4.0）。
- 测试：DokiCore **239 tests / 44 suites**；`BgmlistTests` 6 项解析/请求；live `BGMLIST_LIVE items=114 airings=111`；`CalendarTimesModelTests` 2 项；`CalendarTimesUITests` 1 项通过（含海报焦点/右移截图）。
- 实装截图：`02-implemented-dark.png`、`03-implemented-light.png`、`04-implemented-focus-dark.jpg`、`05-implemented-live.png`、`06-implemented-reduce-transparency.png`。
- 未验：VoiceOver、完整旧 UI 套件、真实设备/overscan。减少透明度已重采通过；live 图片在 40 秒截图已加载；旧菜单测试已按两行焦点语义修正并通过。

## 7. 已采用的决定

1. **时间源**：bgmlist，按 Bangumi ID 精确匹配；放弃 AniList 标题匹配。
2. **时间粒度**：只显示 `15:30 播出`，不显示第 N 话/已播出/正在播出（周播时钟不是逐集保证）。
3. **日期窗口**：保留 `-2..+4`，今天居中；每格星期+日期+部数。
4. **时区**：北京时间；跨星期显示实际星期（如 `周二 01:00`）。

UI 测试使用固定 fixture；实时 bgmlist 只做单独探针。

## 8. 参考

- [bgmlist](https://bgmlist.com) / `https://bgmlist.com/api/v1/bangumi/onair`
- [bangumi-data](https://github.com/bangumi-data/bangumi-data)（CC BY 4.0）
- 同机 Bgmori：`BgmlistSchedule`/`BgmlistAiring`（`Bgmori/Core/Models/Models.swift`）、`bgmlistSchedule` 请求与缓存（`Bgmori/Core/API/APIClient.swift`）、放送行 `CalendarAiringRow`（`Bgmori/Features/Calendar/CalendarView.swift`）、验证说明 `docs/screenshots/bgmlist-airing-times/README.md`。
- 上一版 AniList 调查已废弃；保留在 Git/会话历史，不作为当前方案。
