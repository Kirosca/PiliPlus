# PiliPlus_Custom 项目全面检查报告

- **检查分支 / 提交**：`dev-sync-2.2.1` @ `d76d31f91`（与 `origin/dev-sync-2.2.1` 完全同步，已完整合入 `upstream/main` `2.2.1`，工作区干净）
- **工具链与补丁实况**：本地 `F:\dev\flutter`（Flutter `3.47.9` / Dart `3.13.7`）37 个框架补丁文件与 `F:\dev\pub` 下 `material_ui-1.11.0` 9 项补丁均已完整就绪

---

## 一、 检查总览矩阵

| 检查维度 | 状态 | 核心结论 |
| :--- | :---: | :--- |
| Git 基线与本地 SDK 补丁 | ✅ 正常 | 分支同步、`main` 未污染、Flutter 框架与 `material_ui` 补丁均已生效 |
| 近期 UI 修复与自动播放改动 | ✅ 正常 | `SearchVideoCardV` / `VideoCardH` 防溢出、`_DimmedVideoCard` 触摸不打断点击、`autoPlayEnable` 默认开启均稳健 |
| 静态分析（`flutter analyze`） | 🔴 待修 | 共 75 项（**8 Error / 12 Warning / 55 Info**），8 Error 全在旧单测构造器失效 |
| 单元测试（`flutter test`） | 🔴 待修 | **53 通过 / 2 运行失败 / 1 文件编译失败**（`test/bili_feed/` 26/26 全绿） |
| 本地调试脚本（`scripts/`） | 🔴 待修 | `run-phone.ps1` 在单台 USB 真机下因 PowerShell 5.1 解包会取序列号首字符必败 |
| 选推引擎（`BiliFeedController`） | 🔴 待修 | 存在 `n > 15` 配额跳过霸屏、单页冷门词条回绕死循环重复推送、增量同步漏传去重 3 处边界缺陷 |
| 评论 / 弹幕开关联动细节 | 🟡 待完善 | 专栏关底栏时漏判 `showReply` 仍显发评按钮；直播间控件未接入 `showDanmakuControls`；动态列表保活卡片不即时重绘 |
| 自更新器（`BiliUpdate`） | 🟡 待完善 | Android 缺失 ABI 架构匹配、Windows 丢失 `zip`/`exe` 双按钮、Commit 链接仍指向旧 `main` |
| 存储架构与导出兼容性 | 🟡 待优化 | 选推每频道百条视频快照存入无自动压缩的 `setting.hive`，导致文件膨胀与导出剪贴板超限风险 |
| 签名密钥与跨机配置 | 🟡 需确认 | `key.jks` / `key.properties` 已入库（零配置签名提交 `52f98455e`）；`.gitignore` 未忽略机器专属环境脚本 |

---

## 二、 高优先级问题详情（P0 / P1）

