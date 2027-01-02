# Antigravity 会话与跨机交接文档 (Project Handover)

> **更新时间**：2026-12-29  
> **当前分支**：`dev-sync-2.2.1`（本地最新基线含 `5d794cb6d`；`v2.2.1-v5` 暂缓打 tag，待发版前收尾完成后统一发布）  
> **分支现状总览**：
> - `dev-sync-2.2.1`：**当前主力开发分支**（已合入上游官方 `upstream/main`，升级至 Flutter 3.50.4 / Dart 3.14.4 / AGP 9.1.1 / Java 21）；
> - `origin/feat/选推外部规则热更新`：远端旧版热更新参考分支（`b965f79b9`，未合入；后续热更新以油猴脚本方案为准，不直接照搬）；
> - `origin/2.2.1-ai总结`：远端独立实验分支（`3986ddc4f`，领先 8 个提交，未合入）；
> - `dev-sync-2.2.0.2`：2.2.0.2 开发分支（历史记录，远端状态需按需核对）；
> - `main`：**主线基准**（本地与 `origin/main` 保留在 `1565102f1`，未受任何擅动）；  
> **核心铁律**：
> 1. **分支边界原则**：`main` 为干净稳定的主线基准，所有日常开发、调试与迭代**必须且仅在 `dev-*` 分支上进行**。**严禁擅自合并或推送 `main` 分支，除非用户下达明确指令**。
> 2. **打包管理准则**：**严禁自动触发打包！仅当用户明确发出【触发打包】口令时，才通过 `workflow_dispatch` 触发不打 tag 的 CI 构建。**
> 3. **提交信息规范**：所有 Git 提交信息（commit message）**统一使用中文**。

> **最新基线进度（2026-12-22）**：在 2026-12-12 基线（置顶「定制设置」、拆分动态/专栏评论开关、一键开关评论/弹幕、详情页默认自动播放、选推配额轮询与 `localCache` 缓存迁移、`BiliUpdate` ABI/Windows 增强、全站卡片统计行防溢出、去掉选推无限回绕）之上，2026-12-13 完成：修复搜索筛选语法关闭仍生效、修复首页 Tab 回顶命中区与新选推 Tab GetX 泛型键错位、回退音频输出（`opensles` 优先）与帧同步默认值（`display-resample`）、移除选推上拉删头并收紧深扫上限至 3 轮、关闭语法保留黑名单 UP 过滤、新增频道级「仅精选」即时过滤与左下角随滚隐藏悬浮胶囊（联动品质总开关与三种底栏避让；刷新按钮拆分单击无损回第 1 页捞新与长按 1 秒确认清空重拉）、精简频道管理页卡片为 `Switch + ⋮`（含仅精选开关与规则 Chip 预览）、修复桌面语义树与非 ASCII 路径 CMake 缓存崩溃；2026-12-20 拉取 `f8f093c3c`（动态外露评论接入显示动态评论开关控制），确认「一键开关弹幕」文案已对齐实际范围（视频/番剧弹幕/直播弹幕，不改动直播间底栏控件），并将 `bili_feed_quality_sort_test.dart` 重命名为 `bili_feed_curated_only_test.dart`；2026-12-21 合并上游 `upstream/main`（`217fb54f5..72422c23d`，升级至 Flutter 3.50.3、Java 21 与 UI 重构），修复 Windows 桌面端根节点 AXTree 语义树刷屏报错、扫码登录窄窗口溢出、专栏/动态页合并残留与 `dlna_dart 0.1.4` 投屏控制 URL 畸形路径，新增 `scripts/dev-入口.ps1` 与 `scripts/check-and-patch.ps1` 开发入口及补丁脚本；2026-12-21~22 完成选推左下角悬浮胶囊精简优化（移除「仅精选」快捷按钮并保留频道管理页入口与底层过滤；新增 `SpinningRefreshIcon` 刷新旋转动画，支持点击中途取消刷新并无损快照回滚）及选推频道规则页复用搜索页「发布时间 / 内容时长 / 内容分区」三项筛选（抽离共享组件 `VideoSearchFilterSections` / `VideoSearchFilterHelper`，支持单边自定义日期、持久化与新旧格式单频道导入导出，68 项选推单测全绿，`ef0374888`）；2026-12-22 晚间完成「选片与净化」三大核心模块与深度修复（`a4c044bd6..35b0d44ea`）：① 品质评分规则外部热更新（共享油猴脚本 `quality-rules.json`，3 源 3s 并发竞速 + ETag 304 + 并发合流 + 右上角底部抽屉「更新记录/评分体系」双页签，全部品级门槛文案与 `q-low-sample` 说明随热更新动态生成）；② 单视频黑名单（`BiliVideoBlacklistService` + 隐私设置管理页，现已扩展至选推、视频/综合搜索、首页 Web/Desktop/App 推荐、热门、排行榜与相关视频）；③ 全站封面观看历史进度条（`BiliHistoryProgressService` + 复用原版 `HistoryItem` 样式 + 水位隔离 + 账号/心跳账号切换同步 + 按 `bvid` 细粒度刷新 + 播放预热 + `didPop` 第 0 帧零闪烁 + 节流落盘）；④ 筛选弹窗统一 `0.9` 高度 + 拖拽条 + 连续多选草稿与重置；⑤ 统一 WebDAV 全量跨端备份（保留唯一「备份设置 / 恢复设置」入口，写入跨端共享 `piliplus_settings.json`，恢复时自动兼容回退旧版 `piliplus_settings_<platform>.json` 且恢复后即时重载定制模块内存状态）；2026-12-23 凌晨完成内置 8 套预设频道模板库与全项目深度隐患治理（`110fc8664..650f96754`，13 项原子修复）：涵盖品质规则热更新防 CDN 滞后降级、WebDAV 临时文件原子覆盖、备份恢复热重载首页 Tab 与选推控制器、请求调度器 `cancelAll` 在途取消与跨泛型安全、历史进度冷同步 412 水位保护及退后台立即落盘、删除频道同步清理 `localCache`、`BiliUpdate` 报错提示/预发布过滤/手势防泄漏、频道弹窗 `dialogCtx.mounted` 与控制器释放、选推列表按启用规则数动态上限（1000 条/规则）与去重写盘优化、搜索评分缓存随热更新失效、过滤引擎引号 `|` 兼容与黑名单外提、iOS/本地构建脚本修复与单测外网请求隔离。

