# 安全政策（Security Policy）

感谢你关注 **Doki** 的安全性。

## 报告安全漏洞

如果你发现了安全隐患（例如：凭据/Token 泄漏路径、跨源重定向头部泄漏、本地代理 SSRF/路径穿越、外部订阅解析漏洞等），**请勿直接发布公开 Issue**。

请通过以下方式私下反馈：

- 前往本仓库 **Security → Advisories → Report a vulnerability** 提交 GitHub Private Security Advisory。

提交时请尽量附带：受影响的平台与模块、最小复现步骤、潜在影响范围，以及（如有）建议修复方向。我们会在确认后尽快响应并同步修复进度。

## 安全与隐私边界说明

- **零内置密钥与零内置片源**：主仓库与开源源码不包含任何个人 API Key、同步口令、Apple Team ID 或真实在线视频站点规则。
- **本机凭据隔离**：Bangumi 令牌、TMDB / 弹弹play 自定义凭据、AI 模型 API Key 与 SyncServer 设备令牌均保存于系统 Keychain；密码永不落盘。
- **域隔离与防泄漏**：账号 `Authorization` / `Cookie` 仅发往 Bangumi 官方域或用户/自建可信加速域，绝不转发给第三方片源站或公共归档源站；跨源重定向（最多 3 跳）自动丢弃凭据与签名头。
- **非静默导入**：所有 `doki://subscribe` 外部订阅唤起均强制弹出预览确认界面，绝不静默写入规则。
