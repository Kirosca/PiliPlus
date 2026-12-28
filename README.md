<div align="center">
  <img width="160" height="160" src="assets/images/logo/logo.png" alt="PiliPlus logo" />
  <h1>PiliPlus（定制版）</h1>
  <p>基于 Flutter 开发的 BiliBili 第三方定制客户端 —— <b>去算法推荐 · 自定义选推频道 · 布尔筛选语法 · 12 维视频品质评分</b></p>

  <p>
    中文 | <a href="README.en.md">English</a>
  </p>

  <p>
    <a href="https://github.com/Kirosca/PiliPlus/releases"><img src="https://img.shields.io/github/v/release/Kirosca/PiliPlus?include_prereleases&label=Release" alt="Latest Release" /></a>
    <a href="https://github.com/Kirosca/PiliPlus/stargazers"><img src="https://img.shields.io/github/stars/Kirosca/PiliPlus" alt="GitHub Stars" /></a>
    <a href="https://github.com/Kirosca/PiliPlus/releases"><img src="https://img.shields.io/github/downloads/Kirosca/PiliPlus/total" alt="GitHub Downloads" /></a>
    <img src="https://img.shields.io/github/repo-size/Kirosca/PiliPlus" alt="Repo Size" />
    <a href="LICENSE"><img src="https://img.shields.io/github/license/Kirosca/PiliPlus" alt="License" /></a>
  </p>

  <p>
    <a href="#核心定制特性">核心定制特性</a> ·
    <a href="#筛选语法速查">筛选语法速查</a> ·
    <a href="#下载与平台支持">下载与平台支持</a> ·
    <a href="docs/FAQ.md">常见问题 FAQ</a> ·
    <a href="#继承自上游的基础功能">基础功能</a> ·
    <a href="#开源协议与致谢">协议与致谢</a>
  </p>
</div>

<br/>

<div align="center">
  <img src="assets/screenshots/510shots_so.png" width="32%" alt="mobile screenshot 1" />
  <img src="assets/screenshots/174shots_so.png" width="32%" alt="mobile screenshot 2" />
  <img src="assets/screenshots/850shots_so.png" width="32%" alt="mobile screenshot 3" />
  <br/>
  <img src="assets/screenshots/main_screen.png" width="96%" alt="desktop screenshot" />
</div>

<br/>

## 核心定制特性

> [!NOTE]
> 本页介绍对应当前最新源码（即将发布的 **v2.2.2-v5**）。其中「去掉算法推荐、12 维视频品质评分与热更新、多频道选推排序/筛选/模板库、单视频黑名单、封面观看历史进度条、虚化本地秒切」等特性尚未包含在现有 Release（`v2.1.2-v4`）中，将随 v5 正式发版上线（也可拉取 `main` 分支自行编译抢先体验）。