---

## 1. 历史同步快照 (2026-12-05，归档)

> 以下为 `4fca035be` 时点的历史记录；其中“频道上限 10 个”已在后续提交中取消，“工作区干净”等状态仅代表当时快照，当前进展请以顶部基线及第 2、3 节为准。

### ① 当时拉取与本地提交
- **拉取远端**：`origin/dev-sync-2.2.1` 由 `865dc4d3a` 快进至 `9a0521e38`，共 12 个提交，主要内容为多频道选推、分享码导入导出、搜索时长过滤与刷新修复。
- **本地新增提交**：
  - `5b681d5f6` — 选推频道数量上限 10 个、名称上限 5 字（后续已移除数量上限，保留名称 5 字上限）；
  - `10cac67af` — 新增 `docs/quality_scoring_api_probe.md` 接口实测记录；
  - `4fca035be` — 纳入交接文档。
- **当时工作区状态**：本地 `dev-sync-2.2.1` 与 `origin/dev-sync-2.2.1` 同步至 `4fca035be`，工作区干净。
- **云端打包**：2026-12-05 通过 `workflow_dispatch` 触发 Run #47441031335（未打 tag，不生成 Release）。

---

## 2. 自研功能与核心模块状态核查

- **自研信息流引擎（`bili_feed`）**：
  - 检索过滤、多维度打分、规则引擎及设置界面均完整就绪。
- **多选推频道（Custom Feed）**：
  - 支持无限个首页选推 Tab（名称最多 5 字），频道管理页支持新建/重命名/启停/排序/删除及整体导入导出；
  - 已接入全局单并发有序请求调度器（`BiliFeedRequestScheduler`：刷新优先、按频道 `order` 升序、180ms 间隔、同频道合并与取消）与远端 Tab 控制器回收（保留当前及相邻 ±2 个 Tab）。
- **视频品质评分（一期及二期全量已完成）**：
  - 1:1 移植 `bilibili-quality-scoring.js` v3.1.3 核心算法至 `lib/bili_feed/core/bili_quality_scoring.dart`，并用 Node 生成覆盖 12 类品级的 golden vectors 对拍单测；
  - 修复 `SearchStat.fromJson` 收藏字段（`favorites` 复数），补齐 `typename` / `tag` / `favorite` / `reply` 及 gRPC `Arc.archive` 适配器；
  - 封面左上角 `QualityBadge` 已接入 8 个数据完整页面（搜索、选推、热门、排行榜/分区、相关视频、入站必刷、每周必看、UP 主空间内视频搜索），设置页 `BiliQualitySettingPage`（路由 `/qualityBadgeSetting`）与搜索/选推快捷开关默认全开；
  - 二期全部落地：搜索页单选品质药丸筛选栏、全局仅精选/显性评分开关、语法虚化显示、窄屏双列展示、置顶「定制设置」一级页、选推频道级「仅精选」（联动品质总开关）、外部规则热更新（与油猴脚本共用 `quality-rules.json`，含并发合流与动态门槛说明抽屉）。选推流内品质分排序模块已移除。
- **离线缓存无损 MP4 导出服务**：
  - `lib/bili_feed/core/bili_export_service.dart` 正常。
  - 原生交互通道 `AndroidHelper.java` 与 `MediaHelper.java` 均已完成适配。

---

## 3. 待办功能备忘录 (Feature Backlog)

### ✅ 备忘需求 1：单视频点踩/屏蔽黑名单机制（已完成）
- **已落地（✅）**：`BiliVideoBlacklistService` 持久化至 `GStorage.setting`（`blacklistedBvids`，上限 2000），全站视频卡片 `VideoPopupMenu` 提供「拉黑此视频」，「隐私设置 -> 单视频黑名单」（`/videoBlacklist`）支持搜索与解除拉黑；过滤已覆盖选推、视频/综合搜索、首页 Web/Desktop/App 推荐、热门、排行榜与视频详情页相关推荐。

### ✅ 备忘需求 2：选推「UP 主精选」独立频道类型（直连空间投稿 gRPC，已完成）
- **背景与演进**：早期方案曾尝试在通用关键词规则里用 `@"UP主名"` 隐式分流直连空间 gRPC（完整探索留档于 `origin/feat/up主空间直连` `3155924c6`），后经产品评估为避免外层「筛选语法/排序/主分区」冲突与理解成本，最终升级为对标 NewPipe 分组 / X Lists 的**频道级二选一架构**。
- **已落地（✅）**：
  1. **数据模型与兼容**：`BiliFeedChannel` 新增 `channelTypeName`（`keyword` 关键词选推 / `upSpace` UP 主精选），`BiliFeedRule` 新增 `upMid` / `upFace`；所有旧频道与旧备份默认无损识别为 `keyword`，单频道与全频道导入/导出完整保留频道类型与 UP 信息并阻止跨类型误导。
  2. **新建与管理 UI**：`BiliFeedChannelsPage` 新建选推弹窗顶部二选一「关键词 / UP主」，创建 UP 主频道后自动进入设置页；管理页卡片以 `UP主` 徽章与「X 位 UP 主」文案区分。
  3. **UP 主专属设置页与搜索点选**：`BiliFeedSettingPage` 在 UP 主频道模式下仅展示原生支持项（仅精选 + 仅含时间与时长的内容筛选 + 头像/UID/启停/拖拽排序列表），隐藏「筛选语法」「排序方式」「内容分区」「重置默认规则」；点击「添加 UP 主」弹出搜索选择底窗（`BiliUpSpaceService.searchUsers`），展示头像、昵称、粉丝与投稿数，点选即加入并持久化 `mid`。
  4. **空间直连与混排引擎**：`BiliUpSpaceService.fetchSpacePage` 直接按持久化 `mid` 调 `SpaceGrpc.searchArchive(keyword: '')`（0 反查请求、无 50 页上限、完整 `stat` 支持品质评分与仅精选）；多 UP 固定采用「均衡配额（每批 15 条均分）+ 批内按发布时间倒序」，复用现有节流与跨频道调度防风控机制；已补充 6 项单测与 Widget 测试，全量 `test/bili_feed/` 156/156 通过。

