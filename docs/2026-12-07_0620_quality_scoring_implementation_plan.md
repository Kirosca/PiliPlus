# 视频品质评分与选推无限频道实施计划

> 更新日期：2026-12-07
> 分支：`dev-sync-2.2.1`
> 状态：Phase 1–7 代码与单测已实施完成，待 IDE/CI 运行 `flutter analyze` / `flutter test` 及真机验收
> 关联实测记录：`docs/2026-12-06_1322_quality_scoring_api_probe.md`

---

## 1. 已确认的决策

1. **选推频道取消 Tab 数量上限**，名称仍限制 5 字。
2. **多频道请求按频道排序逐个执行**，防止并发触发风控。
3. **视频品质与打分完全按 JS 脚本规范移植**，不做简化模型、不改阈值。
4. **徽章统一显示在视频封面左上角**。
5. **只在数据完整的页面显示品质徽章**，每个页面有独立开关。
6. 第一阶段只做「打分 + 展示」，筛选、排序、最低分门槛留到后续。

---

## 2. 范围内与范围外

### 数据完整，纳入品质评分

- 搜索页（综合 / 视频 tab）
- 选推
- 热门
- 排行榜 / 首页分区
- 视频详情页相关视频
- 入站必刷
- 每周必看
- UP 主空间内的视频搜索

### 数据不完整，不显示、不提供开关

- 首页推荐（App / Web / 桌面）
- UP 主空间主投稿列表
- 稍后再看
- 收藏夹 / 订阅合集
- 空间最近投币 / 点赞列表
- 空间动态中的视频
- 音乐视频推荐
- 观看历史
- 离线缓存 / 下载列表

### 不适用

- 直播
- 番剧 / 影视 / 课堂 / PGC
- 专栏 / 图文 / 音频
- 消息分享卡片

---

## 3. 阶段计划

### Phase 1：取消 Tab 上限 + 有序请求

#### 1.1 删除频道数量限制

- [x] 删除 `BiliFeedChannel.maxCount` 常量，保留 `maxNameLength = 5`
- [x] 删除 `_addChannel()` 与创建按钮中的数量校验
- [x] 删除 `importAllChannelsData` 的频道数量校验
- [x] 删除频道管理页说明文字中的「最多 10 个」

#### 1.2 新增有序请求调度器

新增 `lib/bili_feed/core/bili_feed_request_scheduler.dart`：

- [x] 单例队列，按 `BiliFeedChannel.order` 升序执行
- [x] 同一时间最多 1 个频道任务
- [x] 频道之间间隔 150–200ms
- [x] 同一频道重复请求合并：刷新优先于加载更多
- [x] 频道删除 / 禁用时移除排队任务并标记取消
- [x] 任务执行前后检查取消状态
- [x] `BiliFeedController._fetchBatch()` 统一走调度器

#### 1.3 稳定性配套

- [x] 频道列表页 `getRules(...).length` 改为加载时一次性计算并缓存
- [x] `BiliFeedController.onClose()` 补齐 Worker / SearchVideoController 清理与请求世代失效
- [x] 控制器回收：只保留当前 Tab 及相邻若干频道的控制器，其余 `Get.delete`
- [x] 重新进入频道时由 100 条本地缓存秒开恢复

---

### Phase 2：数据层修复与补齐

- [x] `SearchStat.fromJson` 收藏改为 `json['favorites'] ?? json['favorite']`
- [x] `SearchVideoItemModel` 新增 `typename` 解析
- [x] `BiliFeedStat` 增加 `favorite`、`reply`
- [x] `BiliFeedVideoItemModel` 增加 `typename`、`tag`，并在 `fromSearchItem` 映射
- [x] 旧缓存缺字段按 `null` 处理，不显示徽章，刷新后补齐
- [x] 新增 gRPC `Arc.archive` → 评分输入的适配器
- [x] 确认 `HotVideoItemModel` / `HotStat` 无需改动

