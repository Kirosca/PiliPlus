# 视频品质评分数据源实测记录

> 测试日期：2026-12-05
> 测试目的：确认搜索 / 选推 / 首页推荐 / UP 主空间等视频场景是否具备品质评分所需数据
> 测试方式：Node.js 直接请求 B 站真实接口（未登录；WBI 签名、真实 buvid3/buvid4 指纹、App appkey/ts/sign）
> 测试脚本：临时文件，运行后已删除

---

## 1. 结论摘要

1. **推荐页确实缺少收藏数与评论数**，不是个别样本问题。App 推荐、Web 推荐、桌面端推荐三个来源、多页共 **146 条视频** 中，均未出现 `favorite / reply / review / comment / coin` 字段。
2. 推荐页能拿到的数据因来源而异：
   - **App 推荐**：播放、弹幕、分区（`args.tname`）、时长；点赞约 1/3 可从「X万点赞」文案解析；**无发布时间**。
   - **Web / 桌面端推荐**：播放、点赞、弹幕、时长、发布时间；**无分区**。
3. **搜索页、热门、排行榜/分区、相关视频、入站必刷等公开接口字段完整**：搜索包含 `play / like / favorites / review / danmaku / typename / tag / pubdate / duration`；其余场景的 `stat` 含 `view / like / danmaku / reply / favorite / coin / share`，并带 `tname`、`pubdate`，可直接做完整评分。
4. 发现一个现有解析问题：搜索接口返回的是 **`favorites`（复数）**，而当前 `SearchStat.fromJson` 读取的是 `json['favorite']`（单数），导致收藏数实际永远取不到。**接入品质评分前必须先修。**
5. 要补齐推荐页的收藏/评论，只能对每条视频额外请求详情/统计接口（一页 20–30 次），存在明显限流风险，不建议采用。
6. **UP 主空间主视频列表同样缺少点赞/收藏**：Web 与 App 空间接口实测均只有播放、弹幕（Web 另有评论），只能做有限评分；但**空间内的视频搜索**走 gRPC，`stat` 字段完整，可做完整评分。

---

## 2. 测试方法

### 2.1 请求方式

使用 Node.js 24 内置 `fetch`，未登录状态，随机生成 `buvid3` Cookie/Header。Web 接口使用项目同款 WBI 签名流程：

1. 请求 `https://api.bilibili.com/x/web-interface/nav` 获取 `wbi_img.img_url` / `sub_url`
2. 从 URL 文件名提取 `imgKey` / `subKey`
3. 按固定 mixinKeyEncTab 重排后取前 32 位得到 `mixinKey`
4. 参数加入 `wts`，按 key 排序并 URL 编码，末尾追加 `w_rid = md5(query + mixinKey)`

### 2.2 覆盖的接口与参数

| 来源 | 接口 | 参数要点 | 页数 |
|---|---|---|---|
| App 推荐 | `https://app.bilibili.com/x/v2/feed/index` | `build=8430300`、`column=2`、`idx=0/1/2`、`app-key: android_hd` | 3 |
| Web 推荐 | `/x/web-interface/wbi/index/top/feed/rcmd` | `feed_version=V8`、`homepage_ver=1`、`ps=20`、`fresh_idx=0/1/2` | 3 |
| 桌面端推荐 | `/x/web-interface/wbi/index/top/feed/rcmd` | `plat=1`、`feed_version=V1`、`ps=30`、`fresh_idx=0/1` | 2 |
| 搜索 | `/x/web-interface/wbi/search/type` | `search_type=video`、`keyword=影视飓风`、`page_size=20` | 1 |

### 2.3 字段扫描方式

除直接检查首条 item 外，还对每条视频对象做**递归 key 扫描**，覆盖 `stat`、`av_feature`、`show_info`、`business_info`、`ogv_info` 等嵌套对象，匹配：

```
/favorite|fav_|favorites|reply|review|comment|coin|share/i
```

结果为 `NONE`，即整个返回体中不存在收藏/评论类字段。

---

## 3. 实测结果

### 3.1 App 推荐（36 条视频：3 页 × 12）

| 项目 | 结果 |
|---|---|
| `stat` 对象 | **0 / 36** |
| 收藏 / 评论 | **0 / 36** |
| 分区 `args.tname` | **36 / 36** |
| `pubdate` | **0 / 36** |
| 播放 / 弹幕文本 | 36 / 36（`cover_left_text_1/2`） |
| 点赞 | 12 / 36 可从 `rcmd_reason` 解析，如 `"1万点赞"`、`"3万点赞 \| 竖屏"` |

典型 item 字段：

```
card_type, card_goto, goto, param, cover, title, uri,
three_point, args(up_id, up_name, tid, tname, aid),
player_args(aid, cid, type, duration),
cover_left_text_1(播放), cover_left_text_2(弹幕), ...
```