### 📌 备忘需求 3：选推流“点踩”交互联动与动态规则反向生成
- **目标**：在用户浏览选推流点踩时，支持一键追加屏蔽规则（如 `-@UP主` 或 `-#Tag`）并即时淡出。

### 📌 备忘需求 4：用户评价与视频质量问卷反馈系统
- **目标**：收集真实用户对优质视频与低质营销号的评判标准，建立规则推荐包与数据模型。

### 🚧 备忘需求 5：多选推频道 (Custom Feed) 与首页大头针 📌 Pin 架构规划 (Bluesky 模式)（部分完成）
- **已完成（✅）**：首页按频道展开多个 Tab，`enabled` 等价于 Pin/取消 Pin；频道管理页卡片已精简为 `Switch + ⋮`（含「仅精选」快捷开关与规则 Chip 预览）；支持分享码与全频道 JSON 导入导出。
- **待补**：Pin 交互的进一步产品化（如独立的大头针管理面板）。

### 📌 备忘需求 6：可远程动态更新的社区信息流订阅体系 (Community Feeds & Remote Sync)
- **目标**：对标 Bluesky Feed Generator，用户可订阅远程规则源并静默自动热同步。

### ✅ 备忘需求 7：视频品质评分与外部规则热更新（已完成）
- **已完成（✅）**：一期与二期全部落地并已接入外部规则热更新（`BiliQualityRulesConfig` / `BiliQualityRulesUpdater`，与油猴脚本共享 `quality-rules.json`，3 源 3s 并发竞速 + ETag 304 + 并发合流 + 防倒退 + 字段级兜底 + 右上角底部抽屉「更新记录/评分体系」双页签，全部品级门槛文案与 `q-low-sample` 说明随热更新动态生成）。
- **已放弃 / 不做（❌）**：选推流内品质分排序模块（2026-12-13 实测后确认易引发频繁操作干扰，已移除，保持原随机交织）。
- **可选待办**：最低品质分门槛过滤。

### ✅ 备忘需求 8：全站视频卡片「观看历史进度条」（已完成）
- **已落地（✅）**：`BiliHistoryProgressService` 按 `mid` 隔离持久化本地缓存（上限 1500），冷启动增量同步（水位隔离 + 412 熔断）、账号/心跳账号切换自动同步、播放起播/拖动预热 + `VideoDetailPage.didPop` 退场第 0 帧零闪烁同步 + 按 `bvid` 细粒度刷新 + 节流落盘；UI 1:1 复用原版历史记录页 `VideoProgressIndicator` 与 `已看完`/`进度/总时长` 角标样式，可在「定制设置」内随时开关。

### ✅ 备忘需求 9：选推「预设频道模板库」与开箱即用体验（已完成）
- **已落地（✅）**：新增 `lib/bili_feed/model/bili_feed_preset_templates.dart` 内置 8 套高质量精选模板（硬核科普 / AI前沿 / 数码评测 / 高分影评 / 历史人文 / 编程开发 / 纪录片 / 效率工具），并在「选推频道管理页」右上角接入「预设频道模板库」底部抽屉，支持预览规则与预设筛选并一键添加至首页 Tab 栏。

### 🚧 备忘需求 10：选推频道与品质评分引擎深度融合（部分完成）
- **已完成（✅）**：每个选推频道支持独立开关「仅精选」（持久化 `onlyCuratedQuality`，自动排除常规、样本不足与 `q-warning` 预警低质视频），可在频道规则页顶部与频道管理页 `⋮` 菜单一键切换并随「视频品质及打分」总开关自动联动显隐（左下角悬浮胶囊已于 2026-12-21 精简移除该快捷按钮，仅保留规则设置与旋转刷新/取消）。
- **已放弃 / 不做（❌）**：按品质分加权排序（已移除，保持原随机交织）。
- **待办**：按频道配置最低品质分门槛（可选）。

### ✅ 备忘需求 11：定制配置接入 WebDAV 跨端云同步（已完成）
- **已落地（✅）**：保持原有唯一的「WebDAV 设置 -> 备份设置 / 恢复设置」入口，全量备份自动涵盖全部原版设置与定制配置（选推频道与规则、单视频黑名单、品质评分与净化开关）；备份统一写入跨端共享文件 `piliplus_settings.json`，恢复时若云端尚无统一文件则自动向下兼容回退读取旧版 `piliplus_settings_<platform>.json`（老用户旧备份 100% 有效）；`GStorage.importAllJsonSettings` 已补充空节点防护并通过 `BiliCustomSync.reloadRuntimeState()` 实现恢复后内存状态即时生效。

### 📌 备忘需求 12：公开分发基建（自更新闭环 + 新手语法速查）
- **目标**：完善面向社区公开发布的升级与上手体验。
- **方案设计**：确认 App 内更新检测指向自有 GitHub Releases（配合 CI 自动产出 Android ARM64 + Windows 安装包）；在「定制设置」内补充简明「使用指南 / 筛选语法速查与品质说明卡」，减少重复答疑成本。

