import 'dart:async';
import 'dart:math' as math;

import 'package:PiliPlus/bili_feed/core/bili_feed_request_scheduler.dart';
import 'package:PiliPlus/bili_feed/core/bili_feed_batch_allocator.dart';
import 'package:PiliPlus/bili_feed/core/bili_filter_engine.dart';
import 'package:PiliPlus/bili_feed/core/bili_quality_scoring.dart';
import 'package:PiliPlus/bili_feed/core/chinese_converter.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_rule.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_video_item.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/models/common/search/search_type.dart';
import 'package:PiliPlus/models/search/result.dart';
import 'package:PiliPlus/pages/common/common_controller.dart';
import 'package:PiliPlus/pages/search_panel/video/controller.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

/// 单个关键词规则的拉取工作器（Worker）
/// 每个启用中的 [BiliFeedRule] 对应一个 Worker，内部复用独立的 [SearchVideoController]
/// 负责按页向 B 站请求搜索结果、执行布尔过滤与去重，并将合格视频暂存至 [buffer]。
/// 翻页只向前推进；到达搜索接口页数上限、返回空列表或报错时即视为该词条到底，不再回绕第 1 页。
class _KeywordWorker {
  /// B 站搜索接口通常最多支持 50 页有效结果，超过此上限即视为该词条到底
  static const int maxValidPage = 50;

  final String channelId;
  final BiliFeedRule rule;
  late final SearchVideoController searchController;

  /// 过滤后待抽取的视频缓冲区，供上层按配额抽取
  final List<SearchVideoItemModel> buffer = [];

  /// 记录该 Worker 已向列表投递过的视频 ID，规则增量变更时用于从全局去重集精确摘除
  final Set<String> deliveredIds = {};

  /// 记录本轮补仓遇到的最后一条接口错误信息（用于刷新失败时向用户提示）
  String? lastErrorMsg;

  /// 是否对本频道规则应用布尔筛选语法
  final bool useFilterSyntax;

  _KeywordWorker({
    required this.channelId,
    required this.rule,
    this.useFilterSyntax = true,
  }) {
    searchController = SearchVideoController(
      keyword: useFilterSyntax
          ? rule.keyword
          : BiliFilterEngine.stripSyntax(rule.keyword),
      searchType: SearchType.video,
      tag: 'curated_${channelId}_${rule.id}',
    );
    // 选推默认开启标题精确匹配，且始终严格过滤（不启用搜索页的虚化显示模式）
    searchController.titleMatchOnly.value = true;
    searchController.dimmedMode.value = false;
    // 恢复上次持久化保存的分页游标；若历史游标越界（如 > 50 页）则归 1 防卡死
    final safePage = (rule.currentPage < 1 || rule.currentPage > maxValidPage)
        ? 1
        : rule.currentPage;
    rule.currentPage = safePage;
    searchController.page = safePage;
  }

  /// 重置页码与缓冲区（规则变更或手动重载时调用）
  void reset() {
    searchController.page = 1;
    searchController.isEnd = false;
    searchController.clearSeenVideoIds();
    rule.currentPage = 1;
    lastErrorMsg = null;
    deliveredIds.clear();
    buffer.clear();
  }

  /// 释放内部 SearchVideoController 资源与缓冲区
  void dispose() {
    buffer.clear();
    deliveredIds.clear();
    try {
      searchController.onClose();
    } catch (_) {}
  }