### 3.2 Web 推荐（54 条视频：3 页 × 18）

| 项目 | 结果 |
|---|---|
| `stat` 对象 | 54 / 54 |
| `stat` 字段 | `view, like, danmaku, vt` |
| 收藏 / 评论 | **0 / 54** |
| 分区 | **0 / 54** |
| `pubdate` | 54 / 54 |
| 点赞 | 54 / 54 |

### 3.3 桌面端推荐（56 条视频：2 页 × 28）

结果与 Web 推荐一致：`stat` 仅 `view, like, danmaku, vt`；收藏/评论 0；分区 0；`pubdate` 与点赞齐全。

### 3.4 搜索（20 条视频）

返回字段包含：

```
play, like, favorites, review, danmaku, video_review,
typename, tag, pubdate, duration, ...
```

注意：

- 收藏字段名是 **`favorites`（复数）**，没有 `favorite`（单数）。
- 当前 `lib/models/search/result.dart` 中：

```dart
favorite = safeToInt(json['favorite']); // 实际应为 favorites
```

因此现有搜索/选推的收藏数恒为 0/null，依赖收藏的品质分类会失真。

- 第二次搜索请求被限流返回 0 条，说明连续请求需控制频率；本次结论以首次成功的 20 条为准。

### 3.5 其他完整数据场景（补充实测）

| 场景 | 接口 | 视频条数 | `stat` 字段 |
|---|---|---|---|
| 热门 | `/x/web-interface/popular` | 20 / 20 | `view, danmaku, reply, favorite, coin, share, like, ...` |
| 排行榜 / 首页分区 | `/x/web-interface/ranking/v2` | 100 / 100 | 同上 |
| 视频详情页相关视频 | `/x/web-interface/archive/related` | 40 / 40 | 同上 |
| 入站必刷 | `/x/web-interface/popular/precious` | 98 / 98 | 同上 |

以上场景均含 `tname`（分区）与 `pubdate`（发布时间），可直接做完整评分；项目里对应模型为 `HotVideoItemModel` / `HotStat`。

---

## 4. 对品质评分功能的影响

### 4.1 数据可用性矩阵

| 指标 | 搜索 | 选推（继承搜索） | 推荐 App | 推荐 Web / 桌面 |
|---|---|---|---|---|
| 播放 | ✅ | ✅ | ✅ | ✅ |
| 弹幕 | ✅ | ✅ | ✅ | ✅ |
| 点赞 | ✅ | ✅ | ⚠️ 约 1/3 | ✅ |
| 收藏 | ✅ `favorites` | ✅（需修 key） | ❌ | ❌ |
| 评论 | ✅ `review` | ✅ | ❌ | ❌ |
| 分区 | ✅ `typename` | ✅ | ✅ `args.tname` | ❌ |
| 发布时间 | ✅ | ✅ | ❌ | ✅ |

### 4.2 推荐页可用的品质分类

可以判定（不依赖收藏/评论）：

- 高口碑佳作（Web/桌面有完整点赞；App 点赞不足）
- 爆款短片
- 弹幕密集
- 稳健良作
- 样本较少

无法可靠判定（依赖收藏/评论）：

- 殿堂神作
- 硬核干货
- 冷门宝藏
- 综合标杆
- 话题焦点
- 激辩热议

### 4.3 处理建议

- 推荐页采用「有限评分 + 数据有限标注」，不使用收藏/评论权重，权重按可用维度重新归一化。
- `q-warning（谨慎观看）` 在推荐页仅按点赞率判断，避免“收藏缺失=0”造成大面积误伤。
- App 与 Web/桌面来源的分数不完全可比，UI 需说明或标注来源差异。
- 不为推荐卡片增加逐条详情请求，避免触发风控。

---

## 5. 复现说明

本次探测脚本为临时文件（`tool/_probe_*.mjs`），运行后已删除。复现时按第 2 节参数与 WBI 签名流程请求即可；注意：

- 未登录请求可能遇到 `-412 / -352` 风控，需要合理 UA、`Referer` 与指纹 Cookie。
- 空间接口需要真实 `buvid3` / `buvid4`（`/x/frontend/finger/spi`）与 `dm_img_*` 参数；App 空间还需 `appkey + ts + sign`。
- 搜索/推荐接口连续请求可能返回空列表，应加间隔并避免高频调用。
- 接口字段可能随 B 站版本调整，接入前建议再次抽样验证。

---

## 6. UP 主空间视频专项实测（2026-12-05 追加）

### 6.1 测试突破

前几轮空间接口返回 `-352` / `-400`，原因是缺少真实设备指纹与 App 签名。补齐后均返回 `code 0`：