### ✅ 备忘需求 13：首页「选推」Tab 长按弹出「从第 1 页重新请求」（已通过其他方式实现 ✅）
- **替代实现（✅）**：2026-12-13 已在选推页左下角随滚隐藏悬浮胶囊中提供刷新入口，并完成无损拆分（`e8a8bb6d5`）：
  - **单击**：`onRefreshFromFirstPage()`，保留当前已加载列表与去重池，仅从第 1 页重拉捞新；
  - **长按 1 秒**：触发触觉反馈并弹出二次确认框（左下角带「不再提醒」勾选，持久化至 `curatedFeedSkipReloadConfirm`），确认后执行 `onReload()` 清空并重拉。

### 📌 备忘需求 14：视频品质品级与词条再打磨 + 投币/转发 (`coin`/`share`) 分层特征接入
- **背景与提醒**：
  - 现有 12 维品级与加减分词条仍有继续细修与调优的空间（可通过 `quality-rules.json` 热更新迭代，也可随大版本扩展新词条/品级）。
  - B 站搜索接口（`/x/web-interface/wbi/search/type`）仅返回 `play`/`like`/`favorites`/`danmaku`/`review`，缺失 `coin`（投币）与 `share`（转发），导致较难区分情绪爽片与高含金量原创、工具囤货与社交破圈、以及低质买赞水军。
- **候选新增品级与词条方向**：
  - **正向词条**：🪙 硬币致敬（`币播比`/`币赞比`）、💎 满血三连（赞+币+藏同达标）、📤 社交破圈/强烈安利（`转播比`/`转赞比`）、用 `投币/收藏` 比例细分「匠心原创 vs 工具干货」。
  - **避坑/反水军词条**：🧪 虚高点赞/情绪空心（高赞播比但低币赞比、低藏赞比）、🍿 吃瓜扩散（高转发+高评赞比+极低币赞比）。
  - **候选新品级**：🔥 破圈安利（互动象限）、🪙 镇站之宝/匠心独运（T0 细分）。
- **零额外风控落地思路**：
  1. **分层特征平滑降级**：热门、排行榜/分区、入站必刷、每周必看、相关视频等自带 `coin`/`share` 的页面直接启用满血词条；搜索/选推/UP 空间搜索自动降级为 5 维基础模型（0 额外请求）。
  2. **详情页顺路懒校准**：点进视频详情页拿到完整 `stat` 后展示完整评分，并可选回写本地缓存以校准列表徽标。

### ✅ 备忘需求 15：选推频道级「排序方式」（已完成）
- **目标**：支持按垂直领域追热点（如「领域关键词 + 最近一天/一周 + 播放多/评论多」）。
- **已落地（✅）**：
  1. **数据层**：`BiliFeedChannel` 新增可空 `sortOrderName`（复用 `ArchiveFilterType`：`totalrank` 默认排序 / `click` 播放多 / `pubdate` 新发布 / `dm` 弹幕多 / `stow` 收藏多 / `scores` 评论多），提供 `parseSortOrder`/`resolvedSortOrder`/`hasCustomSortOrder`/`searchOrderParam`/`applySortOrder`/`resetSortOrder` 及 `copyWith(clearSortOrder: true)`，缺省/非法值向下兼容回退 `totalrank`；`BiliFeedStorage` 新增 `updateChannelSortOrder`/`resetChannelSortOrder`，单频道导出携带顶层 `sortOrderName`（不污染 `filter`），单频道导入兼容历史纯数组与缺省字段 JSON（保留原排序）及新格式显式 `totalrank` 恢复，全频道与 WebDAV 同步完整保留。
  2. **拉取与批内排序**：`BiliFeedController` 频道配置指纹与规则指纹纳入 `sortOrder`，每个 `_KeywordWorker` 将排序参数写入 `searchController.order`（`totalrank` 传 `''`，其余传枚举名）；新增纯函数 `lib/bili_feed/core/bili_feed_batch_sorter.dart`（`sortFeedBatch`），在 `_executeFetchBatch` 与 `_syncRulesIncrementally` 中对 `totalrank` 维持随机打散，非默认排序按对应指标稳定降序排列（`click`→`stat.view`、`pubdate`→`pubdate`、`dm`→`stat.danmu`、`stow`→`favorite`、`scores`→`reply`，缺失值排最后，同分按 `pubdate` 降序再按原始索引升序兜底）。
  3. **UI 联动**：规则管理页在「仅精选」与「内容筛选」之间无条件内嵌横向滚动 `ChoiceChip` 胶囊栏（立即持久化，退出时仅在最终排序相对进入页有变化时清缓存重载；改后切回原排序不误清缓存）；重置默认规则时一并重置排序方式并支持 5 秒一键撤回；单频道导入同步刷新排序状态；频道管理页卡片在非默认排序时展示高亮小徽标（如 `播放多`）；新增 `test/bili_feed/bili_feed_sort_order_test.dart`（18 项单测全绿）。

### 📌 备忘需求 16：`PiliPick` v2.2.2-v5 发布冲刺与品牌更名方案
- **已拍板品牌与包名（2026-12-24）**：
  - **正式名称**：**`PiliPick`**（突出「挑选 / 严选」，顺口好记）。
  - **全平台独立包名**：**`com.kirosca.pilipick`**（替代上游 `com.example.piliplus`，覆盖 Android `applicationId` / `FileProvider`、iOS `PRODUCT_BUNDLE_IDENTIFIER`、macOS `PRODUCT_BUNDLE_IDENTIFIER` & `PRODUCT_NAME`、Linux `APPLICATION_ID` & `BINARY_NAME`、Windows 窗口/安装配置），**实现与上游原版 `PiliPlus` 双开共存**，扫除原版用户尝鲜签名冲突障碍。
  - **WebDAV 兼容性**：保持 `piliplus_settings.json` 备份文件名不变，确保原版 `PiliPlus` 用户与老 `v4` 用户均可直接通过 WebDAV 无损迁移配置。
