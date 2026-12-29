# 文档入口

> **有效规范只有 2 份**（`AGENTS.md` 与 `PROJECT_SPEC.md`），外加实时摘要 `CURRENT_STATE.md` 与操作手册 `SETUP.md`。历史批次、旧 ADR 与已实装设计提案统一归档在 `docs/archive/`，按需追溯，不作为现行指令。

## 日常必读 / 按需读

| 文件 | 唯一职责 | 何时读取 |
|---|---|---|
| [CONTRIBUTING](../CONTRIBUTING.md) | 面向开源协作者与 AI 工具的完整上手指南（环境、TMDB/弹弹play/Relay、可选服务端、红线与 PR 流程） | 新协作者首次参与时读 |
| [AGENTS](../AGENTS.md) | 工程、授权、原生 UI 纪律及编码工具启动上下文 | 每次任务先读 |
| [CURRENT_STATE](handoff/CURRENT_STATE.md) | 短摘要（≤ 250 行）：三端当前交付状态、最新验证基线与活跃缺口 | 每次任务先读 |
| [PROJECT_SPEC](PROJECT_SPEC.md) | 唯一有效的功能、架构、Apple 原生 UI、协议与验收规范 | 只读本次相关章节 |
| [SETUP](SETUP.md) | 本机工具、签名与限核构建、服务凭据、三端 lane 与测试命令 | 构建/配置/测试时读 |

根目录 [README](../README.md) 仅作项目介绍与入口。

## 活跃设计文档

| 文件 | 内容 | 边界 |
|---|---|---|
| [MULTIPLATFORM_PLAN](design/MULTIPLATFORM_PLAN.md) | 早期三端生态协同设计蓝图与 M0–M8 里程碑 | 历史设计参考，不替代 `PROJECT_SPEC` |

## 活跃日志与决策（仅保留近期窗口）

| 文件 | 内容与边界 |
|---|---|
| [WORK_LOG](handoff/WORK_LOG.md) | 近期活跃批次的执行命令、证据路径与首次失败记录（非设计指令） |
| [DECISIONS](architecture/DECISIONS.md) | 近期活跃架构决策（ADR-270 起）；旧决策见下方归档 |

## 只读历史归档（按需追溯）

| 文件 | 内容 |
|---|---|
| [WORK_LOG-archive](archive/WORK_LOG-archive.md) | 2026-10 至 2026-12-13 历史工作日志 |
| [DECISIONS-001-229](archive/DECISIONS-001-229.md) | ADR-001 至 ADR-229 历史架构决策 |
| [DECISIONS-230-269](archive/DECISIONS-230-269.md) | ADR-230 至 ADR-269 历史架构决策 |
| [HISTORY](HISTORY.md) | 早期退役方案、Hub 历史协议与文档合并快照 |
| `docs/archive/design/` | 已实装的早期 tvOS 重设计提案：[CALENDAR](archive/design/CALENDAR_REDESIGN.md) · [CALENDAR_TIME](archive/design/CALENDAR_TIME_SOURCE.md) · [CATALOG](archive/design/CATALOG_REDESIGN.md) · [PLAYER_UX](archive/design/PLAYER_UX_REDESIGN.md) · [SETTINGS](archive/design/SETTINGS_REDESIGN.md) · [TRACKING](archive/design/TRACKING_REDESIGN.md) · [TV_PAGES](archive/design/TV_PAGES_REDESIGN.md) |

## 维护纪律

- `CURRENT_STATE.md` 严守短摘要上限（`check-docs.py` 硬门禁：≤ 250 行 / ≤ 25 KB / 禁止顶部堆叠历史任务长块）；批次详文写 `WORK_LOG.md`，定期滚动归档。
- 运行 `python3 scripts/check-docs.py` 校验本地链接、表格、围栏、体积预算与隐私边界；文档检查不替代编译、接口或播放验收。