本项目基于上游 [bggRGjQaUbCoE/PiliPlus](https://github.com/bggRGjQaUbCoE/PiliPlus) 持续深度定制与同步，致力于打造**去信息流噪音、按需精准选片、可跨端同步**的纯净 B 站客户端。

### 1. 🎯 首页多频道「选推」（Custom Feed）
- **告别黑盒算法**：在首页自由创建多个独立「选推」Tab（不限数量），按个人兴趣自由组合标题关键词、`#标签`、`@UP主` 与 `-排除` 规则生成专属信息流。
- **精细化频道筛选**：每个频道独立支持 **排序方式**（默认 / 播放多 / 新发布 / 弹幕多 / 收藏多 / 评论多）、**发布时间 / 内容时长 / 内容分区** 三项筛选，以及 **仅精选** 即时过滤。
- **开箱即用与分享**：内置 **8 套预设频道模板库**（硬核科普、AI 前沿、数码评测、高分影评、历史人文、编程开发、纪录片、效率工具），支持单频道分享码及全频道 JSON 导入导出。
- **顺手交互与防风控**：左下角随滚隐藏悬浮胶囊支持**单击无损回第 1 页捞新**（加载中可随时点取消回滚）与**长按 1 秒确认清空重拉**；底层配备全局单并发有序请求调度器与远端 Tab 内存自动回收。

### 2. 🔍 搜索去算法推荐 & 高级布尔筛选语法
- **去掉算法推荐（默认开启）**：自动补全全时段发布时间锚点，消除 B 站搜索接口默认混入的无关算法推荐内容，还原干净搜索结果。
- **高级布尔筛选语法**：搜索页默认关闭按需一键开启，选推频道独立默认开启；支持多分支 OR（`|`）、AND（空格）、三维排除（`-词` / `-#标签` / `-@UP主`）、引号精确匹配与繁简归一化，并内置充电专属、课堂、竖屏过滤。
- **虚化显示模糊内容**：将未命中严格语法的视频灰阶降透并置后展示，既降低噪音又避免误杀；切换「虚化显示」与同词「筛选语法」均支持 **0ms 本地即时重算**，无需重复请求网络。
- **高效看片视图**：搜索页支持品质药丸单选过滤、窄屏双列展示与结果卡片防闪烁优化。

### 3. 🏆 12 维视频品质评分与云端热更新
- **一眼辨别含金量**：基于播放量、赞播比、藏播比、弹幕密度、时长权重等维度综合评定 12 类品质标签（如殿堂神作、硬核干货、口碑爆棚、高能弹幕、谨慎观看等），点进视频前快速排雷选片。
- **8 大页面全覆盖**：已接入搜索、选推、热门、排行榜/分区、相关视频、入站必刷、每周必看、UP 主空间视频搜索，支持按页面独立开关、显性评分开关与「仅精选」过滤。
- **评分规则云端热更新**：支持多源并发竞速 + ETag 304 静默检查更新，无需重新安装 App 即可同步最新门槛与词条；在品质设置页右上角可随时查看完整评分体系与更新记录。

### 4. 🧹 专注净化与便捷增强
- **置顶「定制设置」**：所有高频定制开关集中收纳在设置页首位，触手可及。
- **一键开关评论 / 弹幕**：默认关闭评论与弹幕减少情绪干扰（可随时一键开启），动态评论与专栏评论拆分独立控制；首页标签页全部关闭时彻底留白，不再兜底推荐流。
- **全站单视频黑名单**：在任意视频卡片菜单一键「拉黑此视频」，于首页推荐、选推、搜索、热门、排行榜与相关视频中统一隐藏；支持在「隐私设置 → 单视频黑名单」中搜索与解除。
- **全站封面观看历史进度条**：复刻历史记录页视觉样式，自动同步账号云端观看进度，退出视频页第 0 帧无闪刷新，支持按需开关。
- **离线缓存无损 MP4 导出**：一键将本地离线缓存的音视频流合并导出为标准 MP4 文件。

### 5. ☁️ 跨端 WebDAV 全量配置同步
- 沿用统一「备份设置 / 恢复设置」入口，单文件 `piliplus_settings.json` 自动涵盖原版全部设置与全部定制配置（选推频道与规则、单视频黑名单、品质与净化开关）。
- 恢复配置后内存状态即时生效，无需重启 App，并向下兼容旧版分平台备份文件。

---

## 筛选语法速查

| 语法示例 | 含义说明 |
| :--- | :--- |
| `AI 教程` | 标题同时包含 `AI` **且** 包含 `教程`（AND） |
| `Rust \| Go` | 标题包含 `Rust` **或** 包含 `Go`（OR 分支） |
| `相机 -开箱 -广告` | 包含 `相机`，且标题中**排除** `开箱` 与 `广告` |
| `#科普 -#营销号` | 视频标签匹配 `科普`，并**排除**标签含 `营销号` |
| `@影视飓风 -@搬运号` | 匹配指定 UP 主，或**排除**指定 UP 主 |
| `"GPT-4o"` | 双引号/单引号精确匹配完整短语（内置繁简自动归一化） |

> 更多使用细节、风控说明与常见问题请查阅 **[常见问题 FAQ](docs/FAQ.md)**。

---

## 下载与平台支持

- **GitHub Releases**：[前往下载最新版](https://github.com/Kirosca/PiliPlus/releases)
- **Gitee 国内镜像**：[piliplus_download Releases](https://gitee.com/Kirosca/piliplus_download/releases)
- **常见问题**：[docs/FAQ.md](docs/FAQ.md)

| 平台 | 支持状态 | 说明 |
| :--- | :---: | :--- |
| **Android** | ✅ | 手机与平板自适应布局，支持 App 内自动检查更新 |
| **Windows** | ✅ | 提供安装版（EXE）与便携版（ZIP）；首次运行若触发 SmartScreen，点「更多信息 → 仍要运行」 |
| **Linux** | ✅ | 提供 AppImage / DEB / RPM / tar.gz |
| **macOS** | ✅ | 若提示「已损坏」或无法验证开发者，执行 `xattr -cr /Applications/PiliPlus.app` 即可 |
| **iOS** | ✅ | 提供未签名 IPA，需自行签名安装 |

---

## 继承自上游的基础功能

<details>
<summary><b>📦 点击展开查看继承自上游 PiliPlus 的完整基础功能清单</b></summary>

### 平台与架构
- 跨平台 Flutter 客户端（Android / iOS / Pad / Windows / Linux / macOS）
- Material 3 界面重构、亮色/暗色/跟随系统主题、横屏与平板多列适配

### 播放与媒体
- 硬件加速、画质/音质/解码格式预设、高帧率、超分辨率、记忆播放、自动全屏、PIP 画中画
- 手势控制：双击播放/暂停/快进快退、垂直滑动调亮度/音量、水平滑动进度预览缩略图、长按 2 倍速
- 弹幕（普通/高级/合并/会员彩色/直播弹幕、点击悬停交互）、字幕大小调节、SponsorBlock、高能进度条、跳过番剧片头片尾、AI 原声翻译
- 音频播放、DLNA 投屏、离线缓存/播放、视频截取动图、Live Photo、互动视频、课堂视频

### 浏览、互动与账号
- 推荐/热门/番剧/直播分区/排行榜/入站必刷/每周必看/动态/专栏/合集
- 多账号支持、Cookie/扫码/短信/极验登录、无痕模式、游客模式
- 收藏夹与稍后再看管理（新建/编辑/排序/复制/移动/多选删除）、观看历史、关注分组管理、粉丝管理
- 评论与楼中楼（热度/时间排序、查看对话、置顶/取消置顶、点踩、带图评论、记笔记、保存评论/动态、发评反诈）
- 站内私信（发图、撤回、置顶、折叠消息、转发分享视频/番剧/动态/专栏/直播）
- 屏蔽黑名单用户与带货动态/评论、投币/三连动画、追番/订阅合集、发起投票、SuperChat

</details>

---

## 开源协议与致谢

本项目遵循 **[GNU General Public License v3.0 (GPL-3.0)](LICENSE)** 开源协议。

### 衍生声明与免责说明
- 本项目基于 [bggRGjQaUbCoE/PiliPlus](https://github.com/bggRGjQaUbCoE/PiliPlus) 进行二次开发，并在此基础上新增与重构了多频道选推、搜索去算法推荐、布尔筛选语法、12 维视频品质评分热更新、单视频黑名单、全站观看进度条与 WebDAV 全量同步等模块。
- 本项目为个人兴趣开发，仅用于学习与技术交流，请于下载后 24 小时内删除；所用接口均收集自公开途径，不提供任何破解或绕过付费内容。

### 致谢
- 上游与开源脉络：[bggRGjQaUbCoE/PiliPlus](https://github.com/bggRGjQaUbCoE/PiliPlus) · [orz12/PiliPalaX](https://github.com/orz12/PiliPalaX) · [guozhigq/pilipala](https://github.com/guozhigq/pilipala)
- 核心参考与依赖：[bilibili-API-collect](https://github.com/SocialSisterYi/bilibili-API-collect) · [media-kit](https://github.com/media-kit/media-kit) · [flutter_meedu_videoplayer](https://github.com/zezo357/flutter_meedu_videoplayer) · [dio](https://pub.dev/packages/dio)

---

## Star History

<a href="https://www.star-history.com/#Kirosca/PiliPlus&Date">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/svg?repos=Kirosca/PiliPlus&type=Date&theme=dark" />
    <source media="(prefers-color-scheme: light)" srcset="https://api.star-history.com/svg?repos=Kirosca/PiliPlus&type=Date" />
    <img alt="Star History Chart" src="https://api.star-history.com/svg?repos=Kirosca/PiliPlus&type=Date" />
  </picture>
</a>