- **GitHub 仓库方案（2027-01-01 拍板：保留 Fork 直接改名）**：
  - 参考 `Starfallan/PiliNara`，**不新建独立仓库，继续保留现有 Fork 身份**，直接在 GitHub 仓库设置中将 `Kirosca/PiliPlus` 重命名为 **`Kirosca/PiliPick`**（保留现有 Star、Issues 与历史 Release，GitHub 自动重定向旧地址，无需双仓发导流版，同步上游与向原仓提 PR 也更顺手）。
  - 代码内 `Api.latestApp`、`Constants.sourceCodeUrl`、5 端云端打包 workflow 文件名与 Release 标题统一更新指向 `Kirosca/PiliPick`（核对 `bili_update.dart` 按扩展名/ABI 匹配，不依赖 `PiliPlus` 文件名前缀）；改名后本地执行 `git remote set-url origin https://github.com/Kirosca/PiliPick.git`。
- **发版前功能改动清单**：
  - ✅ **选推「UP 主精选」独立频道类型（直连空间投稿 gRPC）**（已完成，见备忘需求 2）；
  - ✅ **选推频道级 `order` 排序筛选**（已完成，见备忘需求 15）；
  - ✅ **首页选推 Tab 与频道规则配置页来回跳转**（已完成）；
  - ✅ **选推左侧分栏聚合模式（顶部 / 侧栏热切换）与本地最低时长滑块**（已完成，`02321f8bf`、`8c4dd01e7`）；
  - ⬜ **（可选）品质参与计算过滤但不显示封面品质徽章**；
  - ✅ **首页标签页全关时首页完全留空**（已完成）；
  - ✅ **搜索「去掉算法推荐」开关与选推内置全时段发布时间兜底**（已完成，`ccfa90d5c`；附实测报告 `docs/2026-12-28_2237_B站搜索接口命中字段与去算法推荐实测报告.html`）；
  - ✅ **私信撤回空内容与图片消息尺寸空值报错修复**（已完成，`d8ebf6813`）；
  - ✅ **上游 `upstream/main`（`2.2.2-pre3` / Flutter 3.50.4 / AGP 9.1.1）合并适配与本地中文路径真机构建修复**（已完成，`ad1028610`）。
- **发版前收尾基建**：
  - ⬜ **全平台更名 `PiliPick` 与独立包名 `com.kirosca.pilipick`**（5 端应用名/包名、`Api.latestApp`、`Constants.sourceCodeUrl`、5 端打包 workflow 及 `bili_update.dart` 核对）；
  - ⬜ **GitHub 现有 Fork 仓库重命名为 `Kirosca/PiliPick`**（保留 Fork 身份，无需建新仓与双仓导流）；
  - ⬜ **赞赏码接入**：App 内「定制设置」底部低打扰赞赏入口（微信/支付宝保存 + 爱发电 `afdian.com/a/Kirosca`）+ `README.md` 底部 + `.github/FUNDING.yml` Sponsor 按钮；
  - ⬜ **新版 `README.md`**：顶部 Hero（注明基于 `PiliPlus` 二次开发与 GPL-3.0 协议）+ 5 大定制模块 + 5 平台表 + `<details>` 折叠上游原版功能列表 + 赞赏区；
  - ⬜ **Release 更新说明定稿**：基于 `docs/2026-12-23_2338_v2.2.1-v5版本更新说明.md` 补充更名 `PiliPick`、独立包名共存迁移提示及最终合入的新功能；
  - ✅ **常见问题 FAQ 汇总文档**：已整理至 `docs/FAQ.md`。

### ✅ 备忘需求 17：搜索「去掉算法推荐」开关与选推全时段发布时间兜底（已完成）
- **背景与实测**：实测验证 B 站 `/x/web-interface/wbi/search/type` 在不带 `pubtime_*` 时会混入大量 `hit_columns: []` 的无关算法推荐，而传入 `pubtime_begin_s=1245945600`（2009-06-26 00:00:00 UTC+8）至当前时间戳即可消除算法推荐；完整实测见 `docs/2026-12-28_2237_B站搜索接口命中字段与去算法推荐实测报告.html`。
- **已落地（✅）**：
  1. 「定制设置」新增开关 `去掉算法推荐`（`SettingBoxKey.searchRemoveAlgoRcmd`，默认开启，随 WebDAV 备份同步）；
  2. 搜索页综合 Tab 第 1 页在开关开启时切走 `SearchType.video`，并在 `customGetData()` 中按刷新锚点无感补齐缺失的起/止发布时间戳（支持全部时间及单边自定义日期，UI 筛选状态无感）；
  3. 选推 `_KeywordWorker` 内置强制启用该时间兜底，不受搜索开关影响；已补充 5 项单测（23/23 全绿，`ccfa90d5c`）。

### ✅ 备忘需求 18：零星体验修复与本地真机 Profile 调试基建（已完成）
- **已落地（✅）**：
  1. 首页标签页全部关闭后首页彻底留空（无默认占位视频流）；
  2. 修复私信撤回后空内容 `{}` 及图片消息 `width`/`height` 为空导致的渲染报错（`d8ebf6813`）；
  3. 兼容上游 Flutter 3.50.4 / `nativeapi 0.6.4`（`1565102f1`）与 AGP 9.1.1；`scripts/dev-入口.ps1` 新增 `[9]` 真机 Profile 调试入口，`scripts/_load-env.ps1` / `run-phone.ps1` / `run-emulator.ps1` 自动通过纯 ASCII NTFS Junction 规避中文路径下 `gen_snapshot` 与 `aapt` 失败（`11f5655ef`）；
  4. 修复搜索虚化显示模式候选集漏关 `enableSyntax: false` 导致带 `-/#/@` 语法时不生效的问题（`31b515a04`），并移除虚化视频卡片悬停/按压上跳动画（`489ba7c89`）。