  /// 向接口补充拉取视频，直到缓冲区有效数量达到 [targetCount]、达到单次最大翻页次数,
  /// 或该词条真正翻到底（接口返回空列表/报错）为止。
  /// 一旦到底即置 [SearchVideoController.isEnd]，此后不再补仓，也不会回绕第 1 页。
  Future<void> replenish(
    int targetCount, {
    int maxAttempts = 4,
    bool Function()? isCancelled,
    bool Function(SearchVideoItemModel item)? isAlreadySeen,
  }) async {
    int attempts = 0;
    lastErrorMsg = null;

    String itemKey(SearchVideoItemModel item) {
      if (item.bvid != null && item.bvid!.isNotEmpty) return item.bvid!;
      if (item.aid != null && item.aid != 0) return item.aid.toString();
      return '';
    }

    final Set<String> bufferedKeys = {
      for (final item in buffer)
        if (itemKey(item).isNotEmpty) itemKey(item),
    };

    // 单次补仓最多请求 maxAttempts 页，避免极端过滤条件导致无限翻页或触发风控
    while (buffer.length < targetCount && attempts < maxAttempts) {
      if (isCancelled?.call() == true) break;
      if (searchController.isEnd) break;
      // 达到搜索接口页数上限：该词条到底，不再回绕第 1 页
      if (searchController.page > maxValidPage) {
        searchController.isEnd = true;
        break;
      }
      attempts++;

      // 发起单页搜索请求（底层调用 SearchHttp.searchByType）
      final res = await searchController.customGetData();
      if (res case Success(:final response)) {
        final rawList = response.list;
        if (rawList == null || rawList.isEmpty) {
          // 接口没有更多数据：该词条彻底到底
          searchController.isEnd = true;
          break;
        }

        // 启用语法时复用搜索模块四维过滤；关闭时跳过语法过滤，仍保留黑名单 UP 一票否决
        final filtered = useFilterSyntax
            ? searchController.getDataList(response)
            : BiliFilterEngine.filterSearchVideos(
                rawList,
                keyword: rule.keyword,
                enableSyntax: false,
                titleMatchOnly: false,
              );
        // 无论本页过滤后是否为空，页码都向前推进，确保下次不会卡死在同一页
        searchController.page++;
        rule.currentPage = searchController.page;

        if (filtered != null && filtered.isNotEmpty) {
          // 选推专属额外筛选层：剔除课堂/充电视频，并前置全局去重与缓冲内去重
          final validList = <SearchVideoItemModel>[];
          for (final item in filtered) {
            if (BiliFilterEngine.isClassroomVideo(item)) continue;
            if (BiliFilterEngine.isChargingVideo(item)) continue;
            final key = itemKey(item);
            if (key.isNotEmpty && bufferedKeys.contains(key)) continue;
            if (isAlreadySeen?.call(item) ?? false) continue;
            if (key.isNotEmpty) bufferedKeys.add(key);
            validList.add(item);
          }
          if (validList.isNotEmpty) {
            buffer.addAll(validList);
            // 缓冲区已满足有效配额要求，立即结束本次补仓
            if (buffer.length >= targetCount) {
              break;
            }
          } else {
            // 本页全被过滤或已看过，短暂休眠 100ms 后继续翻下一页
            await Future.delayed(const Duration(milliseconds: 100));
          }
        } else {
          // 本页全被过滤或已全部看过，间隔 100ms 防止高频连续请求触发风控
          await Future.delayed(const Duration(milliseconds: 100));
        }
      } else {
        // 请求报错（网络/412/风控等）：保留当前页码供下次重试，不回绕也不标记到底
        lastErrorMsg = res is Error ? res.errMsg : '请求失败';
        break;
      }
    }
  }
}

