# PiliPlus_Custom 全量问题修复施工单（Worker 模型执行手册）

> [!IMPORTANT]
> **给执行模型（Worker）的强制铁律 —— 开始前必读**
> 1. **工作目录与分支**：`c:\Users\DS\.gemini\antigravity\scratch\PiliPlus_Custom`（当前分支 `dev-sync-2.2.1`）。
> 2. **PowerShell 5.1 语法限制**：终端为 Windows PowerShell 5.1，**严禁使用 `&&` 或 `||`**（请用 `;` 分隔并检查 `$LASTEXITCODE`）。每次在新终端会话运行 `dart` 或 `flutter` 前，**必须先加载环境脚本**：`. .\scripts\_load-env.ps1; flutter ...`。
> 3. **严禁擅自 Git 提交或推送**：**绝不执行** `git commit`、`git push`、`git tag`、`git reset --hard`。所有修改保留在工作区供人工审阅。
> 4. **签名文件保持不动**：仓库内的 `key.jks` 与 `key.properties` 为零配置自动签名刻意保留，**严禁删除或移出 Git 追踪**。
> 5. **按阶段顺序施工**：严格按「阶段一 → 阶段二 → 阶段三 → 阶段四」执行，每完成一个阶段必须跑通该阶段末尾的验证命令后再进入下一阶段。

---

## 阶段一：脚本修复、忽略规则与静态分析/单测基线清零