### 📌 备忘需求 19：选推频道内嵌本地存量搜索（📦 已存档至 `feat/选推存量搜索`，待与备忘需求 20 一并上线）
- **保留在主分支的通用优化（✅）**：
  1. `ChineseConverter.toSimplified()` 单次线性扫描 + 首字符桶索引（纯 ASCII/简体零分配直出）与 `BiliFilterEngine.cleanText()` 静态预编译正则；
  2. `VideoCardV` 首帧封面尺寸预传修复（`LayoutBuilder` 消除首帧闪跳）、选推网格稳定 `ValueKey` + `findChildIndexCallback` + 柔和纯色占位淡入；
  3. 视频搜索页筛选切换防闪（稳定 `ValueKey` + 纯色占位）及虚化显示 / 同词筛选语法切换 0ms 本地重算（`05641749b`、`7428cb9dd`）。
- **暂存分支原因**：在未配合「手动防风控全量补仓」前，仅检索部分已拉取存量容易造成“搜不全”的预期落差；存量搜索完整实现与单测已存档于 `feat/选推存量搜索`（基线 `7428cb9dd`），待 v5 发版后推进备忘需求 20 时一并合入开放。

### 📌 备忘需求 20：选推频道「手动防风控全量补仓」与「定时增量追新」（⏸️ v5 发版后推进）
- **目标**：配合本地存量搜索，减少手动反复上滑滚动的时间成本，将满意的选推频道沉淀为可随时检索的本地专题库，并为后续定期自动追新打好底层。
- **规划设计**：
  1. **入口位置**：放在每个选推频道的【规则管理页】（`BiliFeedSettingPage`）内嵌「存量同步」状态卡，**严格手动点击启动**（绝不改完规则自动开跑），支持实时进度展示、随时暂停、退出页面后继续在后台运行；
  2. **独立服务架构**：抽离全局单例 `BiliFeedBackfillService`（按 `channelId` 独立管理，不绑死页面 `State` 或首页 ±2 保活窗口）；
  3. **防风控四重保护**：
     - 全局单并发 + 最低调度优先级（前台手动刷新/正常搜索时自动让路）；
     - 拟人随机抖动延迟（页间 `1.5s ~ 2.8s` 随机，每连续 15 页额外休眠 `5s`）；
     - 风控一票熔断（遇任意 `412` / `-352` / `v_voucher` / 频率错误立即停机并提示，绝不硬重试）；
     - 每批自动断点落盘（保留已拉视频与各规则 `currentPage`，随时支持断点续抓）；
  4. **后续扩展「定时增量追新」**：在同一张卡片增加定期追新开关，仅拉各规则**第 1 页最新投稿**去重插顶（桌面端定时触发；手机端采用冷启动/切回前台按 6h/12h/24h 冷却间隔自动静默追新，无需后台常驻保活）。

### 📌 备忘需求 21：空降助手（SponsorBlock）节点选择器与跳过体验增强（参考 `Starfallan/PiliNara`，GPL-3.0）
- **背景**：当前已继承上游 `PiliPlus` 原生空降助手（入口：`我的 → 设置 → 其它设置 → 空降助手`，默认关闭，默认节点 `https://bsb.prts.cc`）。社区同协议（GPL-3.0）衍生项目 `Starfallan/PiliNara` 在节点选择、跳过精度和标签适配上做了较成熟的增强，后续可按需定向移植（移植时保留原项目归属与致谢声明）。
- **可移植方向（按推荐优先级）**：
  1. **节点选择器与测速切换（独立、低耦合）**：
     - 参考 `PiliNara` 的 `sponsor_block_server_store.dart` + `server_select_dialog.dart`，内置 `BilibiliSponsorBlock/server_list`（对应 `servers.v4.json`）本地快照保底，支持多源回退手动刷新（jsDelivr / gh-proxy / raw），展示节点地区/主站或镜像/可读写与 IP 栈信息，支持单节点点按测延迟（带 `CancelToken`）、自定义输入及重置默认；
     - 连通探测先探 `/api/ready`，404 时兜底 `/api/status/uptime`；
     - **顺手修复本仓隐患**：将 [sponsor_block.dart](lib/http/sponsor_block.dart) 第 23 行的 `extra: const {'account': NoAccount()}` 改为每次请求返回新非 `const` Map（`extra: {'account': const NoAccount()}`），避免 `RetryInterceptor` 写入 `_rt` 时修改常量 Map 报错。
  2. **播放器跳过引擎增强（`block_mixin.dart`）**：
     - 移除 `await player?.stream.buffer.first`（避免离线/已缓冲视频收不到无重放广播流而漏监听），直接监听 `position` 并校验 `duration > Duration.zero`；
     - 毫秒级 `_lastPosMs` + 倍速感知跨度窗口（`1000ms × max(1.0, rate)`）；
     - 新增「快进至片段中间时跳过」开关，区分自然播入片段与用户手动拖入片段；
     - 相邻/重叠自动跳过片段合并一次 `seek` 到终局并对齐 `prevPosMs`，区分手动/自动跳过。
  3. **（可选）AIGC 整片标签与子项提交**：参考 `PiliNara` 的 `segment_type.dart` 新增 `SegmentType.aigc`（`0–0` 整片标记，默认仅展示标签不跳过），细分 `aigc_voiceover` / `aigc_script` / `aigc_video` / `aigc_overall` 4 个子项。
  4. **（可选）入口可发现性优化**：在「其它设置」副标题补充「空降助手」，或在「定制设置 / FAQ」提供按需开启引导（仍维持默认关闭）。