---

### Phase 3：品质评分引擎移植（1:1）

新增 `lib/bili_feed/core/bili_quality_scoring.dart`：

- [x] 常量：
  - `QUALITY_FILTER_OPTIONS`
  - `QUALITY_CATEGORY_KEYS`
  - `HEALTH_SCORE_TRACKS` / `DEFAULT_HEALTH_TRACK`
  - `SCORE_TIER_BANDS`
  - 分区 / 教程 / 合集正则
- [x] 数据模型：
  - `QualityMetrics`
  - `QualityQuadrant`
  - `QualityBonus`
  - `QualityScoreDetail`
  - `QualityVideoData`
- [x] 函数：
  - `computeQualityMetrics`
  - `getQualityQuadrant`
  - `computeScoreBreakdown`
  - `computeHealthScore`
  - `formatTrackWeights`
- [x] 严格校验：`play <= 0` 或 `like/favorites/review` 为 `null` 时不返回评分
- [x] 保持脚本行为：
  - 时长 / 播放加权
  - 三层评分：品级底分 + 赛道浮动 + 词条加减
  - `q-warning` 谨慎观看
  - 所有词条与阈值不裁剪、不修改
- [x] 用 Node 从原 JS 生成 golden vectors
- [x] Dart 单测逐项对拍 metrics、分类、分数、bonuses

---

### Phase 4：徽章 UI

新增 `lib/common/widgets/video_card/quality_badge.dart`：

- [x] 左上角定位（`top: 6, left: 6`）
- [x] 内容：分类 emoji + 名称 + 分数
- [x] 按 12 类品级配色
- [x] 限制宽度并省略，避免遮挡
- [x] 长按 / 点击展示评分明细
- [x] `VideoCardV` 增加可选 `qualityBadge`
- [x] `VideoCardH` 增加可选 `qualityBadge`
- [x] `SearchArchiveGrpc` 增加可选徽章参数
- [x] 参数默认 `null`，不影响其他页面

---

### Phase 5：开关与设置

新增设置页 `lib/bili_feed/page/bili_quality_setting_view.dart`：

- [x] 设置键：
  - `qualityBadgeSearch`
  - `qualityBadgeCurated`
  - `qualityBadgeHot`
  - `qualityBadgeRank`
  - `qualityBadgeRelated`
  - `qualityBadgePrecious`
  - `qualityBadgeWeekly`
  - `qualityBadgeSpaceSearch`
- [x] 默认全部开启
- [x] 搜索页：在「仅匹配标题」下方增加快捷开关
- [x] 选推：在「选推频道与规则管理」同级下方增加快捷开关
- [x] 热门 / 排行榜 / 相关视频 / 入站必刷 / 每周必看 / 空间搜索：集中在品质设置页
- [x] 关闭时完全不计算、不渲染徽章

---

### Phase 6：各页面接入

| 页面 | 卡片 | 评分输入 |
|---|---|---|
| 搜索（综合 / 视频） | `VideoCardH` | `SearchVideoItemModel` |
| 选推 | `VideoCardV` | `BiliFeedVideoItemModel` |
| 热门 | `VideoCardH` | `HotVideoItemModel` |
| 排行榜 / 分区 | `VideoCardH` | `HotVideoItemModel` |
| 相关视频 | `VideoCardH` | `HotVideoItemModel` |
| 入站必刷 | `VideoCardH` | `HotVideoItemModel` |
| 每周必看 | `VideoCardH` | `HotVideoItemModel` |
| 空间内视频搜索 | `SearchArchiveGrpc` | gRPC `Arc.archive` |

- [x] 每处读取对应开关
- [x] 计算后把 `qualityBadge` 传给卡片
- [x] 开关关闭时跳过计算

---

### Phase 7：测试与验收

#### 单元测试

