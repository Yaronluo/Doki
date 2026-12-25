# Doki 片源订阅规范（纯外部聚合链接）

Doki 主仓库与开源发行安装包**不再内置任何真实在线视频站点规则**（0 内置片源）。所有在线片源均通过用户手动添加的公开 HTTPS 聚合订阅链接、网页一键唤起链接（`doki://subscribe?url=...`）、或构建期私密配置（`.local/build-config.json`）中可选注入的默认订阅链接加载，并在本机离线缓存。

## 一、如何添加聚合订阅链接

1. **客户端内添加**：在 iOS / macOS / tvOS 打开「设置 → 播放源 → 片源订阅」，点击「添加聚合订阅链接」，粘贴公开 HTTPS `.json` 地址，预览可用在线源数量与跳过项统计后一键确认添加。
2. **一键唤起链接**：支持在网页或文档中使用：
   `doki://subscribe?url=https%3A%2F%2Fexample.com%2Fsources.json&name=%E8%81%9A%E5%90%88%E6%BA%90`
   打开后客户端始终弹出预览确认页，绝不静默添加。
3. **跨设备同步（解决 Apple TV 输入长链接）**：开启可选自建 `SyncServer` v4 同步后，订阅链接与名称会自动经 `source_subscription` 偏好同步到各端（仅同步链接元数据，各端本地独立拉取与缓存规则）。
4. **构建期可选默认聚合链接**：在 git 忽略的 `.local/build-config.json` 中为任意档位（`personal` / `friends` / `public`）配置 `defaultSourceSubscriptionURL` 与可选 `defaultSourceSubscriptionName`，由 `scripts/embed-build-config.py` 混淆打包进 `DokiBuiltInConfig.bin`。用户仍可在客户端随时停用或删除该默认订阅。

## 二、兼容的聚合 JSON 格式

客户端解码器（`SourceRuleCatalog.decodeSubscription`）统一支持以下顶层结构（体积上限 2 MiB，单订阅最多 150 条）：

1. **Doki 聚合目录**：`{ "name": "...", "version": 1, "rules": [ ... ] }`
2. **Kazumi 番剧规则生态**：支持 `Predidit/KazumiRules` 风格的 `index.json` 规则仓链接（客户端自动并发展开拉取各 `<name>.json` 规则文件）、合集 JSON 数组、单条 Kazumi XPath 规则 JSON 及 `kazumi://` Base64 字符串导入；基于 Apple 系统内置 `libxml2` 实现原生 XPath 1.0 搜索/选集（`kazumi-xpath`），播放页优先 HTML/iframe 提取，iOS/macOS 自动回退 `WKWebView` 嗅探。
3. **Animeko / MajoSissi / CreamyCake 社区聚合链接**：`{ "mediaSources": [ ... ] }`、`{ "exportedMediaSourceDataList": { "mediaSources": [ ... ] } }`（亦兼容 `configs` / `sources` / `data` 键名与顶层数组 `[...]`）。
4. **苹果 CMS 聚合包（TVBox / ZY-Player / LibreTV / MoonTV）**：支持 `{"sites": [...]}` / `{"tbl_site": [...]}`（自动提取 `type: 1` 苹果 CMS JSON 站点，跳过 `type: 3` Android jar 爬虫）及 `{"api_site": {...}}` 字典格式。
5. **字段自动兼容**：
   - 支持 `stableID` 或 Animeko 的 `id` 作为稳定标识（`provenance` 为可选）。
   - `arguments.tier` 同时兼容数字 `0..4` 与 Animeko 字符串 `"t0"`~`"t4"`。
   - URL 仅接受公开 `https://`，允许普通查询参数（如 `?raw=1`、`?v=2`），拦截账密及 `token`/`key`/`auth`/`secret` 等凭据参数。
6. **宽容跳过机制**：遇到聚合包中混有的 BT / 磁力 / RSS / Android jar 爬虫 / Emby / Jellyfin 等非在线源或暂未适配格式时，不会整包拒收，而是自动跳过并向用户展示精确统计。

## 三、支持的解析工厂

- `web-selector` v2：通用 CSS 选择器 / JSONPath / `linkTemplate` / 多镜像 / 无网沙箱 `JavaScriptCore` 白名单解签；`requiresWebKit: true` 在 tvOS 自动过滤。
- `kazumi-xpath` v1：原生 `libxml2` XPath 1.0 番剧规则引擎（支持 GET / POST 搜索、多线路选集、HTML/iframe 直提与 iOS/macOS `WKWebView` 嗅探回退）。
- `maccms-json-api` v1：苹果 CMS 公开 JSON 接口原生适配器。
- `anime1-native` v1 / `xifan-next-native` v1：固定协议原生适配器。

## 四、将独立规则目录打包为聚合 JSON

若你在独立仓库维护自己的站点规则，可用仓库内置工具校验并打包为单个聚合 JSON 后托管到 GitHub Pages / jsDelivr / Cloudflare R2：

```bash
python3 scripts/build-source-catalog.py \
  --source-dir /path/to/your-rules-dir \
  --output /path/to/doki-sources.json \
  --name "我的片源聚合"
```

## 五、格式示例（纯占位演示，非真实站点）

```json
{
  "name": "示例聚合源",
  "version": 1,
  "rules": [
    {
      "stableID": "example-web-source",
      "factoryId": "web-selector",
      "version": 2,
      "arguments": {
        "name": "示例站点",
        "tier": 0,
        "networkHint": "direct",
        "searchConfig": {
          "searchUrl": "https://example.com/search?wd={keyword}",
          "subjectFormatId": "a",
          "channelFormatId": "index-grouped",
          "selectorSubjectFormatA": {
            "selectLists": "a.item[href]"
          },
          "selectorChannelFormatFlattened": {
            "selectEpisodeLists": ".episode-list",
            "selectEpisodesFromList": "a[href]"
          }
        }
      }
    }
  ]
}
```