### 📌 备忘需求 22：选推频道「仅精选」演进为多档位或可选视频品级（⏸️ 方案待定型）
- **背景痛点**：当前选推频道级「仅精选」为二元开关（排除 `q-warning` / `q-low-sample` / `q-routine`，保留 5 类高质 + 3 类互动热议 + 1 类爆款短片），存在两类典型场景覆盖不足：
  1. 追新/冷门/小众频道开启「仅精选」会把新发的 `🌱 样本较少` 与 `🍀 稳健良作` 全部拦掉，关闭又会混入 `⚠️ 预警低质`；
  2. 学习/硬核干货频道开启「仅精选」仍可能混入 `💬 激辩热议` / `💥 话题焦点` / `⚡ 爆款短片`。
- **候选演进方案（后续拍板）**：
  1. **精简 3 档**（`全部` / `避坑(仅去低质)` / `精选`）：学习成本最低、兼容热更新新增品级，不至于选太窄导致 3 轮深扫空屏；
  2. **4 档（增加 `严选`）**：在 3 档基础上增加「仅高质口碑」（只保留 殿堂/硬核/高口碑/综合标杆/冷门宝藏 5 类，剔除热议与短片）；
  3. **预设档位 + 自定义品级弹窗**：规则页横向 `ChoiceChip` 呈现 `[全部][避坑][精选][严选][自定义...]`，默认档位向下兼容旧 `onlyCuratedQuality`，高级用户可点「自定义」多选具体品级（需注意与 `quality-rules.json` 热更新新品级的兼容策略及防过窄刷空提示）。

### 📌 备忘需求 23：UP 主精选频道刷新逻辑与页码游标优化（🔽 低优先级）
- **背景**：当前 UP 主精选频道（`isUpSpaceChannel`）直接复用关键词选推的刷新逻辑（[bili_feed_controller.dart](lib/bili_feed/page/bili_feed_controller.dart)），在“按发布时间倒序分页的 UP 主时间线”语义下存在两处可优化细节：
  1. **顶部下拉刷新语义**：未翻到底时（`hasMore == true`）下拉刷新会沿各 UP 当前页码继续翻下一页（更老投稿）并头插到列表最上方；后续可考虑在 UP 主频道中改为优先查询第 1 页最新投稿，与时间线直觉一致。
  2. **胶囊单击捞新覆盖深度页码游标**：单击左下角刷新按钮从第 1 页捞新时，`_refreshFromFirstPageInternal` 会将各 UP 的 `currentPage` 重置为 `1`，并在 `_fetchBatch` 结束后把浅页码（如 `2`/`3`）落盘覆盖原本翻深的进度（如第 10 页），导致后续上滑触底需空扫前几页已看过视频，甚至触发 `maxScanRounds = 3` 误判暂时到底；后续可改为“临时拉第 1 页增量捞新，结束后保留原深度游标（仅按新增量微调或保持原页继续往后翻）”。

### ✅ 备忘需求 24：发布前人文用词与界面文案润色（已完成）
- **目标**：在正式对外发布（`PiliPick` v2.2.2-v5 发版）前，对应用内的中文文案、按钮/弹窗提示、空态引导、错误反馈、设置项说明及对外文档（README / FAQ / 更新日志）做一轮统一的人文用词润色。
- **重点排查方向**：
  1. 去除偏工程化/机翻感或过于生硬的措辞，统一为自然、克制、友好的中文表达；
  2. 统一核心功能术语口径（如「选推」「UP 主精选」「仅精选」「内容筛选」「视频品级」等）在各入口、设置页、弹窗和提示条中的一致性；
  3. 检查错误提示、空态说明与二次确认弹窗，让引导更温和直观、降低新用户理解成本。

### 📌 备忘需求 25：全局内容降噪屏蔽词（含显式搜索意图自动豁免）
- **背景痛点**：视频品质评分依赖赞/藏/播等互动数据，无法拦截高互动的“洗脑改认知/鸡汤、娱乐八卦吃瓜、制造焦虑/贩卖恐慌”类内容；若仅靠在每条选推规则后手动追加 `-排除词`，维护成本高。
- **核心设计方案**：
  1. **全局标题/标签屏蔽词（底层统一生效）**：在 `BiliFilterEngine` 底层增加全局屏蔽词列表（支持用户自定义增删，并可提供「反焦虑」「反认知鸡汤」「反娱乐吃瓜」等一键勾选预设降噪包），一次配置同时覆盖所有选推频道与搜索结果。
  2. **优先级原则：当前显式正向意图 > 全局被动屏蔽词**：
     - 当用户在搜索框**主动搜索**或在选推规则中**显式写了正向包含词**（如全局屏蔽了 `认知`，但用户主动搜 `认知` 或 `认知心理学`），本次查询**自动临时豁免**与正向词冲突的那条全局屏蔽词（简繁/大小写归一化后比对），避免搜出空白页；其余未冲突的全局屏蔽词继续生效。
     - 仅对**正向包含词**豁免，不对 `-排除词` 豁免；同频道内其他未提及该词的选推规则仍受全局屏蔽词保护。
     - **与 UP 主黑名单区分**：搜普通关键词时，被拉黑的营销号 UP 主依然保持严格屏蔽，不因搜索关键词而放行。
  3. **联动备忘需求 22（「仅精选」细分）**：配合在「仅精选」中支持剔除高评赞比的 `💬 激辩热议` / `💥 话题焦点`，从数据特征层面进一步滤掉吃瓜、吵架与制造焦虑内容。