### 1. 静态分析与单元测试基线未全绿
- **编译错误（8 Error）**：[filter_engine_22_test.dart](file:///c:/Users/DS/.gemini/antigravity/scratch/PiliPlus_Custom/test/utils/filter_engine_22_test.dart#L84-L107) 调用了上游 `2.2.x` 已移除的 `SearchVideoItemModel(...)` 与 `SearchOwner(...)` 无名构造器。
  - **修复要点**：改用 `SearchVideoItemModel.fromJson({...})` 构造样本；注意 [result.dart](file:///c:/Users/DS/.gemini/antigravity/scratch/PiliPlus_Custom/lib/models/search/result.dart#L197-L260) 中 `SearchOwner.fromJson` 读取的是顶层 `'author'` / `'uname'` 字段而非嵌套 `'owner'`。
- **单测运行失败（2 Fail）**：[deleted_account_test.dart](file:///c:/Users/DS/.gemini/antigravity/scratch/PiliPlus_Custom/test/utils/accounts/deleted_account_test.dart#L22-L27) 的 `setUpAll` 仅打开了 `accounts` Box，未打开 `setting` Box，触发 `Pref.buvid` 抛出 `LateInitializationError`。
- **代码警告（12 Warning）**：
  - [bili_filter_engine.dart](file:///c:/Users/DS/.gemini/antigravity/scratch/PiliPlus_Custom/lib/bili_feed/core/bili_filter_engine.dart#L274-L386)：6 条空安全冗余警告（上游模型 `owner` 与 `title` 已变为非空 `late` 字段，仅 `owner.name` 可空）。
  - [controller.dart](file:///c:/Users/DS/.gemini/antigravity/scratch/PiliPlus_Custom/lib/pages/search_panel/video/controller.dart#L144)：残留未使用私有字段 `_autoFetchRetryCount`。
  - 未使用导入（5 处）：[bili_update.dart](file:///c:/Users/DS/.gemini/antigravity/scratch/PiliPlus_Custom/lib/bili_feed/core/bili_update.dart#L12-L14)（3 处）、[bili_feed_video_item.dart](file:///c:/Users/DS/.gemini/antigravity/scratch/PiliPlus_Custom/lib/bili_feed/model/bili_feed_video_item.dart#L1)（1 处）、[app_pages.dart](file:///c:/Users/DS/.gemini/antigravity/scratch/PiliPlus_Custom/lib/router/app_pages.dart#L63)（1 处）。

### 2. `scripts/run-phone.ps1` 单台 USB 真机直连必败
- **位置**：[run-phone.ps1](file:///c:/Users/DS/.gemini/antigravity/scratch/PiliPlus_Custom/scripts/run-phone.ps1#L83-L126)
- **根因**：Windows PowerShell 5.1 在 `Get-RealDevices` 仅返回 1 台设备时会自动将单元素数组解包为 `[string]`。第 83、90、112 行未用 `@(...)` 包裹，当 USB 直连（序列号不含 `:端口`）走到第 125 行 `$devices[0]` 时，取到的是**序列号第 1 个字符**（例如 `'A'`），导致 `flutter run -d A` 直接报错。
- **顺带隐患**：[.gitignore](file:///c:/Users/DS/.gemini/antigravity/scratch/PiliPlus_Custom/.gitignore) 未配置忽略 `scripts/env/*.ps1`（保留 `!scripts/env/default.ps1`），跨电脑新增 `<COMPUTERNAME>.ps1` 时易误提交本机路径。

### 3. 选推引擎 `BiliFeedController` 的 3 处配额与回绕边界缺陷
- **位置**：[bili_feed_controller.dart](file:///c:/Users/DS/.gemini/antigravity/scratch/PiliPlus_Custom/lib/bili_feed/page/bili_feed_controller.dart#L402-L543) 及 [bili_feed_controller.dart](file:///c:/Users/DS/.gemini/antigravity/scratch/PiliPlus_Custom/lib/bili_feed/page/bili_feed_controller.dart#L818)
  1. **启用规则数 `n > 15` 时单规则霸屏**：`n > 15` 时 `baseQuota = 15 ~/ n == 0`，Step 3 仍向全部 `n` 条规则请求补仓，但第 488 行 `if (baseQuota > 0)` 直接跳过第一阶段均分抽取，进入 Step 5a 后内层 `while` 会把缓冲区最大的第 1 条规则一次性抽满 15 条；`n <= 15` 但部分规则缺货时，Step 5a 同样把空位全倾倒给单条规则而非轮询（Round-Robin）均摊。
  2. **单页冷门词条跨批次死循环重复推送**：总结果不足 1 页（如仅 5 条）的冷门规则在 Step 4 抽出这 5 条后，`remainingSlots > 0` 进入同批次 Step 5b 拉第 2 页为空，触发 `onWrapped -> clearWorkerGlobalSeen(worker)` **当场抹掉了本批次刚抽出的 5 条已读记录**，重抓第 1 页又因 `batchIds` 拦截未重新写入 `_globalSeenIds` 且 `page` 停在 `2`，导致下一轮刷新再次回绕推送完全相同的 5 条旧视频。
  3. **增量同步漏传前置去重**：第 818 行 `_syncRulesIncrementally` 调用 `worker.replenish(quota, ...)` 漏传 `isAlreadySeen` 与 `onWrapped`，新加词条首波结果若与其他规则已展视频重合会被静默滤空导致 0 出货。

### 4. 评论 / 弹幕开关的 3 处交互边界遗漏
1. **专栏详情页关底栏时仍显示发评悬浮按钮**：[view.dart](file:///c:/Users/DS/.gemini/antigravity/scratch/PiliPlus_Custom/lib/pages/article/view.dart#L463-L466) 在 `if (!controller.showDynActionBar)` 分支直接返回了 `fabButton`，漏了像 [view.dart](file:///c:/Users/DS/.gemini/antigravity/scratch/PiliPlus_Custom/lib/pages/dynamics_detail/view.dart#L491-L493) 那样判断 `controller.showReply ? fabButton : const SizedBox.shrink()`；横屏关闭专栏评论为单栏时第 387 行也未隐藏分栏比例调节按钮 `ratioWidget`。
2. **「一键开关弹幕」与直播间控件行为不一致**：[custom_settings.dart](file:///c:/Users/DS/.gemini/antigravity/scratch/PiliPlus_Custom/lib/pages/setting/models/custom_settings.dart#L49-L60) 副标题写的是“视频/番剧/直播弹幕及控件”，但直播间竖屏底栏发弹幕框与横屏弹幕控制按钮（[view.dart](file:///c:/Users/DS/.gemini/antigravity/scratch/PiliPlus_Custom/lib/pages/live_room/view.dart#L853-L901)、[bottom_control.dart](file:///c:/Users/DS/.gemini/antigravity/scratch/PiliPlus_Custom/lib/pages/live_room/widgets/bottom_control.dart#L66-L129)）实际只读取 `enableShowLiveDanmaku`，并未接入 `showDanmakuControls`。
3. **动态列表常驻卡片不即时刷新**：首页动态流保活，而 [action_panel.dart](file:///c:/Users/DS/.gemini/antigravity/scratch/PiliPlus_Custom/lib/pages/dynamics/widgets/action_panel.dart#L26-L28) 仅在 `build` 时静态读取 `Pref`，从设置页切换评论开关返回动态列表时，屏幕上已渲染卡片的评论按钮需下拉刷新或滚出屏幕重建后才更新。

---

## 三、 中低优先级与架构优化项（P2）

> [!WARNING]
> **公开仓库中的零配置签名密钥权衡**：提交 `52f98455e` 将 [key.jks](file:///c:/Users/DS/.gemini/antigravity/scratch/PiliPlus_Custom/key.jks) 与明文口令 [key.properties](file:///c:/Users/DS/.gemini/antigravity/scratch/PiliPlus_Custom/key.properties) 纳入了 Git 追踪以实现免配置构建（[build_apk.yml](file:///c:/Users/DS/.gemini/antigravity/scratch/PiliPlus_Custom/.github/workflows/build_apk.yml#L61-L62)）。个人自用十分便利，但因仓库公开，任何第三方均可使用该私钥签发同包名 APK；若后续对外分发，建议轮换密钥并改用 GitHub Actions Secrets 签名。

1. **定制自更新器 `BiliUpdate` 多产物适配隐患**（[bili_update.dart](file:///c:/Users/DS/.gemini/antigravity/scratch/PiliPlus_Custom/lib/bili_feed/core/bili_update.dart#L185-L215) & [bili_update.dart](file:///c:/Users/DS/.gemini/antigravity/scratch/PiliPlus_Custom/lib/bili_feed/core/bili_update.dart#L595-L619)）：
   - Android 下载未按 `supportedAbis` 匹配架构（仅适用单通用 APK，若切换 `--split-per-abi` 多包 Release 易下错架构）；
   - Windows 下载合并成了单个按钮，丢失了上游区分便携版 `zip` 与安装版 `exe` 的选择能力；
   - 更新弹窗「最新提交」链接硬编码指向 `${Constants.sourceCodeUrl}/commits/main`（远端 `main` 未含 `dev-sync-2.2.1` 记录）。
2. **选推冷启动视频缓存占满 `setting.hive`**：
   - [bili_feed_rule.dart](file:///c:/Users/DS/.gemini/antigravity/scratch/PiliPlus_Custom/lib/bili_feed/model/bili_feed_rule.dart#L331-L339) 将每频道最多 100 条视频 JSON 存入无 `compactionStrategy` 的 `GStorage.setting`（[storage.dart](file:///c:/Users/DS/.gemini/antigravity/scratch/PiliPlus_Custom/lib/utils/storage.dart#L80-L85)），高频写入易导致 `setting.hive` 膨胀，且「导出设置至剪贴板」会把所有临时视频缓存一并导出；建议将瞬态视频快照迁移至带自动压缩的 `GStorage.localCache`（保留频道与规则配置在 `setting`）。
3. **跨机补丁脚本与其余卡片防溢出同步**：
   - [patch.ps1](file:///c:/Users/DS/.gemini/antigravity/scratch/PiliPlus_Custom/lib/scripts/patch.ps1#L190-L245) 硬编码依赖 CI 的 `$env:GITHUB_WORKSPACE` 与默认 `$env:LOCALAPPDATA/Pub/Cache`，新电脑本地直跑会报错，建议兼容本地仓库根目录与 `$env:PUB_CACHE`。
   - Web 首页推荐源的 [video_card_v.dart](file:///c:/Users/DS/.gemini/antigravity/scratch/PiliPlus_Custom/lib/common/widgets/video_card/video_card_v.dart#L256-L273)（`RcmdVideoItemModel` 带 `pubdate` 分支）、稍后再看 [video_card_h_later.dart](file:///c:/Users/DS/.gemini/antigravity/scratch/PiliPlus_Custom/lib/pages/later/widgets/video_card_h_later.dart#L155-L164) 与空间投稿 [video_card_h_member_video.dart](file:///c:/Users/DS/.gemini/antigravity/scratch/PiliPlus_Custom/lib/pages/member_video/widgets/video_card_h_member_video.dart#L247-L259) 的统计行仍为裸 `Row`，可同步加上 `FittedBox` 兜底。
   - 交接文档 [ANTIGRAVITY_HANDOVER.md](file:///c:/Users/DS/.gemini/antigravity/scratch/PiliPlus_Custom/ANTIGRAVITY_HANDOVER.md) 与 [ANTIGRAVITY_HANDOVER.html](file:///c:/Users/DS/.gemini/antigravity/scratch/PiliPlus_Custom/ANTIGRAVITY_HANDOVER.html) 的提交快照与最新改动待同步刷新。

---

## 四、 建议修复批次

1. **第一批（基线清零 + 脚本修复）**：修复 `run-phone.ps1` 单真机数组解包与 `.gitignore`，修复 2 个失效单测与 12 条 `analyze` 警告，使 `flutter analyze` 0 Error / 0 Warning、`flutter test` 100% 全绿。
2. **第二批（核心功能体验闭环）**：修复 `BiliFeedController` 3 处配额/回绕/增量去重边界问题；补齐专栏页 `showReply` 悬浮按钮判断、动态列表 `ActionPanel` 响应式刷新，以及按你的意图对齐直播间弹幕控件或文案。
3. **第三批（架构与发版打磨）**：选推视频快照平滑迁移至 `GStorage.localCache`、按发版规划完善 `BiliUpdate` 多架构/Windows 双包匹配、同步其余视频卡片 `FittedBox` 防溢出并更新交接文档。
