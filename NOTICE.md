# Doki NOTICE

Doki 使用、对接或参考了以下第三方组件、公开数据与社区生态。各条目的许可证与服务条款均以其上游仓库或站点为准；本文件不代替各许可证全文。

## 第三方代码与权重依赖

| 组件 | 用途 | 许可证 | 来源 |
| --- | --- | --- | --- |
| SwiftSoup | HTML/CSS 解析（网页片源规则） | MIT | https://github.com/scinfu/SwiftSoup |
| ArtCNN（C4F16 / C4F16_DS / C4F32 / C4F32_DS 预训练权重与纯亮度超分拓扑） | 实时二次元 2× 超分与流媒体去噪修复（Doki 原生 Metal Winograd 实装） | MIT | https://github.com/Artoriuz/ArtCNN |
| Anime4K（历史算法与着色器设计参考） | 早期实时二次元超分架构参考 | MIT | https://github.com/bloc97/Anime4K |

> Doki 客户端目标未并入任何 GPL / AGPL 许可证代码。

## 公开数据源与社区接口

| 服务 / 数据 | 用途 | 许可证 / 条款 | 来源 |
| --- | --- | --- | --- |
| Bangumi | 条目、分集、社区评分与收藏台账基准 | 站点条款 | https://bgm.tv |
| bangumi/Archive | 可选离线归档加速源站（`scripts/bgm-archive`）公开数据 | 仓库条款 | https://github.com/bangumi/Archive |
| TMDB | 视觉封面、分集剧照、厂牌 Logo 与中文元信息（TMDB-First） | TMDB API Terms | https://www.themoviedb.org |
| 弹弹play | 开放弹幕网络与作品剧集匹配 | 站点条款 | https://www.dandanplay.com |
| bangumi-data | 放送时刻、作品元数据与目录搜索别名种子 | CC BY 4.0 | https://github.com/bangumi-data/bangumi-data |
| bgmlist | 每季放送时刻表 | CC BY 4.0 | https://bgmlist.com |
| TheIntroDB | 社区片头/片尾跳过时间点接口 | 服务条款 | https://theintrodb.org |
| AniSkip | 社区片头/片尾跳过时间点接口 | MIT / API 条款 | https://aniskip.com |
| ARM (`arm.haglund.dev`) | 跨平台动画条目 ID 映射桥梁 | 站点条款 | https://arm.haglund.dev |

## 社区生态兼容致谢

以下独立开源项目为外部订阅规则格式兼容或交互设计提供了宝贵参考，Doki 未直接引入其上游源代码：

- **Kazumi**（https://github.com/Predidit/Kazumi）：XPath 番剧规则生态格式兼容参考
- **Animeko**（https://github.com/open-ani/animeko）：聚合订阅格式兼容与跨端追番交互启发

---

This product uses the TMDB API but is not endorsed or certified by TMDB.

文档与预览截图中展示的动画海报、剧照、角色与标题商标版权均归各自版权方及制作委员会所有，仅作开源客户端界面展示用途。Apple、Apple TV、iPhone、macOS、tvOS、iOS 与 Liquid Glass 等商标归 Apple Inc. 所有；Doki 与 Apple、Bangumi、TMDB、弹弹play 均无官方隶属或认证关系。

本仓库不包含任何账号凭据、服务密钥、同步口令或真实在线视频站点规则。