### 任务 1.1：修复单台 USB 真机直连时 PowerShell 5.1 解包首字符 Bug
- **文件**：[run-phone.ps1](file:///c:/Users/DS/.gemini/antigravity/scratch/PiliPlus_Custom/scripts/run-phone.ps1#L83-L114)
- **修改要求**：将第 83、90、112 行共 **3 处**裸调用 `$devices = Get-RealDevices` 全部改为数组包裹形式：
  ```powershell
  $devices = @(Get-RealDevices)
  ```
  *(原因：单台真机连接时 PowerShell 5.1 会把返回值解包成 `String`，导致第 125 行 `$devices[0]` 取到序列号第 1 个字符。)*

### 任务 1.2：补充机器专属环境配置忽略规则
- **文件**：[.gitignore](file:///c:/Users/DS/.gemini/antigravity/scratch/PiliPlus_Custom/.gitignore)
- **修改要求**：在文件末尾追加以下两行（忽略各电脑主机名配置，仅保留 `default.ps1` 模板）：
  ```gitignore
  # Local machine debug profiles
  scripts/env/*.ps1
  !scripts/env/default.ps1
  ```

### 任务 1.3：兼容本地跨机运行 `patch.ps1`
- **文件**：[patch.ps1](file:///c:/Users/DS/.gemini/antigravity/scratch/PiliPlus_Custom/lib/scripts/patch.ps1#L1-L15) 与 [patch.ps1](file:///c:/Users/DS/.gemini/antigravity/scratch/PiliPlus_Custom/lib/scripts/patch.ps1#L229-L246)
- **修改要求**：
  1. 在 `param(...)` 参数声明块紧下方（文件顶部前 15 行内），补充 `$env:GITHUB_WORKSPACE` 本地回退逻辑：
     ```powershell
     if (-not $env:GITHUB_WORKSPACE) {
         $env:GITHUB_WORKSPACE = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
     }
     ```
  2. 在第 229–246 行 `$PubCacheDir` 赋值之后（`try {` 之前），补充优先读取 `$env:PUB_CACHE`：
     ```powershell
     if ($env:PUB_CACHE) {
         $PubCacheDir = $env:PUB_CACHE
     }
     ```

### 任务 1.4：修复 2 个失效单元测试文件
1. **修复编译报错（8 Error）** — [filter_engine_22_test.dart](file:///c:/Users/DS/.gemini/antigravity/scratch/PiliPlus_Custom/test/utils/filter_engine_22_test.dart#L83-L109)
   - 上游已移除 `SearchVideoItemModel(...)` 与 `SearchOwner(...)` 无名构造器，且 `SearchOwner.fromJson` 从顶层 `'author'` 读取作者名。
   - 将第 84–108 行的 `video1` ~ `video4` 替换为 `.fromJson` 构造：
     ```dart
     final video1 = SearchVideoItemModel.fromJson({
       'title': '黑神话悟空真好玩',
       'tag': '单机,动作',
       'bvid': 'BV1',
       'author': '玩家A',
     });
     final video2 = SearchVideoItemModel.fromJson({
       'title': '艾尔登法环全收集',
       'tag': '魂系,RPG',
       'bvid': 'BV2',
       'author': '玩家B',
     });
     final video3 = SearchVideoItemModel.fromJson({
       'title': '原神抽卡日常',
       'tag': '手游,抽卡',
       'bvid': 'BV3',
       'author': '玩家C',
     });
     final video4 = SearchVideoItemModel.fromJson({
       'title': '黑神话手游版虚假宣传',
       'tag': '手游,测评',
       'bvid': 'BV4',
       'author': '玩家D',
     });
     ```
2. **修复运行期 `LateInitializationError`（2 Fail）** — [deleted_account_test.dart](file:///c:/Users/DS/.gemini/antigravity/scratch/PiliPlus_Custom/test/utils/accounts/deleted_account_test.dart#L22-L28)
   - 在 `setUpAll` 中打开 `Accounts.account` 后，补充打开 `GStorage.setting`：
     ```dart
     setUpAll(() async {
       tempDir = await Directory.systemTemp.createTemp('piliplus-account-test-');
       Hive.init(tempDir.path);
       GStorage.regAdapter();
       GStorage.setting = await Hive.openBox('setting');
       Accounts.account = await Hive.openBox<LoginAccount>('account');
     });
     ```

### 任务 1.5：清理全部 12 条 `flutter analyze` Warning
1. **[bili_filter_engine.dart](file:///c:/Users/DS/.gemini/antigravity/scratch/PiliPlus_Custom/lib/bili_feed/core/bili_filter_engine.dart#L274-L387)**（`item.owner` 与 `item.title` 现为非空类型，仅 `item.owner.name` 可空）：
   - 第 274 行：`final authorMid = item.owner?.mid;` → `final authorMid = item.owner.mid;`
   - 第 283 行：`final videoTitle = cleanText(item.title ?? '');` → `final videoTitle = cleanText(item.title);`
   - 第 284 行：`final videoAuthor = cleanText(item.owner?.name ?? '');` → `final videoAuthor = cleanText(item.owner.name ?? '');`
   - 第 386 行：`final title = ChineseConverter.toSimplified((item.title ?? '').toLowerCase());` → `final title = ChineseConverter.toSimplified(item.title.toLowerCase());`
2. **[controller.dart](file:///c:/Users/DS/.gemini/antigravity/scratch/PiliPlus_Custom/lib/pages/search_panel/video/controller.dart#L144)**：
   - 删除第 144 行未使用的私有字段 `int _autoFetchRetryCount = 0;`。
3. **清理未使用导入**：
   - [bili_feed_video_item.dart](file:///c:/Users/DS/.gemini/antigravity/scratch/PiliPlus_Custom/lib/bili_feed/model/bili_feed_video_item.dart#L1)：删除第 1 行 `import 'package:PiliPlus/models/model_owner.dart';`
   - [app_pages.dart](file:///c:/Users/DS/.gemini/antigravity/scratch/PiliPlus_Custom/lib/router/app_pages.dart#L63)：删除第 63 行 `import 'package:PiliPlus/bili_feed/page/bili_feed_setting_view.dart';`
   - [bili_update.dart](file:///c:/Users/DS/.gemini/antigravity/scratch/PiliPlus_Custom/lib/bili_feed/core/bili_update.dart#L12-L13)：删除第 12 行 `import 'package:PiliPlus/utils/utils.dart';` 与第 13 行 `import 'package:PiliPlus/common/widgets/custom_icon.dart';`（**保留第 14 行** `device_info_plus.dart`，阶段四会使用）。

#### 阶段一验证命令
```powershell
. .\scripts\_load-env.ps1; flutter test --no-pub
```
- **通过标准**：所有单测 100% 通过（0 失败）。

---

## 阶段二：选推引擎配额/回绕修复与缓存存储迁移

### 任务 2.1：修复 `BiliFeedController` 3 处配额、轮询与回绕死循环缺陷
- **文件**：[bili_feed_controller.dart](file:///c:/Users/DS/.gemini/antigravity/scratch/PiliPlus_Custom/lib/bili_feed/page/bili_feed_controller.dart#L400-L545) 与 [bili_feed_controller.dart](file:///c:/Users/DS/.gemini/antigravity/scratch/PiliPlus_Custom/lib/bili_feed/page/bili_feed_controller.dart#L808-L824)
- **修改点 A（第 402–455 行：支持 `n > 15` 轮转配额 + `clearWorkerGlobalSeen` 保护本批次 `batchIds`）**：
  将 `_executeFetchBatch` 中第 402–460 行调整为：
  ```dart
    const int maxTotal = 15;
    final int n = _workers.length;
    final List<int> quotas = List<int>.filled(n, 0);
    if (n <= maxTotal) {
      final int baseQuota = maxTotal ~/ n;
      final int remainder = maxTotal % n;
      for (int i = 0; i < n; i++) {
        quotas[i] = baseQuota;
      }
      if (remainder > 0) {
        final start = _remainderOffset % n;
        for (int r = 0; r < remainder; r++) {
          quotas[(start + r) % n] += 1;
        }
        _remainderOffset = (start + remainder) % n;
      }
    } else {
      // 规则数超过 15 条时，按游标轮转挑选 15 条规则各分配 1 条配额，避免跳过均分与请求风暴
      final start = _remainderOffset % n;
      for (int r = 0; r < maxTotal; r++) {
        quotas[(start + r) % n] = 1;
      }
      _remainderOffset = (start + maxTotal) % n;
    }

    final List<BiliFeedVideoItemModel> batch = [];
    final Set<String> batchIds = {};

    void clearWorkerGlobalSeen(_KeywordWorker worker) {
      if (worker.deliveredIds.isEmpty) return;
      // 保留本批次刚被抽入 batch 的 ID，防止单页冷门词条在 Step 5b 回绕时误删本批已读集导致下轮死循环重推
      final keepInBatch = worker.deliveredIds.intersection(batchIds);
      _globalSeenIds.removeAll(worker.deliveredIds);
      worker.deliveredIds
        ..clear()
        ..addAll(keepInBatch);
      _globalSeenIds.addAll(keepInBatch);
      for (final other in _workers) {
        if (!identical(other, worker)) {
          _globalSeenIds.addAll(other.deliveredIds);
        }
      }
    }

    bool isSeenInGlobal(SearchVideoItemModel item) {
      final key = _getIdKey(item);
      return key.isNotEmpty && _globalSeenIds.contains(key);
    }

    // 3. 串行遍历本轮分配到配额的 Worker 补仓
    for (int i = 0; i < n; i++) {
      if (isCancelled()) return [];
      final target = quotas[i];
      if (target <= 0) continue;
      final worker = _workers[i];
      if (!worker.didWrap && worker.buffer.isNotEmpty) {
        worker.buffer.removeWhere(isSeenInGlobal);
      }
      if (worker.buffer.length < target) {
        await worker.replenish(
          target,
          isCancelled: isCancelled,
          isAlreadySeen: isSeenInGlobal,
          onWrapped: () => clearWorkerGlobalSeen(worker),
        );
        if (isCancelled()) return [];
        await Future.delayed(const Duration(milliseconds: 100));
      }
    }

    if (isCancelled()) return [];
  ```
  *(注意：上面已提前声明了 `batch` 和 `batchIds`，记得删掉原第 458–459 行的重复声明。)*

- **修改点 B（原第 487–512 行：去掉 `if (baseQuota > 0)` 限制，并将 Step 5a 改为 Round-Robin 轮询补位）**：
  ```dart
    // 4. 第一阶段抽取：按各 Worker 配额抽取
    for (int i = 0; i < n; i++) {
      final quota = quotas[i];
      if (quota <= 0) continue;
      final worker = _workers[i];
      int count = 0;
      while (count < quota && tryTakeOne(worker)) {
        count++;
      }
    }

    // 5a. 第二阶段补位（Round-Robin 轮询现有缓冲区，避免单条大库存规则霸屏）
    int remainingSlots = maxTotal - batch.length;
    if (remainingSlots > 0) {
      final sortedWorkers = List<_KeywordWorker>.from(_workers)
        ..sort((a, b) => b.buffer.length.compareTo(a.buffer.length));
      bool progressed = true;
      while (remainingSlots > 0 && progressed) {
        progressed = false;
        for (final worker in sortedWorkers) {
          if (remainingSlots <= 0) break;
          if (tryTakeOne(worker)) {
            remainingSlots--;
            progressed = true;
          }
        }
      }
    }
  ```

- **修改点 C（原第 814–823 行：`_syncRulesIncrementally` 补传前置去重与回绕回调）**：
  在 `_syncRulesIncrementally` 的 `task` 闭包内，为 `worker.replenish` 补上 `isAlreadySeen` 与 `onWrapped`：
  ```dart
          bool isSeenInGlobal(SearchVideoItemModel item) {
            final key = _getIdKey(item);
            return key.isNotEmpty && _globalSeenIds.contains(key);
          }
          for (final worker in addedWorkers) {
            if (cancelled()) return false;
            await worker.replenish(
              quota,
              isCancelled: cancelled,
              isAlreadySeen: isSeenInGlobal,
              onWrapped: () {
                if (worker.deliveredIds.isEmpty) return;
                _globalSeenIds.removeAll(worker.deliveredIds);
                worker.deliveredIds.clear();
                for (final other in _workers) {
                  if (!identical(other, worker)) {
                    _globalSeenIds.addAll(other.deliveredIds);
                  }
                }
              },
            );
            if (cancelled()) return false;
            await Future.delayed(const Duration(milliseconds: 100));
          }
  ```

### 任务 2.2：将选推百条冷启动视频快照平滑迁移至 `GStorage.localCache`
- **文件**：[bili_feed_rule.dart](file:///c:/Users/DS/.gemini/antigravity/scratch/PiliPlus_Custom/lib/bili_feed/model/bili_feed_rule.dart#L330-L365)
- **修改要求**：将 `saveLastFeedItems`、`getLastFeedItems`、`clearLastFeedItems` 改为优先读写带自动压缩策略的 `GStorage.localCache`，并兼容读取/清理旧版留在 `GStorage.setting` 中的残留数据（防止 `setting.hive` 膨胀及导出设置到剪贴板超限）：
  ```dart
  static Future<void> saveLastFeedItems(
    List<BiliFeedVideoItemModel> items, {
    String channelId = defaultChannelId,
  }) async {
    try {
      final key = _lastDataKey(channelId);
      final saveList = items.take(100).map((e) => e.toJson()).toList();
      await GStorage.localCache.put(key, saveList);
      if (GStorage.setting.containsKey(key)) {
        await GStorage.setting.delete(key);
      }
    } catch (_) {}
  }

  static List<BiliFeedVideoItemModel> getLastFeedItems({
    String channelId = defaultChannelId,
  }) {
    try {
      final key = _lastDataKey(channelId);
      final raw = GStorage.localCache.get(key) ?? GStorage.setting.get(key);
      if (raw is List && raw.isNotEmpty) {
        return raw
            .map((e) => BiliFeedVideoItemModel.fromJson(
                Map<String, dynamic>.from(e as Map)))
            .toList();
      }
    } catch (_) {}
    return [];
  }

  static Future<void> clearLastFeedItems({
    String channelId = defaultChannelId,
  }) async {
    try {
      final key = _lastDataKey(channelId);
      await GStorage.localCache.delete(key);
      if (GStorage.setting.containsKey(key)) {
        await GStorage.setting.delete(key);
      }
    } catch (_) {}
  }
  ```

#### 阶段二验证命令
```powershell
. .\scripts\_load-env.ps1; dart analyze lib/bili_feed; flutter test --no-pub test/bili_feed
```
- **通过标准**：`dart analyze lib/bili_feed` 0 Error / 0 Warning，`test/bili_feed` 全部通过。

---

## 阶段三：评论 / 弹幕开关细节闭环与动态卡片实时刷新

### 任务 3.1：补齐专栏详情页 `showReply` 边界判断
- **文件**：[view.dart](file:///c:/Users/DS/.gemini/antigravity/scratch/PiliPlus_Custom/lib/pages/article/view.dart#L386-L388) 与 [view.dart](file:///c:/Users/DS/.gemini/antigravity/scratch/PiliPlus_Custom/lib/pages/article/view.dart#L463-L466)
- **修改要求**：
  1. 第 387 行：横屏关闭专栏评论为单栏时不展示分栏比例按钮：
     ```dart
     if (!isPortrait && controller.showReply) ratioWidget(maxWidth),
     ```
  2. 第 464–466 行：关闭「动态底栏」时同样遵循 `controller.showReply` 控制发评悬浮按钮：
     ```dart
     if (!controller.showDynActionBar) {
       return controller.showReply ? fabButton : const SizedBox.shrink();
     }
     ```

### 任务 3.2：让常驻保活的动态列表卡片 `ActionPanel` 实时响应评论开关变更
- **文件**：[action_panel.dart](file:///c:/Users/DS/.gemini/antigravity/scratch/PiliPlus_Custom/lib/pages/dynamics/widgets/action_panel.dart#L1-L35)
- **修改要求**：
  - 导入 `package:PiliPlus/utils/storage.dart` 与 `package:PiliPlus/utils/storage_key.dart`。
  - 同时兼容 `commentType == 12` 与 `item.type == 'DYNAMIC_TYPE_ARTICLE'` 的专栏动态判定。
  - 使用 `StreamBuilder` 监听对应 `SettingBoxKey`（`showArticleReply` 或 `showDynamicReply`），使从设置页切换返回动态列表时评论按钮即时显隐，无需下拉刷新：
    ```dart
    final isArticleDyn =
        item.basic?.commentType == 12 || item.type == 'DYNAMIC_TYPE_ARTICLE';
    final replySettingKey = isArticleDyn
        ? SettingBoxKey.showArticleReply
        : SettingBoxKey.showDynamicReply;
    ```
  - 将原 `Row(...)` 外层用 `StreamBuilder` 包裹（`stream: GStorage.setting.watch(key: replySettingKey)`），在 `builder` 内读取：
    ```dart
    final showReply = isArticleDyn
        ? Pref.showArticleReply
        : Pref.showDynamicReply;
    ```

### 任务 3.3：修正「一键开关弹幕」文案说明以精确匹配实际作用范围
- **文件**：[custom_settings.dart](file:///c:/Users/DS/.gemini/antigravity/scratch/PiliPlus_Custom/lib/pages/setting/models/custom_settings.dart#L49-L60)
- **修改要求**：将 `一键开关弹幕` 的 `subtitle` 与 `_formatGroupStatus` 第一个参数由 `'视频/番剧/直播弹幕及控件'` 更新为：
  ```dart
  '视频/番剧弹幕及控件、直播弹幕'
  ```
  *(保持上游直播间底栏礼物/SC布局零侵入，文案与实际控制的 3 个开关完全一致。)*

#### 阶段三验证命令
```powershell
. .\scripts\_load-env.ps1; dart analyze lib/pages/article/view.dart lib/pages/dynamics/widgets/action_panel.dart lib/pages/setting/models/custom_settings.dart
```
- **通过标准**：`No issues found!`。

---

## 阶段四：自更新器 `BiliUpdate` 增强、其余卡片防溢出与文档同步

### 任务 4.1：补齐 `BiliUpdate` 的 Android ABI 匹配、Windows 双包按钮与动态分支链接
- **文件**：[bili_update.dart](file:///c:/Users/DS/.gemini/antigravity/scratch/PiliPlus_Custom/lib/bili_feed/core/bili_update.dart#L184-L226) 与 [bili_update.dart](file:///c:/Users/DS/.gemini/antigravity/scratch/PiliPlus_Custom/lib/bili_feed/core/bili_update.dart#L588-L627)
- **修改要求**：
  1. **Commit 历史链接动态跟随发版分支**（第 184–192 行）：
     读取 GitHub Release JSON 的 `target_commitish`，不再硬编码过时的 `main`：
     ```dart
     TextButton(
       onPressed: () {
         final commitish = (data['target_commitish'] as String?)?.trim();
         final branch = (commitish != null && commitish.isNotEmpty)
             ? commitish
             : 'main';
         PageUtils.launchURL('${Constants.sourceCodeUrl}/commits/$branch');
       },
       child: Text(
         "点击查看完整更新(commit)内容",
         style: TextStyle(color: colorScheme.primary),
       ),
     ),
     ```
  2. **Windows 端提供 `zip` 与 `exe` 下载按钮**（第 209–225 行）：
     在 `Platform.isWindows` 时渲染 `GitHub (zip)`（调用 `onDownload(data, ext: 'zip')`）与 `GitHub (exe)`（调用 `onDownload(data, ext: 'exe')`）两个按钮（用 `Wrap(spacing: 8, runSpacing: 6, alignment: WrapAlignment.end, children: [...])` 替代原固定 `Row` 防止窄弹窗按钮溢出），非 Windows 平台保持原 `GitHub` + `Gitee` 按钮。
  3. **Android 端优先匹配设备 ABI，无架构包时自动回退单通用 `.apk`**（第 595–603 行）：
     ```dart
     if (Platform.isAndroid) {
       final androidInfo = await DeviceInfoPlugin().androidInfo;
       for (final abi in androidInfo.supportedAbis) {
         for (final raw in assets) {
           final item = Map<String, dynamic>.from(raw as Map);
           final String name = item['name'] ?? '';
           if (name.endsWith('.apk') && name.contains(abi)) {
             PageUtils.launchURL(item['browser_download_url']);
             return;
           }
         }
       }
       // 回退：兼容单通用包（如 app-release.apk）
       for (final raw in assets) {
         final item = Map<String, dynamic>.from(raw as Map);
         final String name = item['name'] ?? '';
         if (name.endsWith('.apk')) {
           PageUtils.launchURL(item['browser_download_url']);
           return;
         }
       }
     }
     ```
     *(同时保留 `device_info_plus.dart` 导入，此时不再产生 `unused_import`。)*

### 任务 4.2：为其余 3 类视频卡片统计行同步 `FittedBox` 防溢出保护
1. **Web 推荐源竖向卡片** — [video_card_v.dart](file:///c:/Users/DS/.gemini/antigravity/scratch/PiliPlus_Custom/lib/common/widgets/video_card/video_card_v.dart#L244-L275)：
   参照 [search_video_card_v.dart](file:///c:/Users/DS/.gemini/antigravity/scratch/PiliPlus_Custom/lib/pages/search_panel/video/widgets/search_video_card_v.dart#L162-L201)，当 `videoItem is RcmdVideoItemModel` 时去掉 `Spacer()`，将左侧播放量 + 弹幕数放入 `Expanded` + `FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft)`，右侧保留 `SizedBox(width: 4)` + 日期文本。
2. **稍后再看横向卡片** — [video_card_h_later.dart](file:///c:/Users/DS/.gemini/antigravity/scratch/PiliPlus_Custom/lib/pages/later/widgets/video_card_h_later.dart#L155-L164)：
   参照 [video_card_h.dart](file:///c:/Users/DS/.gemini/antigravity/scratch/PiliPlus_Custom/lib/common/widgets/video_card/video_card_h.dart#L213-L229)，将统计 `Row` 包裹在 `FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: ...)` 中。
3. **空间投稿横向卡片** — [video_card_h_member_video.dart](file:///c:/Users/DS/.gemini/antigravity/scratch/PiliPlus_Custom/lib/pages/member_video/widgets/video_card_h_member_video.dart#L247-L259)：
   同样将统计 `Row` 包裹在 `FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: ...)` 中。

### 任务 4.3：更新交接文档最新状态快照
- **文件**：[ANTIGRAVITY_HANDOVER.md](file:///c:/Users/DS/.gemini/antigravity/scratch/PiliPlus_Custom/ANTIGRAVITY_HANDOVER.md)
- **修改要求**：更新顶部日期与最新基线进度说明，简要记录本次完成的特性与修复（置顶「定制设置」、拆分动态/专栏评论开关、一键开关评论/弹幕、详情页默认自动播放、选推配额轮询与 `localCache` 缓存迁移、`BiliUpdate` ABI/Windows 增强、全站卡片统计行防溢出及单测/静态检查清零）。不要改动未涉及的历史章节结构。

---

## 最终总验收标准（全部完成后必须执行）

在汇报完成前，依次执行以下两条总验收命令：

```powershell
. .\scripts\_load-env.ps1; flutter analyze --no-pub
```
```powershell
. .\scripts\_load-env.ps1; flutter test --no-pub
```

**交付验收红线**：
1. `flutter analyze --no-pub` 必须达成 **0 Error、0 Warning**（仅允许上游原有的 `info` 级 lint 提示）。
2. `flutter test --no-pub` 必须 **全部测试 100% 通过（0 失败）**。
3. 执行 `git status --short` 列出所有变更文件清单汇报给用户，**不要执行 `git commit` 或 `git push`**。