- [x] `test/bili_feed/bili_quality_scoring_test.dart`
  - golden vectors 对拍
  - 低播放、爆款短片、殿堂、避坑、冷门宝藏、话题焦点等边界
  - `q-warning` 正常返回
- [x] `test/bili_feed/bili_feed_request_scheduler_test.dart`
  - 按频道 `order` 执行
  - 同频道请求合并
  - 刷新优先
  - 删除 / 禁用后取消排队任务

#### 手工验收

- [ ] 创建 10 个以上频道成功
- [ ] 导入 10 个以上频道成功
- [ ] 多频道同时刷新时按频道顺序逐个请求
- [ ] 品质徽章只出现在约定页面
- [ ] 徽章位于封面左上角
- [ ] 每个开关独立生效
- [ ] 修复后搜索 / 选推的收藏类分类正常

#### 静态检查

- [ ] `flutter analyze`
- [ ] `flutter test`

> 当前 shell 中 Flutter 不在 PATH，届时使用 IDE、FVM 或 CI 执行。

---

## 4. 文件清单

### 新增

```
lib/bili_feed/core/bili_quality_scoring.dart
lib/bili_feed/core/bili_feed_request_scheduler.dart
lib/bili_feed/page/bili_quality_setting_view.dart
lib/common/widgets/video_card/quality_badge.dart
test/bili_feed/bili_quality_scoring_test.dart
test/bili_feed/bili_feed_request_scheduler_test.dart
```

### 修改

```
lib/bili_feed/model/bili_feed_channel.dart
lib/bili_feed/model/bili_feed_rule.dart
lib/bili_feed/model/bili_feed_video_item.dart
lib/bili_feed/page/bili_feed_channels_view.dart
lib/bili_feed/page/bili_feed_controller.dart
lib/bili_feed/page/bili_feed_view.dart
lib/models/search/result.dart
lib/common/widgets/video_card/video_card_v.dart
lib/common/widgets/video_card/video_card_h.dart
lib/pages/search_panel/video/controller.dart
lib/pages/search_panel/video/view.dart
lib/pages/setting/models/recommend_settings.dart
lib/pages/hot/view.dart
lib/pages/rank/zone/view.dart
lib/pages/video/related/view.dart
lib/pages/popular_precious/view.dart
lib/pages/popular_series/view.dart
lib/pages/member_search/child/widgets/search_archive_grpc.dart
lib/utils/storage_key.dart
lib/utils/storage_pref.dart
```

---

## 5. 风险与处理

| 风险 | 处理 |
|---|---|
| 无上限后控制器 / 内存增长 | 控制器回收 + `onClose` 清理 |
| 队列导致当前页等待变长 | 刷新优先，频道间仅 150–200ms |
| 旧缓存缺新字段 | 视为数据不完整，不显示；刷新后恢复 |
| 空间搜索 proto 无分区 | 分区微调失效，其余评分照常 |
| 热门 / 相关无 tags | 教程意图判断略弱，不影响主流程 |
| 左上角徽章遮挡封面 | 限制宽度并省略 |

---

## 6. 工时预估

| 阶段 | 内容 | 预估 |
|---|---|---|
| 1 | 取消 Tab 上限 + 有序请求 + 清理 | 1 天 |
| 2 | 数据层修复 | 0.5 天 |
| 3 | 评分引擎移植 + 对拍 | 1 天 |
| 4 | 徽章组件与卡片接入 | 1 天 |
| 5 | 各页面开关与设置页 | 0.5–1 天 |
| 6 | 全页面接入、联调、验收、文档 | 1 天 |

**总计约 5 天。**

---

## 7. 待确认（已全部确认）

- [x] 开关集中在「视频品质评分」设置页，搜索 / 选推保留快捷开关 — **已确认可行**
- [x] 默认全部开启 — **已确认改为默认全开**
- [x] 「入站必刷」与「每周必看」分开开关 — **已确认分开**
- [x] 控制器回收纳入本次范围 — **已确认纳入**