### 🚧 备忘需求 26：预设模板与默认「选推」规则打磨（部分完成）
- **位置**：`lib/bili_feed/model/bili_feed_preset_templates.dart`、`lib/bili_feed/model/bili_feed_rule.dart`（`defaultKeywords`）
- **进展**：
  1. ✅ **「大师课」与「演讲」按时长拆分为两套独立模板**：保留 `master_class`（「大师课」，名校公开课/大师课/学术讲座，`minDurationMinutes: 20`，排除 `-考研 -考公 -卖课 -鸡汤`），新增 `speech_talk`（「演讲」，TED/一席/高质量思想演讲，`minDurationMinutes: 8`，排除 `-卖课 -鸡汤 -情感`）；
  2. ✅ **默认「选推」规则优化**（`BiliFeedStorage.defaultKeywords`）：已更新为与 11 套模板零重合的 `['@影视飓风', '影评 | #影评 -解说 -几分钟', '历史 深度 -盘点 -野史']`，完整示范 `@`、`|`、`#`、`-` 语法；
  3. ⬜ **清理其余预设模板中的 `|` 多词写法**：现有模板中的 `物理 | 化学 | 生物 讲解`、`BBC | NHK 纪录片`、`自然 | 地理 纪录片`、`人文 | 社会 纪录片`、`AI | 大模型 实测`、`Agent | 工作流 实战`、`Claude | Gemini | GPT 深度` 既受 `|` 优先级低于空格影响，又会被 `cleanKeyword()` 拼成一个多词查询拉低 B 站接口召回率；多主题并列待拆分为独立规则，`|` 仅保留同词+标签（如 `公开课 | #公开课`）。

### 📌 备忘需求 27：筛选语法增强——单层括号分组 `(...)` 与 `|` 多分支召回评估（⏸️ 按需推进）
- **位置**：`lib/bili_feed/core/bili_filter_engine.dart`
- **背景与设计要点**：
  1. **本地过滤支持单层括号分组**：当前 `|` 优先级低于空格（`A | B C` 解析为 `A OR (B AND C)`）；若需支持 `(A | B) C`（括号内任意命中且必须同时包含 `C`），可在 `parseSearchQuery` 中支持单层半角 `(...)` 与全角 `（...）` 分组并笛卡尔展开为现有 `branches`（同时保护引号内字面括号，未闭合括号平滑退化为普通文本）。
  2. **与 B 站搜索 API 的边界**：当前 `cleanKeyword()` 会将单条规则所有 `|` 分支的正向词去重后以空格拼接发送给 B 站接口；即使支持括号语法，单条规则塞入多个不相关词仍会降低搜索召回率（除非后续在选推侧支持按 OR 分支拆分子请求）。

### 📌 备忘需求 28：充电专属视频（`upower`）搜索接口盲区实测记录与后续可选过滤方案（⏸️ 暂不改动，留档备忘）
- **实测背景与典型样本**（2027-01-02）：
  - 样本 `BV1fBsA6gEqh`（《防骗必看，100个骗局揭秘，123分钟》，出现于【反诈】选推）以及 `BV12y3Q6WEhh`、`BV1ai2YzSED9`、`BV1CnmuziEea` 均为新版包月充电专属试看视频，但在选推/搜索列表里仍会漏出。
- **B 站各接口实测结论**：
  1. **Web 分类搜索**（`/x/web-interface/wbi/search/type`，选推与搜索页当前使用）：对新版 `upower` 充电专属视频，返回的 `is_charge_video: 0`、`is_pay: 0`、`badgepay: false`、`corner: ""`、`biz_data: null`，且不返回 `is_upower_exclusive` 字段；若 UP 主未在标题/简介/标签中自写“充电”，列表数据与普通免费视频完全无异。
  2. **Web 综合搜索**（`/x/web-interface/wbi/search/all/v2`）：数据源与字段表现与 `search/type` 一致，同样无充电标记。
  3. **App 端搜索**（`app.bilibili.com/x/v2/search`）：实测 `BV1fBsA6gEqh` 的 `cover_badge: null`，无 `can_play` / `badges` / `is_upower_exclusive`；且不返回 `favorites`/`like`/`tag`/`description`，也不兼容 `-排除词` 语法（会把 `-小品` 当正向搜索词），无法替代 Web 搜索接口。
  4. **批量查稿件接口**（`/x/article/archives`）：实测官方已 `403 Forbidden` 关停。
  5. **单视频详情接口**（`/x/web-interface/view`）：唯一准确来源，明确返回 `is_upower_exclusive: true`、`is_upower_play: false`、`is_upower_preview: true`（而 `rights.pay / arc_pay / ugc_pay` 仍为 `0`）。
- **社区对照结论**：
  - 原版 `PiliPlus`（`bggRGjQaUbCoE/PiliPlus`）与过滤向衍生分支 `PiliNara`（`Starfallan/PiliNara`）能拦截充电专属，仅依赖 **App 端推荐流**（`can_play != 1`）、**动态流**、**热门/稍后再看/UP 空间**各自接口原生返回的字段；两者在 **Web 搜索接口**（`lib/models/search/result.dart`）上均未做充电专属识别或过滤。
  - 浏览器油猴脚本若要在搜索页提前过滤，只能靠后台限流逐条调 `/x/web-interface/view` + 本地缓存，存在触发 `-412` 风控的成本，不适合客户端默认开启。
- **后续可选低风险改进方案（按需启用）**：
  1. **补齐显式字段与文案识别**：在 `lib/models/search/result.dart` 补读 `json['is_charge_video']` 与 `json['is_pay']`；在 `lib/bili_feed/core/bili_filter_engine.dart` 的 `isChargingVideo` 中扩充常见变体词（`专属充电`、`充电观看`、`充电可见`、`充电解锁`、`充电抢先`、`充电完整版`、`充电版`等）；并同步接入普通视频搜索页（`lib/pages/search_panel/video/controller.dart`）。
  2. **「点开即记住」零风控兜底**：进入视频详情页拿到 `is_upower_exclusive == true && is_upower_play != true` 时，自动将该 `bvid` 记入本地缓存/黑名单并从当前选推列表移除，避免二次踩坑且不产生额外风控请求。