/// 选推信息流主控制器（挂载于首页「选推」Tab）
/// 负责管理多词条 Worker 池、均分配额拉取、跨词条全局去重、列表缓存与刷新状态。
class BiliFeedController extends GetxController
    with ScrollOrRefreshMixin, RefreshImplMixin {
  /// 所属选推频道 ID（默认 `'default'`，用于多频道数据与缓存隔离）
  final String channelId;

  BiliFeedController({this.channelId = BiliFeedStorage.defaultChannelId});

  /// 标记规则是否发生变更；当页面重新激活或构建时若为 true，将触发全量重载
  bool needReload = false;
  bool get needRefresh => needReload;
  set needRefresh(bool v) => needReload = v;

  void markNeedRefresh() => markNeedReload();
  void markNeedReload() {
    needReload = true;
  }

  /// 设置页保存/退出且规则有变化时调用：
  /// [fullReload] 为 true（重置默认/导入）时全量重置；
  /// 为 false（单条规则增删改/开关）时仅增量移除受影响规则的旧视频并保留其余规则进度与内容。
  Future<void> onRulesChanged({bool fullReload = false}) async {
    needReload = false;
    if (fullReload) {
      await onReload();
      return;
    }
    await _syncRulesIncrementally();
  }

  @override
  final ScrollController scrollController = ScrollController();

  /// 当前启用规则对应的 Worker 列表
  final List<_KeywordWorker> _workers = [];

  /// 当前界面展示的视频数据列表（最多保留 200 条）
  final List<BiliFeedVideoItemModel> items = [];

  /// 跨词条全局去重集合（bvid/aid），防止同一视频在不同关键词下重复出现
  final Set<String> _globalSeenIds = {};

  /// 向全局去重集合写入 ID，超过 1500 条时淘汰最早的 300 条以控制内存
  void _addSeenId(String idKey) {
    if (idKey.isEmpty) return;
    if (_globalSeenIds.length >= 1500) {
      _globalSeenIds.removeAll(_globalSeenIds.take(300).toList());
    }
    _globalSeenIds.add(idKey);
  }

  /// 当前启用规则集合的指纹，用于快速检测规则是否发生变化
  String _rulesFingerprint = '';

  /// 上次下拉刷新插入的新视频数量，用于在列表中渲染「上次看到这里 / 点击刷新」分隔卡片
  int? lastRefreshAt;

  /// 并发互斥锁，防止同时触发多个刷新/加载请求
  bool _isLoading = false;
  bool get isLoading => _isLoading;

  /// 请求世代令牌：用于让规则重载（onReload）覆盖旧的在途请求，避免被 _isLoading 丢弃
  int _requestEpoch = 0;

  /// 当 15 % n != 0 时，轮转分摊余数名额的起始偏移，避免每次都由前几条规则拿多出的 1 条
  int _remainderOffset = 0;

  /// 驱动 UI 状态切换的响应式对象（Loading / Success / Error）
  final Rx<LoadingState<List<BiliFeedVideoItemModel>?>> loadingState =
      Rx<LoadingState<List<BiliFeedVideoItemModel>?>>(LoadingState.loading());

  /// 是否还有更多内容：所有规则都真正翻到底（接口已无数据）后置为 false，
  /// UI 据此停止触底自动加载并展示「没有更多了」。
  final RxBool hasMore = true.obs;

  /// 是否正在加载/深扫更多内容（供底部 footer 展示加载中状态）
  final RxBool loadingRx = false.obs;

  /// 是否按视频品质分加权优先排序（持久化至当前频道配置）
  final RxBool sortByQuality = true.obs;

  /// 是否仅展示精选品级视频（持久化至当前频道配置，切换即时生效）
  final RxBool onlyCuratedQuality = false.obs;

  /// 连续空批次数（仅作诊断用；达到深扫上限后会将 [hasMore] 置 false）
  int _emptyBatchCount = 0;

  /// 上一次空批次时的接口错误文案，用于避免触底重试时重复弹 toast
  String? _lastEmptyErrorMsg;

  /// 根据各 Worker 的结束状态与缓冲区重新计算 [hasMore]
  void _refreshHasMore() {
    hasMore.value =
        _workers.isNotEmpty &&
        _workers.any((w) => w.buffer.isNotEmpty || !w.searchController.isEnd);
  }

  /// 下拉刷新时若已到底，则把已结束的词条重新从第 1 页打开，
  /// 仅用于发现新发布的视频（全局去重集保留，不会重复展示看过的内容）。
  void _reopenExhaustedWorkers() {
    _lastEmptyErrorMsg = null;
    for (final w in _workers) {
      if (w.searchController.isEnd) {
        w.searchController.isEnd = false;
        w.searchController.page = 1;
        w.rule.currentPage = 1;
      }
    }
    _refreshHasMore();
  }

  /// 计算启用规则列表的指纹字符串（包含 id、关键词、启用状态、排序）
  String _calcRulesFingerprint(List<BiliFeedRule> rules) {
    return rules
        .map((r) => '${r.id}:${r.keyword}:${r.enabled}:${r.order}')
        .join(';');
  }

  @override
  void onInit() {
    super.onInit();
    final ch = BiliFeedStorage.getChannel(channelId);
    sortByQuality.value = ch?.qualitySortEnabled ?? true;
    onlyCuratedQuality.value = ch?.curatedOnlyEnabled ?? false;
    _reloadWorkers();

    // 优先读取本地缓存实现冷启动秒开；同时过滤掉历史缓存中可能残留的课堂/充电视频
    final cached = BiliFeedStorage.getLastFeedItems(channelId: channelId);
    if (cached.isNotEmpty) {
      final validCached = cached.where((item) {
        if (BiliFilterEngine.isClassroomVideo(item)) {
          return false;
        }
        final title = ChineseConverter.toSimplified(item.title.toLowerCase());
        if (title.contains('充电专属') ||
            title.contains('充电专享') ||
            title.contains('包月充电')) {
          return false;
        }
        return true;
      }).toList();
      items.addAll(validCached);
      for (final item in validCached) {
        final key = (item.bvid != null && item.bvid!.isNotEmpty)
            ? item.bvid!
            : (item.aid != null && item.aid != 0)
            ? item.aid.toString()
            : '';
        if (key.isNotEmpty) {
          _addSeenId(key);
          if (item.fromKeyword != null) {
            for (final w in _workers) {
              if (w.rule.keyword == item.fromKeyword) {
                w.deliveredIds.add(key);
                break;
              }
            }
          }
        }
      }
      loadingState.value = Success(List<BiliFeedVideoItemModel>.from(items));
    } else {
      // 无本地缓存时立即发起首屏拉取
      onLoadMore();
    }
  }

  @override
  void onClose() {
    _requestEpoch++;
    BiliFeedRequestScheduler.instance.cancelChannel(channelId);
    _disposeWorkers();
    scrollController.dispose();
    super.onClose();
  }

  void _disposeWorkers() {
    for (final w in _workers) {
      w.dispose();
    }
    _workers.clear();
  }

  int _resolveChannelOrder() {
    final channels = BiliFeedStorage.getChannels();
    for (final ch in channels) {
      if (ch.id == channelId) return ch.order;
    }
    return 9999;
  }

  /// 根据本地最新启用的规则列表重建所有 Worker
  void _reloadWorkers() {
    final rules = BiliFeedStorage.getRules(channelId: channelId)
        .where((r) => r.enabled)
        .toList();
    final useFilterSyntax =
        BiliFeedStorage.getChannel(channelId)?.filterSyntaxEnabled ?? true;
    _rulesFingerprint = _calcRulesFingerprint(rules);
    _disposeWorkers();
    for (final rule in rules) {
      _workers.add(
        _KeywordWorker(
          channelId: channelId,
          rule: rule,
          useFilterSyntax: useFilterSyntax,
        ),
      );
    }
    _refreshHasMore();
  }

  /// 提取视频唯一标识键（优先 bvid，其次 aid / id），用于全局去重
  String _getIdKey(SearchVideoItemModel item) {
    return (item.bvid != null && item.bvid!.isNotEmpty)
        ? item.bvid!
        : (item.aid != null && item.aid != 0)
        ? item.aid.toString()
        : item.id?.toString() ?? '';
  }

  /// 调度多词条 Worker 拉取并组装一批新视频（单批上限 15 条）
  /// 统一经由 [BiliFeedRequestScheduler] 串行调度，避免多频道并发触发风控。
  Future<List<BiliFeedVideoItemModel>?> _fetchBatch({
    required BiliFeedRequestType requestType,
    required int epoch,
  }) {
    return BiliFeedRequestScheduler.instance
        .schedule<List<BiliFeedVideoItemModel>>(
          channelId: channelId,
          channelOrder: _resolveChannelOrder(),
          type: requestType,
          task: (isCancelled) => _executeFetchBatch(
            isCancelled: () =>
                isCancelled() || epoch != _requestEpoch || isClosed,
          ),
        );
  }

  /// 实际执行单频道批次拉取
  /// 流程：检测规则指纹 -> 串行补仓 -> 均分配额抽取 -> 余数按存量降序补位 -> 落盘页码 -> 随机打散
  Future<List<BiliFeedVideoItemModel>> _executeFetchBatch({
    required bool Function() isCancelled,
  }) async {
    if (isCancelled()) return [];

    // 1. 每次拉取前比对规则指纹，若设置页外围修改了规则则自动重建 Worker 池
    final currentRules = BiliFeedStorage.getRules(channelId: channelId)
        .where((r) => r.enabled)
        .toList();
    final newFingerprint = _calcRulesFingerprint(currentRules);
    if (newFingerprint != _rulesFingerprint) {
      _reloadWorkers();
    }

    // 所有规则均被禁用时直接返回空批次
    if (_workers.isEmpty) {
      hasMore.value = false;
      return [];
    }

    // 清空上一批遗留的接口错误，保证本批的错误判断只反映本次请求
    for (final w in _workers) {
      w.lastErrorMsg = null;
    }

    // 2. 计算单批配额：每批最多 15 条，按启用规则数均分并将余数 (15 % n) 轮转分摊进配额，
    //    避免规则数不能整除 15 时在补仓阶段产生结构性缺货
    const int maxTotal = 15;
    final int n = _workers.length;
    final quotaPlan = allocateFeedQuotas(
      n: n,
      maxTotal: maxTotal,
      remainderOffset: _remainderOffset,
    );
    final List<int> quotas = quotaPlan.quotas;
    _remainderOffset = quotaPlan.nextOffset;

    final List<BiliFeedVideoItemModel> batch = [];
    final Set<String> batchIds = {};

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
      if (worker.buffer.isNotEmpty) {
        worker.buffer.removeWhere(isSeenInGlobal);
      }
      if (worker.buffer.length < target) {
        await worker.replenish(
          target,
          isCancelled: isCancelled,
          isAlreadySeen: isSeenInGlobal,
        );
        if (isCancelled()) return [];
        await Future.delayed(const Duration(milliseconds: 100));
      }
    }

    if (isCancelled()) return [];

    // 从指定 Worker 缓冲区抽取一条视频（受全局去重集约束）
    bool tryTakeOne(_KeywordWorker worker) {
      while (worker.buffer.isNotEmpty) {
        final item = worker.buffer.removeAt(0);
        final idKey = _getIdKey(item);

        if (idKey.isNotEmpty) {
          if (batchIds.contains(idKey)) {
            continue;
          }
          if (_globalSeenIds.contains(idKey)) {
            continue;
          }
          batchIds.add(idKey);
          worker.deliveredIds.add(idKey);
          _addSeenId(idKey);
        }
        batch.add(
          BiliFeedVideoItemModel.fromSearchItem(
            item,
            worker.rule.keyword,
          ),
        );
        return true;
      }
      return false;
    }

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

    // 5b. 二次按需补仓：若现有缓冲区已耗尽但仍不足 15 条，
    //     向本轮未报错且未枯竭的 Worker 追加最多 2 页补拉，尽量凑满单批 15 条
    if (remainingSlots > 0) {
      bool isSeenOrInBatch(SearchVideoItemModel item) {
        final key = _getIdKey(item);
        return key.isNotEmpty &&
            (batchIds.contains(key) || _globalSeenIds.contains(key));
      }

      for (final worker in _workers) {
        if (remainingSlots <= 0 || isCancelled()) break;
        if (worker.lastErrorMsg != null || worker.searchController.isEnd) {
          continue;
        }
        await worker.replenish(
          remainingSlots,
          maxAttempts: 2,
          isCancelled: isCancelled,
          isAlreadySeen: isSeenOrInBatch,
        );
        if (isCancelled()) return [];
        while (remainingSlots > 0 && tryTakeOne(worker)) {
          remainingSlots--;
        }
        if (remainingSlots > 0) {
          await Future.delayed(const Duration(milliseconds: 100));
        }
      }
    }

    // 6. 批量落盘所有词条的最新分页游标，单次拉取仅触发 1 次 Hive 写入
    final Map<String, int> pagesToUpdate = {};
    for (final worker in _workers) {
      pagesToUpdate[worker.rule.id] = worker.rule.currentPage;
    }
    await BiliFeedStorage.updateRulePages(pagesToUpdate, channelId: channelId);

    // 更新「是否还有更多」：所有词条都真正翻到底时置 false
    _refreshHasMore();

    // 7. 批次内排序：默认按品质分加权优先（精选靠前、预警沉底、轻微打散），关闭时纯随机打散
    if (sortByQuality.value) {
      sortBatchByQuality(batch);
    } else {
      batch.shuffle(math.Random());
    }
    return batch;
  }

  /// 切换当前频道「品质优先排序」并持久化
  Future<void> toggleSortByQuality() async {
    final next = !sortByQuality.value;
    sortByQuality.value = next;
    await _persistChannelPrefs(sortByQuality: next);
    if (next && items.isNotEmpty) {
      sortBatchByQuality(items);
      lastRefreshAt = null;
      loadingState.value = Success(List<BiliFeedVideoItemModel>.from(items));
    }
  }

  /// 切换当前频道「仅精选」即时过滤并持久化
  Future<void> toggleOnlyCuratedQuality() async {
    final next = !onlyCuratedQuality.value;
    onlyCuratedQuality.value = next;
    await _persistChannelPrefs(onlyCuratedQuality: next);
    loadingState.refresh();
  }

  Future<void> _persistChannelPrefs({
    bool? sortByQuality,
    bool? onlyCuratedQuality,
  }) async {
    final channels = BiliFeedStorage.getChannels();
    final idx = channels.indexWhere((c) => c.id == channelId);
    if (idx < 0) return;
    if (sortByQuality != null) {
      channels[idx].sortByQuality = sortByQuality;
    }
    if (onlyCuratedQuality != null) {
      channels[idx].onlyCuratedQuality = onlyCuratedQuality;
    }
    await BiliFeedStorage.saveChannels(channels);
  }

  /// 按视频品质评分对单批视频进行加权排序：
  /// 精选品级靠前、常规居中、数据不足次之、预警低质（`q-warning`）沉底；
  /// 同层级按综合分降序并加入 ±2.0 微抖动，避免同一关键词扎堆。
  static void sortBatchByQuality(
    List<BiliFeedVideoItemModel> batch, {
    math.Random? random,
  }) {
    if (batch.length <= 1) return;
    final rng = random ?? math.Random();
    final scored = batch.map((item) {
      final evaluated = evaluateVideoQuality(
        QualityVideoData.fromFeedItem(item),
      );
      final int tier;
      final double score;
      if (evaluated == null) {
        tier = 0;
        score = 0;
      } else if (evaluated.quadrant.className == 'q-warning') {
        tier = -1;
        score = evaluated.scoreDetail.score.toDouble();
      } else if (isCuratedQualityClass(evaluated.quadrant.className)) {
        tier = 2;
        score = evaluated.scoreDetail.score.toDouble();
      } else {
        tier = 1;
        score = evaluated.scoreDetail.score.toDouble();
      }
      final jitter = (rng.nextDouble() - 0.5) * 4.0;
      return (item: item, tier: tier, key: score + jitter);
    }).toList()
      ..sort((a, b) {
        final tierCmp = b.tier.compareTo(a.tier);
        if (tierCmp != 0) return tierCmp;
        return b.key.compareTo(a.key);
      });

    for (int i = 0; i < scored.length; i++) {
      batch[i] = scored[i].item;
    }
  }

  /// 判断单条选推视频是否满足「精选」品级（排除常规、样本不足与预警低质）
  static bool isCuratedItem(BiliFeedVideoItemModel item) {
    final evaluated = evaluateVideoQuality(QualityVideoData.fromFeedItem(item));
    if (evaluated == null) return false;
    final cls = evaluated.quadrant.className;
    return cls != 'q-warning' && isCuratedQualityClass(cls);
  }

  String _getItemFeedKey(BiliFeedVideoItemModel item) {
    return (item.bvid != null && item.bvid!.isNotEmpty)
        ? item.bvid!
        : (item.aid != null && item.aid != 0)
        ? item.aid.toString()
        : '';
  }

  /// 移除当前选推列表中与 [newBatch] 重复的旧视频，并同步修正分隔卡片索引
  void _removeDuplicatesFromItems(List<BiliFeedVideoItemModel> newBatch) {
    final newKeys = newBatch
        .map(_getItemFeedKey)
        .where((k) => k.isNotEmpty)
        .toSet();
    if (newKeys.isEmpty || items.isEmpty) return;

    for (int i = items.length - 1; i >= 0; i--) {
      final key = _getItemFeedKey(items[i]);
      if (key.isNotEmpty && newKeys.contains(key)) {
        items.removeAt(i);
        if (lastRefreshAt != null && i < lastRefreshAt!) {
          lastRefreshAt = math.max(0, lastRefreshAt! - 1);
        }
      }
    }
  }

  /// 下拉刷新 / 点击「上次看到这里」触发：拉取新批次并头插到列表顶部
  @override
  Future<void> onRefresh() async {
    if (_isLoading) {
      SmartDialog.showToast('正在加载中，请稍候');
      return;
    }
    _isLoading = true;
    loadingRx.value = true;
    _lastEmptyErrorMsg = null;
    _emptyBatchCount = 0;
    final int epoch = _requestEpoch;

    try {
      if (_workers.isEmpty) {
        _reloadWorkers();
      }
      // 已到底时，下拉刷新将各词条重新从第 1 页打开，仅用于发现新内容
      if (!hasMore.value) {
        _reopenExhaustedWorkers();
      }
      final newBatch = await _fetchBatch(
        requestType: BiliFeedRequestType.refresh,
        epoch: epoch,
      );
      if (newBatch == null || epoch != _requestEpoch || isClosed) return;
      if (newBatch.isNotEmpty) {
        // 先去掉选推页中与新批次重复的旧视频
        _removeDuplicatesFromItems(newBatch);
        // 头插到索引 0，并将分隔卡片位置设为新插入的数量，标记新旧内容分界线
        items.insertAll(0, newBatch);
        lastRefreshAt = newBatch.length;
        // 列表最多保留 200 条，超出部分从尾部裁剪
        if (items.length > 200) {
          items.removeRange(200, items.length);
        }
        // 更新本地冷启动缓存，并通知 Obx 重绘界面
        BiliFeedStorage.saveLastFeedItems(items, channelId: channelId);
        loadingState.value = Success(List<BiliFeedVideoItemModel>.from(items));
      } else {
        if (items.isEmpty) {
          // 仅当列表原本为空且未拉到数据时才切换为空态 Success，避免覆盖已有内容
          loadingState.value = const Success(<BiliFeedVideoItemModel>[]);
        }
        if (_workers.isEmpty) {
          SmartDialog.showToast('当前未启用任何选推规则');
        } else {
          final errMsg = _workers
              .map((w) => w.lastErrorMsg)
              .whereType<String>()
              .firstOrNull;
          SmartDialog.showToast(
            errMsg != null ? '刷新失败：$errMsg' : '没有更多了',
          );
        }
      }
    } catch (e) {
      if (epoch != _requestEpoch) return;
      if (items.isEmpty) {
        loadingState.value = Error(e.toString());
      } else {
        SmartDialog.showToast('刷新失败：$e');
      }
    } finally {
      if (epoch == _requestEpoch) {
        _isLoading = false;
      }
      loadingRx.value = false;
    }
  }

  /// 上滑触底触发：拉取新批次并追加到列表尾部
  /// 若本轮扫描窗口没有新视频但接口仍有后续页，会继续向后扫描（上限若干轮），
  /// 直到拉到内容或真正翻到底，避免「无数据又无提示」的悬空状态
  Future<void> onLoadMore({bool force = false}) async {
    if (!force && (_isLoading || !hasMore.value)) return;
    _isLoading = true;
    loadingRx.value = true;
    final int epoch = _requestEpoch;
    // 单次触底最多连续深扫 3 轮，降低严苛词条下的等待时长与 412 风控风险
    const int maxScanRounds = 3;

    try {
      if (_workers.isEmpty) {
        _reloadWorkers();
      }
      while (true) {
        if (epoch != _requestEpoch || isClosed) return;
        final newBatch = await _fetchBatch(
          requestType: BiliFeedRequestType.loadMore,
          epoch: epoch,
        );
        if (newBatch == null || epoch != _requestEpoch || isClosed) return;
        if (newBatch.isNotEmpty) {
          _lastEmptyErrorMsg = null;
          _emptyBatchCount = 0;
          // 先去掉选推页中与新批次重复的旧视频
          _removeDuplicatesFromItems(newBatch);
          // 上拉加载只向尾部追加、不做头部裁剪，避免视口跳动与底部循环触发；
          // 冷启动缓存由 saveLastFeedItems 自动截断保留前 100 条
          items.addAll(newBatch);
          BiliFeedStorage.saveLastFeedItems(items, channelId: channelId);
          loadingState.value = Success(
            List<BiliFeedVideoItemModel>.from(items),
          );
          break;
        }
        if (items.isEmpty) {
          loadingState.value = const Success(<BiliFeedVideoItemModel>[]);
          break;
        }
        // 已有内容但未拉到新批次：若是接口报错（风控/网络）给出提示并停止重试
        final errMsg = _workers
            .map((w) => w.lastErrorMsg)
            .whereType<String>()
            .firstOrNull;
        if (errMsg != null) {
          if (errMsg != _lastEmptyErrorMsg) {
            _lastEmptyErrorMsg = errMsg;
            SmartDialog.showToast('加载失败：$errMsg');
          }
          break;
        }
        // 本轮扫描窗口内全被筛掉，但接口还有后续页：继续向后扫
        if (!hasMore.value) break;
        _emptyBatchCount++;
        if (_emptyBatchCount >= maxScanRounds) {
          // 深扫仍无结果，视为暂时到底（下拉刷新可继续向后尝试）
          hasMore.value = false;
          break;
        }
        await Future.delayed(const Duration(milliseconds: 200));
      }
    } catch (e) {
      if (epoch != _requestEpoch) return;
      if (items.isEmpty) {
        loadingState.value = Error(e.toString());
      }
    } finally {
      if (epoch == _requestEpoch) {
        _isLoading = false;
      }
      loadingRx.value = false;
    }
  }

  /// 全量重置并重新加载（清空列表、全局去重集与各规则页码）
  Future<void> onReload() async {
    _requestEpoch++;
    _lastEmptyErrorMsg = null;
    _emptyBatchCount = 0;
    loadingRx.value = false;
    items.clear();
    _globalSeenIds.clear();
    lastRefreshAt = null;
    if (scrollController.hasClients) {
      scrollController.jumpTo(0);
    }
    loadingState.value = LoadingState.loading();
    _reloadWorkers();
    for (final w in _workers) {
      w.reset();
    }
    await BiliFeedStorage.updateRulePages(
      {for (final w in _workers) w.rule.id: 1},
      channelId: channelId,
    );
    await onLoadMore(force: true);
  }

  /// 增量同步规则变化：仅移除被关闭/删除/改词规则对应的旧视频，其余规则的页码与展示内容原样保留
  Future<void> _syncRulesIncrementally() async {
    final newRules = BiliFeedStorage.getRules(channelId: channelId)
        .where((r) => r.enabled)
        .toList();
    final useFilterSyntax =
        BiliFeedStorage.getChannel(channelId)?.filterSyntaxEnabled ?? true;
    final newFingerprint = _calcRulesFingerprint(newRules);
    final bool hasPageReset = _workers.any(
      (oldW) => newRules.any(
        (r) =>
            r.id == oldW.rule.id &&
            r.currentPage == 1 &&
            oldW.rule.currentPage != 1,
      ),
    );
    if (newFingerprint == _rulesFingerprint && !hasPageReset) {
      return;
    }

    final Map<String, BiliFeedRule> newById = {
      for (final r in newRules) r.id: r,
    };

    // 1. 找出被禁用、被删除或关键词已变更的旧规则，仅移除它们产出的视频与去重记录
    final Set<String> removedKeywords = {};
    final List<_KeywordWorker> keptWorkers = [];
    for (final oldW in _workers) {
      final newRule = newById[oldW.rule.id];
      if (newRule == null ||
          newRule.keyword != oldW.rule.keyword ||
          (newRule.currentPage == 1 && oldW.rule.currentPage != 1)) {
        removedKeywords.add(oldW.rule.keyword);
        _globalSeenIds.removeAll(oldW.deliveredIds);
        oldW.dispose();
      } else {
        // 同步最新的排序号
        oldW.rule.order = newRule.order;
        keptWorkers.add(oldW);
      }
    }

    // 补回保留 Worker 的已投递 ID（防止跨词条共享 ID 被误删）
    for (final w in keptWorkers) {
      _globalSeenIds.addAll(w.deliveredIds);
    }

    if (removedKeywords.isNotEmpty && items.isNotEmpty) {
      for (int i = items.length - 1; i >= 0; i--) {
        final kw = items[i].fromKeyword;
        if (kw != null && removedKeywords.contains(kw)) {
          items.removeAt(i);
          if (lastRefreshAt != null && i < lastRefreshAt!) {
            lastRefreshAt = math.max(0, lastRefreshAt! - 1);
          }
        }
      }
    }

    // 2. 按新顺序重建 _workers，并记录新启用/新增/改词的 Worker
    final Map<String, _KeywordWorker> keptById = {
      for (final w in keptWorkers) w.rule.id: w,
    };
    final List<_KeywordWorker> updatedWorkers = [];
    final List<_KeywordWorker> addedWorkers = [];
    for (final rule in newRules) {
      final existing = keptById[rule.id];
      if (existing != null) {
        updatedWorkers.add(existing);
      } else {
        final fresh = _KeywordWorker(
          channelId: channelId,
          rule: rule,
          useFilterSyntax: useFilterSyntax,
        );
        updatedWorkers.add(fresh);
        addedWorkers.add(fresh);
      }
    }

    _workers
      ..clear()
      ..addAll(updatedWorkers);
    _rulesFingerprint = newFingerprint;
    _refreshHasMore();

    // 3. 若没有新增/改词规则，或当前列表已空：直接更新视图或拉取首屏
    if (addedWorkers.isEmpty) {
      BiliFeedStorage.saveLastFeedItems(items, channelId: channelId);
      loadingState.value = Success(List<BiliFeedVideoItemModel>.from(items));
      return;
    }

    if (items.isEmpty) {
      await onLoadMore(force: true);
      return;
    }

    // 4. 仅针对新增/改词的 Worker 拉取一批新视频插入顶部，不影响其他规则的页码与内容
    _requestEpoch++;
    final int epoch = _requestEpoch;
    _isLoading = true;
    try {
      final int quota = math.max(1, 15 ~/ math.max(1, _workers.length));
      final scheduledOk = await BiliFeedRequestScheduler.instance
          .schedule<bool>(
            channelId: channelId,
            channelOrder: _resolveChannelOrder(),
            type: BiliFeedRequestType.refresh,
            task: (isCancelled) async {
              bool cancelled() =>
                  isCancelled() || epoch != _requestEpoch || isClosed;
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
                );
                if (cancelled()) return false;
                await Future.delayed(const Duration(milliseconds: 100));
              }
              return !cancelled();
            },
          );
      if (scheduledOk != true || epoch != _requestEpoch || isClosed) return;

      final List<BiliFeedVideoItemModel> freshBatch = [];
      final Set<String> batchIds = {};
      for (final worker in addedWorkers) {
        int count = 0;
        while (worker.buffer.isNotEmpty && count < quota) {
          final item = worker.buffer.removeAt(0);
          final idKey = _getIdKey(item);
          if (idKey.isNotEmpty) {
            if (batchIds.contains(idKey) || _globalSeenIds.contains(idKey)) {
              continue;
            }
            batchIds.add(idKey);
            worker.deliveredIds.add(idKey);
            _addSeenId(idKey);
          }
          freshBatch.add(
            BiliFeedVideoItemModel.fromSearchItem(item, worker.rule.keyword),
          );
          count++;
        }
      }

      if (addedWorkers.isNotEmpty) {
        await BiliFeedStorage.updateRulePages(
          {for (final w in addedWorkers) w.rule.id: w.rule.currentPage},
          channelId: channelId,
        );
      }

      if (freshBatch.isNotEmpty) {
        freshBatch.shuffle(math.Random());
        _removeDuplicatesFromItems(freshBatch);
        items.insertAll(0, freshBatch);
        lastRefreshAt = freshBatch.length;
        if (items.length > 200) {
          items.removeRange(200, items.length);
        }
      }
      _refreshHasMore();
      BiliFeedStorage.saveLastFeedItems(items, channelId: channelId);
      loadingState.value = Success(List<BiliFeedVideoItemModel>.from(items));
    } finally {
      if (epoch == _requestEpoch) {
        _isLoading = false;
      }
    }
  }

  /// 从当前列表中移除指定索引的视频卡片并更新缓存
  void removeItem(int index) {
    if (index >= 0 && index < items.length) {
      // 若删除的卡片位于分隔线之前，分隔线索引同步前移 1 位以保持位置准确
      if (lastRefreshAt != null && index < lastRefreshAt!) {
        lastRefreshAt = lastRefreshAt! - 1;
      }
      items.removeAt(index);
      BiliFeedStorage.saveLastFeedItems(items, channelId: channelId);
      loadingState.value = Success(List<BiliFeedVideoItemModel>.from(items));
    }
  }
}

// 别名保证向后兼容
typedef CuratedFeedController = BiliFeedController;