1. 请求 `/x/frontend/finger/spi` 获取真实 `b_3` / `b_4`，作为 `buvid3` / `buvid4` Cookie，并附带 `b_nut`。
2. Web 空间接口：在 WBI 签名基础上补齐 `dm_img_list`、`dm_img_str`、`dm_cover_img_str`、`dm_img_inter`、`platform=web`、`web_location`、`order_avoided` 等参数。
3. App 空间接口：参数追加 `appkey`、`ts`、`sign`（`md5(query + appsec)`），并携带指纹 Cookie。

### 6.2 Web 空间投稿 `/x/space/wbi/arc/search`

- 返回：`code 0`，30 条视频
- 原始字段：

```
play, video_review, comment, review, created, length, author,
typeid, title, description, pic, mid, aid, bvid, ...
```

- 实测示例：`play=1989078`、`video_review=6286`、`comment=2837`、`length="19:30"`
- **缺少**：`like`、`favorite`、`coin`、`share`
- 项目模型 `VListItemModel` / `VListStat` 只解析 `play`、`video_review`；`comment`、`created`、`length`、`typeid` 未解析。

### 6.3 App 空间投稿 `/x/v2/space/archive/cursor`

- 返回：`code 0`，20 条视频
- 原始字段：

```
play, danmaku, ctime, tname, duration, bvid, author,
title, cover, uri, badges, ...
```

- 实测示例：`play=1989078`、`danmaku=6286`、`tname="数码"`
- **缺少**：`like`、`favorite`、`reply`、`coin`、`share`
- 项目模型 `SpaceArchiveItem` 通过 `PlayStat` 只解析 `play`、`danmaku`；`tname`、`ctime`、`duration` 未解析。

### 6.4 空间内其他场景

| 场景 | 模型 | 可用统计字段 | 结论 |
|---|---|---|---|
| 空间内视频搜索 | gRPC `Arc.archive.stat` | `view / danmaku / reply / fav / coin / share / like` | **完整评分** |
| 合集 / 系列 | `SeasonArchive` → `ArchiveStat` | `view / danmaku` | 有限评分 |
| 最近投币 / 点赞 | `CoinLikeArcItem` | `play / danmaku` | 有限评分 |
| 空间动态中的视频 | 动态 `Stat` | `play / danmaku` | 有限评分 |

### 6.5 结论

- **空间主投稿列表数据不全面**：缺点赞、收藏、投币、分享，无法支撑脚本中的硬核干货、冷门宝藏、综合标杆、高口碑等核心分类。
- 最多只能做很弱的有限评分：播放、弹幕、时长、发布时间（Web 另有评论，App 另有分区）。
- **空间内视频搜索可以完整评分**：gRPC 返回的 `stat` 字段齐全，只是当前卡片只展示了播放/弹幕。
- 若要在空间主列表做有限评分，可先补解析现有接口已返回但未使用的字段：Web 的 `comment`、`created`、`length`、`typeid`；App 的 `tname`、`ctime`、`duration`。
- 不建议对空间主列表逐条追加详情请求（N+1，存在限流与风控风险）。

---

## 7. 相关代码位置

| 内容 | 位置 |
|---|---|
| 搜索互动统计解析（需修 `favorites`） | `lib/models/search/result.dart` → `SearchStat.fromJson` |
| 搜索条目字段（需补 `typename`） | `lib/models/search/result.dart` → `SearchVideoItemModel.fromJson` |
| App 推荐解析 | `lib/models/home/rcmd/result.dart` → `RcmdVideoItemAppModel` / `RcmdStat` |
| Web/桌面推荐解析 | `lib/models/model_rec_video_item.dart` → `RcmdVideoItemModel` / `Stat` |
| 推荐请求参数 | `lib/http/video.dart` → `rcmdVideoList` / `rcmdVideoListApp` |
| 选推统计模型（需补 `favorite/reply`） | `lib/bili_feed/model/bili_feed_video_item.dart` → `BiliFeedStat` |
| App 空间投稿解析 | `lib/models_new/space/space_archive/item.dart` → `SpaceArchiveItem` / `PlayStat` |
| Web 空间投稿解析 | `lib/models_new/member/search_archive/vlist.dart` → `VListItemModel` / `VListStat` |
| 空间内视频搜索（gRPC） | `lib/grpc/bilibili/app/interfaces/v1.pb.dart` → `Arc`；`lib/grpc/bilibili/app/archive/v1.pb.dart` → `Stat` |
| 空间合集 / 系列 | `lib/models_new/member/season_web/archive.dart` → `SeasonArchive` / `ArchiveStat` |
| 空间投币 / 点赞视频 | `lib/models_new/member/coin_like_arc/item.dart` → `CoinLikeArcItem` |
| 空间动态视频 | `lib/models/dynamics/result.dart` → `Stat` |
