import 'dart:async';
import 'dart:math' as math;

import 'package:PiliPlus/bili_feed/core/bili_feed_batch_allocator.dart';
import 'package:PiliPlus/bili_feed/core/bili_feed_batch_sorter.dart';
import 'package:PiliPlus/bili_feed/core/bili_feed_cache_store.dart';
import 'package:PiliPlus/bili_feed/core/bili_feed_request_scheduler.dart';
import 'package:PiliPlus/bili_feed/core/bili_filter_engine.dart';
import 'package:PiliPlus/bili_feed/core/bili_quality_scoring.dart';
import 'package:PiliPlus/bili_feed/core/bili_up_space_service.dart';
import 'package:PiliPlus/bili_feed/core/bili_video_blacklist_service.dart';
import 'package:PiliPlus/bili_feed/core/chinese_converter.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_rule.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_video_item.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/models/common/search/search_type.dart';
import 'package:PiliPlus/models/common/search/video_search_type.dart';
import 'package:PiliPlus/models/search/result.dart' show SearchVideoData;
import 'package:PiliPlus/pages/common/common_controller.dart';
import 'package:PiliPlus/pages/search_panel/video/controller.dart';
import 'package:PiliPlus/pages/search_panel/video/widgets/video_search_filter_sheet.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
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

  /// 过滤后待抽取的视频缓冲区，供上层按配额抽取并支持落盘持久化
  final List<BiliFeedVideoItemModel> buffer = [];

  /// 记录该 Worker 已向列表投递过的视频 ID，规则增量变更时用于从全局去重集精确摘除
  final Set<String> deliveredIds = {};

  /// 记录本轮补仓遇到的最后一条接口错误信息（用于刷新失败时向用户提示）
  String? lastErrorMsg;

  /// 记录本轮补仓遇到的最后一条接口错误码（用于准确识别 412 / 429 / -352 / -509 等风控码）
  int? lastErrorCode;

  /// 连续非风控报错次数（用于配额分配降权，防止长期失效的规则饿死健康规则；成功后归零）
  int consecutiveErrors = 0;

  /// 是否对本频道规则应用布尔筛选语法
  final bool useFilterSyntax;

  /// 当前频道的三项内容筛选配置（发布时间 / 内容时长 / 内容分区）
  final VideoSearchFilterSelection searchFilter;

  /// 当前频道的排序方式
  final ArchiveFilterType sortOrder;

  /// 是否属于 UP 主精选频道（直连空间投稿 gRPC，无 50 页搜索上限）
  final bool isUpSpaceChannel;

  _KeywordWorker({
    required this.channelId,
    required this.rule,
    this.useFilterSyntax = true,
    this.searchFilter = VideoSearchFilterSelection.empty,
    this.sortOrder = ArchiveFilterType.totalrank,
    this.isUpSpaceChannel = false,
  }) {
    searchController = SearchVideoController(
      keyword: isUpSpaceChannel
          ? rule.keyword
          : useFilterSyntax
          ? rule.keyword
          : BiliFilterEngine.stripSyntax(rule.keyword),
      searchType: SearchType.video,
      tag: 'curated_${channelId}_${rule.id}',
    );
    // 选推默认开启标题精确匹配，且始终严格过滤（不启用搜索页的虚化显示模式）
    searchController.titleMatchOnly.value = !isUpSpaceChannel;
    searchController.dimmedMode.value = false;
    _applySearchFilterParams();
    // 恢复上次持久化保存的分页游标；通用搜索若历史游标越界（> 50 页）则归 1 防卡死，UP 主空间不受 50 页限制
    final safePage =
        (rule.currentPage < 1 ||
            (!isUpSpaceChannel && rule.currentPage > maxValidPage))
        ? 1
        : rule.currentPage;
    rule.currentPage = safePage;
    searchController.page = safePage;
  }

  /// 按当前频道筛选与排序配置实时计算发布时间区间并写入内部 [searchController]，
  /// 每次拉取前调用以保证相对时间（最近一天/一周/半年）跨天自动刷新。
  /// 选推始终无感补齐全时段发布时间范围以去除搜索接口算法推荐（不受定制设置搜索开关影响）。
  ({int pubBegin, int pubEnd}) _applySearchFilterParams({DateTime? now}) {
    final rawPubRange = VideoSearchFilterHelper.computePubTimeRange(
      pubTimeType: searchFilter.normalizedPubTimeType,
      customBegin: searchFilter.isCustomPubTime
          ? searchFilter.customBegin
          : null,
      customEnd: searchFilter.isCustomPubTime ? searchFilter.customEnd : null,
      now: now,
    );
    final pubRange = VideoSearchFilterHelper.applyNoAlgoRcmdPubTimeFallback(
      pubBegin: rawPubRange.pubBegin,
      pubEnd: rawPubRange.pubEnd,
      now: now,
    );
    searchController.order = sortOrder == ArchiveFilterType.totalrank
        ? ''
        : sortOrder.name;
    searchController.videoDurationType = searchFilter.effectiveApiDurationType;
    searchController.videoZoneType = searchFilter.zoneType;
    searchController.pubBegin = pubRange.pubBegin;
    searchController.pubEnd = pubRange.pubEnd;
    return pubRange;
  }

  /// 重置页码与缓冲区（规则变更或手动重载时调用）
  void reset() {
    searchController.page = 1;
    searchController.isEnd = false;
    searchController.clearSeenVideoIds();
    rule.currentPage = 1;
    lastErrorMsg = null;
    lastErrorCode = null;
    consecutiveErrors = 0;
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

  /// 识别 B 站搜索/空间接口风控类错误，用于单批立即熔断止损
  static bool isRiskControlError(String? errMsg, {int? code}) {
    if (code == 412 ||
        code == 429 ||
        code == -352 ||
        code == -509 ||
        code == -412) {
      return true;
    }
    if (errMsg == null || errMsg.isEmpty) return false;
    final lower = errMsg.toLowerCase();
    return lower.contains('风控') ||
        lower.contains('412') ||
        lower.contains('429') ||
        lower.contains('-352') ||
        lower.contains('-509') ||
        lower.contains('v_voucher') ||
        lower.contains('校验失败') ||
        lower.contains('过于频繁') ||
        lower.contains('频率') ||
        lower.contains('too many requests');
  }

  static final math.Random _throttleRandom = math.Random();

  /// 向接口补充拉取视频，直到缓冲区有效数量达到 [targetCount]、达到单次最大翻页次数,
  /// 或该词条真正翻到底（接口返回空列表/报错）为止。
  /// 一旦到底即置 [SearchVideoController.isEnd]，此后不再补仓，也不会回绕第 1 页。
  ///
  /// 返回本次补仓实际发起的网络请求次数。
  Future<int> replenish(
    int targetCount, {
    int maxAttempts = 2,
    bool Function()? isCancelled,
    bool Function(BiliFeedVideoItemModel item)? isAlreadySeen,
  }) async {
    int attempts = 0;
    lastErrorMsg = null;
    lastErrorCode = null;

    String feedKey(BiliFeedVideoItemModel item) {
      if (item.bvid != null && item.bvid!.isNotEmpty) return item.bvid!;
      if (item.aid != null && item.aid != 0) return item.aid.toString();
      return '';
    }

    final Set<String> bufferedKeys = {
      for (final item in buffer)
        if (feedKey(item).isNotEmpty) feedKey(item),
    };

    // 单次补仓最多请求 maxAttempts 页，避免极端过滤条件导致无限翻页或触发风控
    while (buffer.length < targetCount && attempts < maxAttempts) {
      if (isCancelled?.call() == true) break;
      if (searchController.isEnd) break;

      if (isUpSpaceChannel && rule.isUpRule) {
        final canProceed = await BiliFeedRequestScheduler.instance
            .waitBeforeNextRequest(
              channelId: channelId,
              domain: BiliFeedRequestDomain.upSpace,
              isCancelled: () => isCancelled?.call() == true,
              random: _throttleRandom,
            );
        if (!canProceed) break;
        attempts++;
        BiliFeedRequestScheduler.instance.recordNetworkRequest(
          channelId: channelId,
          domain: BiliFeedRequestDomain.upSpace,
        );
        final rawPubRange = VideoSearchFilterHelper.computePubTimeRange(
          pubTimeType: searchFilter.normalizedPubTimeType,
          customBegin: searchFilter.isCustomPubTime
              ? searchFilter.customBegin
              : null,
          customEnd: searchFilter.isCustomPubTime
              ? searchFilter.customEnd
              : null,
        );
        final LoadingState<BiliUpSpacePageResult> res;
        try {
          res = await BiliUpSpaceService.fetchSpacePage(
            mid: rule.upMid!,
            pn: searchController.page,
            pubBegin: rawPubRange.pubBegin,
            pubEnd: rawPubRange.pubEnd,
          );
        } finally {
          BiliFeedRequestScheduler.instance.markNetworkRequestCompleted(
            channelId: channelId,
            domain: BiliFeedRequestDomain.upSpace,
          );
        }
        if (isCancelled?.call() == true) break;
        if (res case Success(:final response)) {
          BiliFeedRequestScheduler.instance.markNetworkRequestSucceeded(
            domain: BiliFeedRequestDomain.upSpace,
          );
          consecutiveErrors = 0;
          if (response.rawCount == 0) {
            searchController.isEnd = true;
            break;
          }
          final bool reachedEnd =
              response.reachedPubBeginBoundary ||
              (response.total > 0 &&
                  searchController.page * BiliUpSpaceService.defaultPageSize >=
                      response.total);
          searchController.page++;
          rule.currentPage = searchController.page;
          if (reachedEnd) {
            searchController.isEnd = true;
          }

          final filtered = BiliFilterEngine.filterSearchVideos(
            response.items,
            keyword: rule.keyword,
            enableSyntax: false,
            titleMatchOnly: false,
          );
          final validList = <BiliFeedVideoItemModel>[];
          for (final item in filtered) {
            if (BiliFilterEngine.isClassroomVideo(item)) continue;
            if (BiliFilterEngine.isChargingVideo(item)) continue;
            if (!VideoSearchFilterHelper.matchesDurationFilter(
              durationSeconds: item.duration,
              isLive: item.isLive == true,
              durationType: searchFilter.effectiveApiDurationType,
            )) {
              continue;
            }
            if (!VideoSearchFilterHelper.matchesPubTimeFilter(
              pubdate: item.pubdate,
              pubBegin: rawPubRange.pubBegin,
              pubEnd: rawPubRange.pubEnd,
            )) {
              continue;
            }
            final feedItem = BiliFeedVideoItemModel.fromSearchItem(
              item,
              rule.keyword,
            );
            final key = feedKey(feedItem);
            if (key.isNotEmpty && bufferedKeys.contains(key)) continue;
            if (isAlreadySeen?.call(feedItem) ?? false) continue;
            if (key.isNotEmpty) bufferedKeys.add(key);
            validList.add(feedItem);
          }
          if (validList.isNotEmpty) {
            buffer.addAll(validList);
            if (buffer.length >= targetCount) {
              break;
            }
          }
        } else {
          lastErrorCode = res is Error ? res.code : null;
          lastErrorMsg = res is Error
              ? BiliUpSpaceService.formatErrorMessage(
                  res.errMsg,
                  code: res.code,
                  fallback: '空间投稿请求失败',
                )
              : '空间投稿请求失败';
          if (!isRiskControlError(lastErrorMsg, code: lastErrorCode)) {
            consecutiveErrors++;
          }
          break;
        }
        continue;
      }

      // 达到搜索接口页数上限：该词条到底，不再回绕第 1 页
      if (searchController.page > maxValidPage) {
        searchController.isEnd = true;
        break;
      }
      final canProceed = await BiliFeedRequestScheduler.instance
          .waitBeforeNextRequest(
            channelId: channelId,
            domain: BiliFeedRequestDomain.search,
            isCancelled: () => isCancelled?.call() == true,
            random: _throttleRandom,
          );
      if (!canProceed) break;
      attempts++;

      // 发起单页搜索请求前实时计算并写入发布时间/时长/分区参数（底层调用 SearchHttp.searchByType）
      final pubRange = _applySearchFilterParams();
      BiliFeedRequestScheduler.instance.recordNetworkRequest(
        channelId: channelId,
        domain: BiliFeedRequestDomain.search,
      );
      final LoadingState<SearchVideoData> res;
      try {
        res = await searchController.customGetData();
      } finally {
        BiliFeedRequestScheduler.instance.markNetworkRequestCompleted(
          channelId: channelId,
          domain: BiliFeedRequestDomain.search,
        );
      }
      if (isCancelled?.call() == true) break;
      if (res case Success(:final response)) {
        BiliFeedRequestScheduler.instance.markNetworkRequestSucceeded(
          domain: BiliFeedRequestDomain.search,
        );
        consecutiveErrors = 0;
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
          // 选推专属额外筛选层：剔除课堂/充电视频、执行时长与发布时间客户端兜底，并前置去重
          final validList = <BiliFeedVideoItemModel>[];
          for (final item in filtered) {
            if (BiliFilterEngine.isClassroomVideo(item)) continue;
            if (BiliFilterEngine.isChargingVideo(item)) continue;
            if (!VideoSearchFilterHelper.matchesDurationFilter(
              durationSeconds: item.duration,
              isLive: item.isLive == true,
              durationType: searchFilter.effectiveApiDurationType,
            )) {
              continue;
            }
            if (!VideoSearchFilterHelper.matchesPubTimeFilter(
              pubdate: item.pubdate,
              pubBegin: pubRange.pubBegin,
              pubEnd: pubRange.pubEnd,
            )) {
              continue;
            }
            final feedItem = BiliFeedVideoItemModel.fromSearchItem(
              item,
              rule.keyword,
            );
            final key = feedKey(feedItem);
            if (key.isNotEmpty && bufferedKeys.contains(key)) continue;
            if (isAlreadySeen?.call(feedItem) ?? false) continue;
            if (key.isNotEmpty) bufferedKeys.add(key);
            validList.add(feedItem);
          }
          if (validList.isNotEmpty) {
            buffer.addAll(validList);
            // 缓冲区已满足有效配额要求，立即结束本次补仓
            if (buffer.length >= targetCount) {
              break;
            }
          }
        }
      } else {
        // 请求报错（网络/412/风控等）：保留当前页码供下次重试，不回绕也不标记到底
        lastErrorCode = res is Error ? res.code : null;
        lastErrorMsg = res is Error
            ? BiliUpSpaceService.formatErrorMessage(
                res.errMsg,
                code: res.code,
                fallback: '请求失败',
              )
            : '请求失败';
        if (!isRiskControlError(lastErrorMsg, code: lastErrorCode)) {
          consecutiveErrors++;
        }
        break;
      }
    }
    return attempts;
  }
}

/// 单个 Worker 的内存状态快照（用于胶囊刷新/重拉中途取消时回滚）
class _WorkerSnapshot {
  final int page;
  final bool isEnd;
  final int ruleCurrentPage;
  final List<BiliFeedVideoItemModel> buffer;
  final Set<String> deliveredIds;

  _WorkerSnapshot({
    required this.page,
    required this.isEnd,
    required this.ruleCurrentPage,
    required this.buffer,
    required this.deliveredIds,
  });
}

/// 左下角悬浮胶囊刷新/重拉前的完整内存快照（取消时无损回滚）
class _CapsuleRefreshSnapshot {
  final bool isFullReload;
  final List<BiliFeedVideoItemModel> items;
  final LoadingState<List<BiliFeedVideoItemModel>?> loadingState;
  final int? lastRefreshAt;
  final Set<String> globalSeenIds;
  final bool hasMore;
  final int remainderOffset;
  final int emptyBatchCount;
  final String? lastEmptyErrorMsg;
  final Map<String, _WorkerSnapshot> workerStates;

  _CapsuleRefreshSnapshot({
    required this.isFullReload,
    required this.items,
    required this.loadingState,
    required this.lastRefreshAt,
    required this.globalSeenIds,
    required this.hasMore,
    required this.remainderOffset,
    required this.emptyBatchCount,
    required this.lastEmptyErrorMsg,
    required this.workerStates,
  });
}

/// 选推信息流主控制器（挂载于首页「选推」Tab）
/// 负责管理多词条 Worker 池、均分配额拉取、跨词条全局去重、列表缓存与刷新状态。
class BiliFeedController extends GetxController
    with ScrollOrRefreshMixin, RefreshImplMixin {
  /// 所属选推频道 ID（默认 `'default'`，用于多频道数据与缓存隔离）
  final String channelId;

  /// 是否将空频道的首次网络拉取延迟至页面确认处于当前激活 Tab 后再触发
  /// （用于快速划过多个新选推 Tab 时防抖，避免后台并发排队触发风控）
  final bool deferInitialLoadUntilActive;

  BiliFeedController({
    this.channelId = BiliFeedStorage.defaultChannelId,
    this.deferInitialLoadUntilActive = false,
  });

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

  /// 向全局去重集合写入 ID，超过上限时淘汰最早的 300 条以控制内存
  void _addSeenId(String idKey) {
    if (idKey.isEmpty) return;
    final limit = math.max(1500, maxInMemoryItems);
    if (_globalSeenIds.length >= limit) {
      _globalSeenIds.removeAll(_globalSeenIds.take(300).toList());
    }
    _globalSeenIds.add(idKey);
  }

  /// 当前启用规则与频道筛选配置的指纹，用于快速检测规则/语法/三项筛选是否发生变化
  String _rulesFingerprint = '';

  /// 当前频道级配置指纹（语法开关 + 三项筛选），变更时需全量重载而非增量同步
  String _channelConfigFingerprint = '';

  /// 上次下拉刷新插入的新视频数量，用于在列表中渲染「上次看到这里 / 点击刷新」分隔卡片
  int? lastRefreshAt;

  /// 并发互斥锁，防止同时触发多个刷新/加载请求
  bool _isLoading = false;
  bool get isLoading => _isLoading;

  /// 当前在途请求是否属于非胶囊触发的触底加载/首屏拉取（切离 Tab 时可安全中止让路）
  bool _isLoadingMore = false;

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

  /// 当前频道是否存在至少 1 条启用中的选推规则（供 UI 区分「未配置规则」与「拉取结果为空」）
  final RxBool hasEnabledRules = false.obs;

  /// 是否正在加载/深扫更多内容（供底部 footer 展示加载中状态）
  final RxBool loadingRx = false.obs;

  /// 是否正在执行由左下角悬浮胶囊触发的刷新/重拉请求（驱动胶囊刷新图标旋转）
  final RxBool isCapsuleRefreshing = false.obs;

  /// 胶囊刷新/重拉前拍摄的状态快照，用于中途取消时无损回滚
  _CapsuleRefreshSnapshot? _capsuleSnapshot;

  /// 仅供单元测试注入批次拉取任务（仍经由 [BiliFeedRequestScheduler] 调度）
  @visibleForTesting
  Future<List<BiliFeedVideoItemModel>> Function({
    required BiliFeedRequestType requestType,
    required int epoch,
    required bool Function() isCancelled,
  })?
  debugFetchBatch;

  /// 仅供单元测试拦截 Toast 提示
  @visibleForTesting
  void Function(String message)? debugShowToast;

  /// 仅供单元测试验证风控错误码与文案识别逻辑
  @visibleForTesting
  static bool debugIsRiskControlError(String? errMsg, {int? code}) =>
      _KeywordWorker.isRiskControlError(errMsg, code: code);

  /// 仅供单元测试读取当前全局去重 ID 集合，校验取消回滚不脏写
  @visibleForTesting
  Set<String> get debugGlobalSeenIds => _globalSeenIds;

  /// 仅供单元测试读取当前所有 Worker 的搜索筛选与排序参数状态
  @visibleForTesting
  List<
    ({
      String ruleId,
      ArchiveFilterType sortOrder,
      String order,
      VideoDurationType? durationType,
      VideoZoneType? zoneType,
      int? pubBegin,
      int? pubEnd,
    })
  >
  get debugWorkerFilterParams => _workers
      .map(
        (w) => (
          ruleId: w.rule.id,
          sortOrder: w.sortOrder,
          order: w.searchController.order,
          durationType: w.searchController.videoDurationType,
          zoneType: w.searchController.videoZoneType,
          pubBegin: w.searchController.pubBegin,
          pubEnd: w.searchController.pubEnd,
        ),
      )
      .toList();

  /// 是否仅展示精选品级视频（持久化至当前频道配置，切换即时生效）
  final RxBool onlyCuratedQuality = false.obs;

  /// 本地最低时长筛选（单位：分钟，`null` 表示不限；存量列表即时显示/隐藏，不触发重新请求）
  final RxnInt minDurationMinutes = RxnInt();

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
    hasEnabledRules.value = _workers.isNotEmpty;
    _refreshHasMore();
  }

  /// 计算启用规则与频道配置（频道类型 + 筛选语法开关 + 内容筛选 + 排序方式）的组合指纹字符串
  String _calcRulesFingerprint(
    List<BiliFeedRule> rules, {
    required bool isUpSpaceChannel,
    required bool useFilterSyntax,
    required String searchFilterFingerprint,
    required ArchiveFilterType sortOrder,
  }) {
    final rulesPart = rules
        .map(
          (r) =>
              '${r.id}:${r.keyword}:${r.upMid ?? ''}:${r.enabled}:${r.order}',
        )
        .join(';');
    final configPart = _calcChannelConfigFingerprint(
      isUpSpaceChannel: isUpSpaceChannel,
      useFilterSyntax: useFilterSyntax,
      searchFilterFingerprint: searchFilterFingerprint,
      sortOrder: sortOrder,
    );
    return '$configPart|$rulesPart';
  }

  String _calcChannelConfigFingerprint({
    required bool isUpSpaceChannel,
    required bool useFilterSyntax,
    required String searchFilterFingerprint,
    required ArchiveFilterType sortOrder,
  }) => isUpSpaceChannel
      ? 'type:upSpace|filter:$searchFilterFingerprint'
      : 'syntax:$useFilterSyntax|filter:$searchFilterFingerprint|sort:${sortOrder.name}';

  bool _isValidCachedItem(BiliFeedVideoItemModel item) {
    if (BiliVideoBlacklistService.isBlacklisted(item.bvid)) {
      return false;
    }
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
  }

  Map<String, List<BiliFeedVideoItemModel>> _collectWorkerBuffers() => {
    for (final w in _workers)
      if (w.buffer.isNotEmpty)
        w.rule.id: List<BiliFeedVideoItemModel>.from(w.buffer),
  };

  /// 统一持久化本频道的完整已加载列表与各规则未展示库存 buffer
  void _persistFeedCache({bool saveHiveTop100 = true}) {
    if (saveHiveTop100) {
      BiliFeedStorage.saveLastFeedItems(
        items,
        channelId: channelId,
        configFingerprint: _channelConfigFingerprint,
      );
    }
    BiliFeedCacheStore.instance.scheduleSave(
      channelId: channelId,
      items: items,
      buffers: _collectWorkerBuffers(),
      maxItems: maxInMemoryItems,
      configFingerprint: _channelConfigFingerprint,
    );
  }

  /// 仅供单元测试读取各规则当前内存库存数量
  @visibleForTesting
  Map<String, int> get debugWorkerBufferCounts => {
    for (final w in _workers) w.rule.id: w.buffer.length,
  };

  /// 仅供单元测试等待当前频道异步磁盘缓存加载完成
  @visibleForTesting
  Future<void> get debugDiskHydrationFuture =>
      _diskHydrationFuture ?? Future<void>.value();

  Future<void>? _diskHydrationFuture;
  bool _diskHydrationCompleted = false;

  Future<void> _awaitPendingDiskHydration() async {
    if (_diskHydrationCompleted) return;
    final pending = _diskHydrationFuture;
    if (pending != null) {
      await pending;
    }
  }

  void _registerLoadedItems(Iterable<BiliFeedVideoItemModel> loaded) {
    for (final item in loaded) {
      final key = _getItemFeedKey(item);
      if (key.isEmpty) continue;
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

  void _applyDiskBuffers(Map<String, List<BiliFeedVideoItemModel>> buffers) {
    if (buffers.isEmpty) return;
    for (final w in _workers) {
      final saved = buffers[w.rule.id];
      if (saved == null || saved.isEmpty) continue;
      final existingKeys = {
        for (final item in w.buffer)
          if (_getItemFeedKey(item).isNotEmpty) _getItemFeedKey(item),
      };
      for (final item in saved) {
        if (!_isValidCachedItem(item)) continue;
        final key = _getItemFeedKey(item);
        if (key.isNotEmpty &&
            (_globalSeenIds.contains(key) || existingKeys.contains(key))) {
          continue;
        }
        if (key.isNotEmpty) existingKeys.add(key);
        w.buffer.add(item);
      }
    }
    hasEnabledRules.value = _workers.isNotEmpty;
    _refreshHasMore();
  }

  Future<void> _hydrateFromDiskCache({
    required int initEpoch,
    required bool hadHiveCache,
  }) async {
    bool shouldAutoLoadMore = false;
    try {
      final payload = await BiliFeedCacheStore.instance.load(channelId);
      if (isClosed || initEpoch != _requestEpoch) return;

      if (payload != null && !payload.isEmpty) {
        final isDiskStale = BiliFeedStorage.isCacheFingerprintStale(
          savedFingerprint: payload.configFingerprint,
          expectedFingerprint: _channelConfigFingerprint,
        );
        if (isDiskStale) {
          // 磁盘缓存与当前频道配置（排序/筛选/语法）不匹配：丢弃旧列表与旧 buffer，防止脏读
          await BiliFeedCacheStore.instance.delete(channelId);
          if (isClosed || initEpoch != _requestEpoch) return;
          if (!hadHiveCache && items.isEmpty) {
            for (final w in _workers) {
              w.reset();
            }
            await BiliFeedStorage.resetRulePages(channelId: channelId);
            if (isClosed || initEpoch != _requestEpoch) return;
            if (!_isLoading && !deferInitialLoadUntilActive) {
              shouldAutoLoadMore = true;
            }
          }
          return;
        }

        final validItems = payload.items.where(_isValidCachedItem).toList();
        if (validItems.isNotEmpty && !_isLoading) {
          final existingKeys = items
              .map(_getItemFeedKey)
              .where((k) => k.isNotEmpty)
              .toSet();
          final extraItems = <BiliFeedVideoItemModel>[];
          for (final item in validItems) {
            final key = _getItemFeedKey(item);
            if (key.isNotEmpty && existingKeys.contains(key)) continue;
            if (key.isNotEmpty) existingKeys.add(key);
            extraItems.add(item);
          }
          if (extraItems.isNotEmpty) {
            final remaining = maxInMemoryItems - items.length;
            if (remaining > 0) {
              final toAdd = extraItems.length > remaining
                  ? extraItems.sublist(0, remaining)
                  : extraItems;
              items.addAll(toAdd);
              _registerLoadedItems(toAdd);
              loadingState.value = Success(
                List<BiliFeedVideoItemModel>.from(items),
              );
            }
          }
        }
        if (!_isLoading && initEpoch == _requestEpoch) {
          _applyDiskBuffers(payload.buffers);
        }
        if (items.isNotEmpty) {
          return;
        }
      }

      if (!hadHiveCache &&
          items.isEmpty &&
          !_isLoading &&
          !deferInitialLoadUntilActive) {
        shouldAutoLoadMore = true;
      }
    } finally {
      _diskHydrationCompleted = true;
    }

    if (shouldAutoLoadMore &&
        !isClosed &&
        initEpoch == _requestEpoch &&
        items.isEmpty &&
        !_isLoading) {
      unawaited(onLoadMore());
    }
  }

  /// 当前 Tab 确认停留激活后，若仍为空频道且未加载则触发首屏拉取
  Future<void> triggerInitialLoadIfNeeded() async {
    final pendingHydration = _diskHydrationFuture;
    if (pendingHydration != null) {
      await pendingHydration;
    }
    if (isClosed || _isLoading || items.isNotEmpty) return;
    if (_workers.isEmpty) {
      _reloadWorkers();
    }
    if (_workers.isEmpty) return;
    await onLoadMore();
  }

  /// 用户快速切走尚未拉出数据的空频道时，取消其排队任务避免白耗搜索风控配额
  void cancelPendingIfEmpty() {
    if (isClosed || items.isNotEmpty || isCapsuleRefreshing.value) return;
    if (!_isLoading) {
      BiliFeedRequestScheduler.instance.cancelChannel(channelId);
      return;
    }
    _requestEpoch++;
    BiliFeedRequestScheduler.instance.cancelChannel(channelId);
    _isLoading = false;
    _isLoadingMore = false;
    loadingRx.value = false;
    if (items.isEmpty && loadingState.value is! Error) {
      loadingState.value = LoadingState.loading();
    }
  }

  /// 用户切离当前选推 Tab 时，中止非胶囊触发的后台加载/触底补仓任务，
  /// 立即释放全局单并发调度槽给新切入的频道（已拉回的规则库存保留在 worker.buffer 中，零浪费）。
  void cancelPendingOnTabInactive() {
    if (isClosed || isCapsuleRefreshing.value) return;
    if (_isLoading && _isLoadingMore) {
      _requestEpoch++;
      BiliFeedRequestScheduler.instance.cancelChannel(channelId);
      _isLoading = false;
      _isLoadingMore = false;
      loadingRx.value = false;
      if (items.isEmpty && loadingState.value is! Error) {
        loadingState.value = LoadingState.loading();
      }
      return;
    }
    if (!_isLoading) {
      BiliFeedRequestScheduler.instance.cancelChannel(channelId);
    }
  }

  @override
  void onInit() {
    super.onInit();
    final ch = BiliFeedStorage.getChannel(channelId);
    onlyCuratedQuality.value = ch?.curatedOnlyEnabled ?? false;
    minDurationMinutes.value = ch?.resolvedMinDurationMinutes;
    _reloadWorkers();

    // 校验 Hive 首屏缓存与当前频道配置指纹是否一致：
    // 若因强杀/全频道导入/WebDAV 恢复导致配置已变更，直接清理旧缓存与旧页码，避免脏读旧排序数据
    final isHiveStale = BiliFeedStorage.isLastFeedCacheStale(
      channelId: channelId,
      expectedConfigFingerprint: _channelConfigFingerprint,
    );
    // 无任何启用规则时直接落入空态，避免 hasMore=false 拦截 onLoadMore() 导致永久卡在骨架屏
    if (_workers.isEmpty) {
      if (isHiveStale) {
        unawaited(BiliFeedStorage.clearLastFeedItems(channelId: channelId));
        unawaited(BiliFeedStorage.resetRulePages(channelId: channelId));
      }
      loadingState.value = const Success(<BiliFeedVideoItemModel>[]);
      _diskHydrationCompleted = true;
      _diskHydrationFuture = Future<void>.value();
      return;
    }
    if (isHiveStale) {
      for (final w in _workers) {
        w.reset();
      }
      final initEpoch = _requestEpoch;
      _diskHydrationFuture = () async {
        try {
          await BiliFeedStorage.clearLastFeedItems(channelId: channelId);
          await BiliFeedStorage.resetRulePages(channelId: channelId);
        } finally {
          _diskHydrationCompleted = true;
        }
        if (!isClosed &&
            initEpoch == _requestEpoch &&
            !deferInitialLoadUntilActive &&
            !_isLoading) {
          await onLoadMore();
        }
      }();
      return;
    }

    // 优先同步读取 Hive 前 100 条实现第 0 帧冷启动秒开；随后异步水合独立文件中的完整列表与库存 buffer
    final cached = BiliFeedStorage.getLastFeedItems(
      channelId: channelId,
      expectedConfigFingerprint: _channelConfigFingerprint,
    );
    final validCached = cached.where(_isValidCachedItem).toList();
    if (validCached.isNotEmpty) {
      items.addAll(validCached);
      _registerLoadedItems(validCached);
      loadingState.value = Success(List<BiliFeedVideoItemModel>.from(items));
    }
    _diskHydrationFuture = _hydrateFromDiskCache(
      initEpoch: _requestEpoch,
      hadHiveCache: validCached.isNotEmpty,
    );
  }

  @override
  void onClose() {
    _requestEpoch++;
    BiliFeedRequestScheduler.instance.cancelChannel(channelId);
    unawaited(BiliFeedCacheStore.instance.flushChannel(channelId));
    isCapsuleRefreshing.value = false;
    _capsuleSnapshot = null;
    _disposeWorkers();
    scrollController.dispose();
    super.onClose();
  }

  void _showToast(String message) {
    final hook = debugShowToast;
    if (hook != null) {
      hook(message);
    } else {
      SmartDialog.showToast(message);
    }
  }

  _CapsuleRefreshSnapshot _captureCapsuleSnapshot({
    required bool isFullReload,
  }) {
    return _CapsuleRefreshSnapshot(
      isFullReload: isFullReload,
      items: List<BiliFeedVideoItemModel>.from(items),
      loadingState: loadingState.value,
      lastRefreshAt: lastRefreshAt,
      globalSeenIds: Set<String>.from(_globalSeenIds),
      hasMore: hasMore.value,
      remainderOffset: _remainderOffset,
      emptyBatchCount: _emptyBatchCount,
      lastEmptyErrorMsg: _lastEmptyErrorMsg,
      workerStates: {
        for (final w in _workers)
          w.rule.id: _WorkerSnapshot(
            page: w.searchController.page,
            isEnd: w.searchController.isEnd,
            ruleCurrentPage: w.rule.currentPage,
            buffer: List<BiliFeedVideoItemModel>.from(w.buffer),
            deliveredIds: Set<String>.from(w.deliveredIds),
          ),
      },
    );
  }

  void _restoreCapsuleSnapshot(_CapsuleRefreshSnapshot snapshot) {
    _remainderOffset = snapshot.remainderOffset;
    _emptyBatchCount = snapshot.emptyBatchCount;
    _lastEmptyErrorMsg = snapshot.lastEmptyErrorMsg;
    hasMore.value = snapshot.hasMore;
    _globalSeenIds
      ..clear()
      ..addAll(snapshot.globalSeenIds);

    for (final w in _workers) {
      final ws = snapshot.workerStates[w.rule.id];
      if (ws != null) {
        w.searchController.page = ws.page;
        w.searchController.isEnd = ws.isEnd;
        w.searchController.clearSeenVideoIds();
        w.rule.currentPage = ws.ruleCurrentPage;
        w.buffer
          ..clear()
          ..addAll(ws.buffer);
        w.deliveredIds
          ..clear()
          ..addAll(ws.deliveredIds);
        w
          ..lastErrorMsg = null
          ..lastErrorCode = null;
      }
    }

    if (snapshot.isFullReload) {
      items
        ..clear()
        ..addAll(snapshot.items);
      lastRefreshAt = snapshot.lastRefreshAt;
      // 极端情况：若重拉前本身处于骨架屏加载态，取消时兜底为空 Success 避免卡死骨架屏
      loadingState.value = snapshot.loadingState is Loading
          ? const Success(<BiliFeedVideoItemModel>[])
          : snapshot.loadingState;
    }
  }

  /// 抢占并取消当前在途的非胶囊请求（使后续高优胶囊操作可立即接管）
  void _preemptInFlightRequest() {
    _requestEpoch++;
    BiliFeedRequestScheduler.instance.cancelChannel(channelId);
    _isLoading = false;
    _isLoadingMore = false;
    loadingRx.value = false;
    isCapsuleRefreshing.value = false;
    _capsuleSnapshot = null;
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

  /// 根据本地最新启用的规则列表与频道筛选/排序配置重建所有 Worker
  void _reloadWorkers() {
    final channel = BiliFeedStorage.getChannel(channelId);
    onlyCuratedQuality.value = channel?.curatedOnlyEnabled ?? false;
    minDurationMinutes.value = channel?.resolvedMinDurationMinutes;
    final isUpSpaceChannel = channel?.isUpSpaceChannel ?? false;
    final rules = BiliFeedStorage.getRules(channelId: channelId)
        .where((r) => r.enabled && (!isUpSpaceChannel || r.isUpRule))
        .toList();
    final useFilterSyntax = channel?.filterSyntaxEnabled ?? true;
    final searchFilter =
        channel?.searchFilterSelection ?? VideoSearchFilterSelection.empty;
    final filterFp = channel?.searchFilterFingerprint ?? '';
    final sortOrder =
        channel?.resolvedSortOrder ?? ArchiveFilterType.totalrank;
    _channelConfigFingerprint = _calcChannelConfigFingerprint(
      isUpSpaceChannel: isUpSpaceChannel,
      useFilterSyntax: useFilterSyntax,
      searchFilterFingerprint: filterFp,
      sortOrder: sortOrder,
    );
    _rulesFingerprint = _calcRulesFingerprint(
      rules,
      isUpSpaceChannel: isUpSpaceChannel,
      useFilterSyntax: useFilterSyntax,
      searchFilterFingerprint: filterFp,
      sortOrder: sortOrder,
    );
    _disposeWorkers();
    for (final rule in rules) {
      _workers.add(
        _KeywordWorker(
          channelId: channelId,
          rule: rule,
          useFilterSyntax: useFilterSyntax,
          searchFilter: searchFilter,
          sortOrder: sortOrder,
          isUpSpaceChannel: isUpSpaceChannel,
        ),
      );
    }
    // 重建后将轮转起点对齐到当前页码最浅的规则，防止重启/回收后前几条规则反复领先导致进度失衡
    if (_workers.isNotEmpty) {
      int minIdx = 0;
      int minPage = _workers.first.rule.currentPage;
      for (int i = 1; i < _workers.length; i++) {
        final p = _workers[i].rule.currentPage;
        if (p < minPage) {
          minPage = p;
          minIdx = i;
        }
      }
      _remainderOffset = minIdx;
    } else {
      _remainderOffset = 0;
    }
    hasEnabledRules.value = _workers.isNotEmpty;
    _refreshHasMore();
  }

  BiliFeedRequestDomain get _requestDomain =>
      (BiliFeedStorage.getChannel(channelId)?.isUpSpaceChannel ?? false)
      ? BiliFeedRequestDomain.upSpace
      : BiliFeedRequestDomain.search;

  bool _matchesCurrentLocalDisplayFilter(BiliFeedVideoItemModel item) {
    if (onlyCuratedQuality.value &&
        Pref.qualityBadgeEnabled &&
        !isCuratedItem(item)) {
      return false;
    }
    final int? activeMinDuration =
        VideoSearchFilterHelper.normalizeMinDurationMinutes(
          minDurationMinutes.value,
        );
    if (activeMinDuration != null &&
        !VideoSearchFilterHelper.matchesDurationFilter(
          durationSeconds: item.duration,
          isLive: false,
          minDurationMinutes: activeMinDuration,
        )) {
      return false;
    }
    return true;
  }

  /// 调度多词条 Worker 拉取并组装一批新视频（单批上限 15 条）
  /// 统一经由 [BiliFeedRequestScheduler] 串行调度，避免多频道并发触发风控。
  Future<List<BiliFeedVideoItemModel>?> _fetchBatch({
    required BiliFeedRequestType requestType,
    required int epoch,
    int? maxNetworkBudget,
    void Function(int used)? onNetworkRequestsUsed,
  }) {
    return BiliFeedRequestScheduler.instance
        .schedule<List<BiliFeedVideoItemModel>?>(
          channelId: channelId,
          channelOrder: _resolveChannelOrder(),
          type: requestType,
          domain: _requestDomain,
          task: (isCancelled) {
            bool checkCancelled() =>
                isCancelled() || epoch != _requestEpoch || isClosed;
            final override = debugFetchBatch;
            if (override != null) {
              return override(
                requestType: requestType,
                epoch: epoch,
                isCancelled: checkCancelled,
              );
            }
            return _executeFetchBatch(
              isCancelled: checkCancelled,
              maxNetworkBudget: maxNetworkBudget,
              onNetworkRequestsUsed: onNetworkRequestsUsed,
            );
          },
        );
  }

  /// 实际执行单频道批次拉取
  /// 流程：检测规则指纹 -> 串行补仓 -> 均分配额抽取 -> 余数按存量降序补位 -> 落盘页码 -> 按频道排序方式整理批次
  Future<List<BiliFeedVideoItemModel>?> _executeFetchBatch({
    required bool Function() isCancelled,
    int? maxNetworkBudget,
    void Function(int used)? onNetworkRequestsUsed,
  }) async {
    if (isCancelled()) return null;

    // 1. 每次拉取前比对规则与频道筛选/排序指纹
    final currentChannel = BiliFeedStorage.getChannel(channelId);
    final currentIsUpSpace = currentChannel?.isUpSpaceChannel ?? false;
    final currentRules = BiliFeedStorage.getRules(channelId: channelId)
        .where((r) => r.enabled && (!currentIsUpSpace || r.isUpRule))
        .toList();
    final currentUseSyntax = currentChannel?.filterSyntaxEnabled ?? true;
    final currentFilterFp = currentChannel?.searchFilterFingerprint ?? '';
    final currentSortOrder =
        currentChannel?.resolvedSortOrder ?? ArchiveFilterType.totalrank;
    final newChannelConfigFp = _calcChannelConfigFingerprint(
      isUpSpaceChannel: currentIsUpSpace,
      useFilterSyntax: currentUseSyntax,
      searchFilterFingerprint: currentFilterFp,
      sortOrder: currentSortOrder,
    );
    if (newChannelConfigFp != _channelConfigFingerprint) {
      // 频道级配置（排序/筛选/语法）已在外部变更：禁止把新排序/新筛选结果静默混入旧列表，
      // 标记需重载并中止本批，交由退出设置页或下次激活时统一清缓存并重拉。
      needReload = true;
      return null;
    }

    final newFingerprint = _calcRulesFingerprint(
      currentRules,
      isUpSpaceChannel: currentIsUpSpace,
      useFilterSyntax: currentUseSyntax,
      searchFilterFingerprint: currentFilterFp,
      sortOrder: currentSortOrder,
    );
    if (newFingerprint != _rulesFingerprint) {
      _reloadWorkers();
    }

    // 所有规则均被禁用时直接返回空批次
    if (_workers.isEmpty) {
      hasEnabledRules.value = false;
      hasMore.value = false;
      return [];
    }

    // 清空上一批遗留的接口错误，保证本批的错误判断只反映本次请求
    for (final w in _workers) {
      w
        ..lastErrorMsg = null
        ..lastErrorCode = null;
    }

    // 2. 计算单批配额：每批最多 15 条，且单批最多轮转激活 5 条规则，
    //    避免频道内规则过多（如 10~30 条）时单批连续轰炸搜索接口触发风控
    const int maxTotal = 15;
    const int maxActiveRulesPerBatch = 5;
    const int initialScreenVisibleTarget = 8;
    final BiliFeedRequestDomain activeDomain = currentIsUpSpace
        ? BiliFeedRequestDomain.upSpace
        : BiliFeedRequestDomain.search;
    final int maxNetworkRequestsPerBatch = maxNetworkBudget != null
        ? math.max(0, math.min(_maxNetworkRequestsPerBatch, maxNetworkBudget))
        : _maxNetworkRequestsPerBatch;
    // 关键词频道首屏轻量拉取：每条规则最多请求 1 页，并按近期同域请求压力自适应收敛首屏规则数，
    // 且首条规则若已凑够一屏可见卡片（>=8 条）直接提前出图，兼顾秒开与低请求量。
    final bool isKeywordInitialLoad = items.isEmpty && !currentIsUpSpace;
    final int perRuleMaxAttempts = isKeywordInitialLoad ? 1 : 2;
    final workersSnapshot = List<_KeywordWorker>.from(_workers);
    final int n = workersSnapshot.length;
    final int effectiveMaxActiveRules;
    if (isKeywordInitialLoad && n > 1) {
      final recentReqs = BiliFeedRequestScheduler.instance
          .recentRequestCountFor(activeDomain);
      effectiveMaxActiveRules = recentReqs > 18 ? 1 : 2;
    } else {
      effectiveMaxActiveRules = maxActiveRulesPerBatch;
    }
    final quotaPlan = allocateFeedQuotas(
      n: n,
      maxTotal: maxTotal,
      remainderOffset: _remainderOffset,
      maxActiveRules: effectiveMaxActiveRules,
      rulePages: [for (final w in workersSnapshot) w.rule.currentPage],
      ruleExhausted: [
        for (final w in workersSnapshot)
          w.buffer.isEmpty && w.searchController.isEnd,
      ],
      ruleErrorStreaks: [
        for (final w in workersSnapshot) w.consecutiveErrors,
      ],
    );
    final List<int> quotas = quotaPlan.quotas;
    _remainderOffset = quotaPlan.nextOffset;

    final List<BiliFeedVideoItemModel> batch = [];
    final Set<String> batchIds = {};
    final List<
      ({_KeywordWorker worker, BiliFeedVideoItemModel item, String idKey})
    >
    staged = [];
    int networkRequestsUsed = 0;
    bool riskControlTripped = false;

    bool isSeenInGlobal(BiliFeedVideoItemModel item) {
      final key = _getItemFeedKey(item);
      return key.isNotEmpty && _globalSeenIds.contains(key);
    }

    // 3. 串行遍历本轮分配到配额的 Worker 补仓（受单批请求预算与风控熔断保护）
    final Set<String> initialVisibleKeys = {};
    int initialVisibleFallbackCount = 0;
    for (int i = 0; i < n; i++) {
      if (isCancelled()) {
        onNetworkRequestsUsed?.call(networkRequestsUsed);
        return [];
      }
      if (riskControlTripped ||
          networkRequestsUsed >= maxNetworkRequestsPerBatch) {
        break;
      }
      final target = quotas[i];
      if (target <= 0) continue;
      final worker = workersSnapshot[i];
      if (worker.buffer.isNotEmpty) {
        worker.buffer.removeWhere(isSeenInGlobal);
      }
      if (worker.buffer.length < target) {
        final remainingBudget =
            maxNetworkRequestsPerBatch - networkRequestsUsed;
        final used = await worker.replenish(
          target,
          maxAttempts: math.min(perRuleMaxAttempts, remainingBudget),
          isCancelled: isCancelled,
          isAlreadySeen: isSeenInGlobal,
        );
        networkRequestsUsed += used;
        if (isCancelled()) {
          onNetworkRequestsUsed?.call(networkRequestsUsed);
          return [];
        }
        if (_KeywordWorker.isRiskControlError(
          worker.lastErrorMsg,
          code: worker.lastErrorCode,
        )) {
          riskControlTripped = true;
          BiliFeedRequestScheduler.instance.tripRiskControlCooldown(
            domain: activeDomain,
          );
          break;
        }
      }
      // 首屏够屏即出：关键词频道首次拉取时，只要已补仓的可见有效视频足以填满第一屏，
      // 立即结束本轮多余规则补仓，减少一次网络请求并直接把首屏渲染时间减半。
      if (isKeywordInitialLoad) {
        for (final item in worker.buffer) {
          if (isSeenInGlobal(item) || !_matchesCurrentLocalDisplayFilter(item)) {
            continue;
          }
          final key = _getItemFeedKey(item);
          if (key.isNotEmpty) {
            initialVisibleKeys.add(key);
          } else {
            initialVisibleFallbackCount++;
          }
        }
        if (initialVisibleKeys.length + initialVisibleFallbackCount >=
            initialScreenVisibleTarget) {
          break;
        }
      }
    }

    if (isCancelled()) {
      onNetworkRequestsUsed?.call(networkRequestsUsed);
      return [];
    }

    void restoreStagedToBuffers() {
      if (staged.isEmpty) return;
      for (int i = staged.length - 1; i >= 0; i--) {
        final entry = staged[i];
        entry.worker.buffer.insert(0, entry.item);
      }
      staged.clear();
      batch.clear();
    }

    // 从指定 Worker 缓冲区暂存抽取一条视频（待整批落定后再统一提交至全局去重集，
    // 防止 Step 5b 切走取消或异常导致已抽视频永久丢失并脏写 _globalSeenIds）
    bool tryTakeOne(_KeywordWorker worker) {
      while (worker.buffer.isNotEmpty) {
        final item = worker.buffer.removeAt(0);
        final idKey = _getItemFeedKey(item);

        if (idKey.isNotEmpty) {
          if (batchIds.contains(idKey)) {
            continue;
          }
          if (_globalSeenIds.contains(idKey)) {
            continue;
          }
          batchIds.add(idKey);
        }
        staged.add((worker: worker, item: item, idKey: idKey));
        batch.add(item);
        return true;
      }
      return false;
    }

    try {
      // 4. 第一阶段抽取：按各 Worker 配额抽取
      for (int i = 0; i < n; i++) {
        final quota = quotas[i];
        if (quota <= 0) continue;
        final worker = workersSnapshot[i];
        int count = 0;
        while (count < quota && tryTakeOne(worker)) {
          count++;
        }
      }

      // 5a. 第二阶段补位（Round-Robin 轮询现有缓冲区，避免单条大库存规则霸屏）
      int remainingSlots = maxTotal - batch.length;
      if (remainingSlots > 0) {
        final sortedWorkers = List<_KeywordWorker>.from(workersSnapshot)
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

      // 5b. 二次按需补仓：仅在未触发风控且单批网络预算仍有富余时，
      //     从 _remainderOffset 起在未报错且未枯竭的 Worker 间轮转补拉并 Round-Robin 分摊剩余名额，
      //     避免单个 Worker 垄断整批剩余空位，同时使用快照防止跨 await 修改 _workers 触发并发修改异常。
      //     关键词频道首屏若已产出至少 6 条视频则直接返回，不再额外翻页补仓以防风控并加快首屏出图。
      final bool allowSecondaryRefill =
          !isKeywordInitialLoad || batch.length < 6;
      if (allowSecondaryRefill &&
          remainingSlots > 0 &&
          !riskControlTripped &&
          networkRequestsUsed < maxNetworkRequestsPerBatch) {
        bool isSeenOrInBatch(BiliFeedVideoItemModel item) {
          final key = _getItemFeedKey(item);
          return key.isNotEmpty &&
              (batchIds.contains(key) || _globalSeenIds.contains(key));
        }

        final int startOffset = n > 0 ? (_remainderOffset % n) : 0;
        final orderedWorkers = <_KeywordWorker>[
          for (int offset = 0; offset < n; offset++)
            workersSnapshot[(startOffset + offset) % n],
        ];

        int refillRounds = 0;
        while (remainingSlots > 0 &&
            !isCancelled() &&
            !riskControlTripped &&
            networkRequestsUsed < maxNetworkRequestsPerBatch &&
            refillRounds < 2) {
          refillRounds++;
          final eligible = orderedWorkers
              .where((w) => w.lastErrorMsg == null && !w.searchController.isEnd)
              .toList();
          if (eligible.isEmpty) break;

          final int activeRefillCount = math.min(
            eligible.length,
            math.min(maxActiveRulesPerBatch, remainingSlots),
          );
          final int perWorkerTarget = math.max(
            1,
            (remainingSlots + activeRefillCount - 1) ~/ activeRefillCount,
          );
          final int maxAttemptsPerWorker = eligible.length == 1 ? 2 : 1;

          int fetchedThisRound = 0;
          for (final worker in eligible) {
            if (remainingSlots <= 0 ||
                isCancelled() ||
                riskControlTripped ||
                networkRequestsUsed >= maxNetworkRequestsPerBatch) {
              break;
            }
            if (fetchedThisRound >= activeRefillCount) break;
            if (worker.buffer.length >= perWorkerTarget) {
              fetchedThisRound++;
              continue;
            }
            final remainingBudget =
                maxNetworkRequestsPerBatch - networkRequestsUsed;
            final used = await worker.replenish(
              perWorkerTarget,
              maxAttempts: math.min(maxAttemptsPerWorker, remainingBudget),
              isCancelled: isCancelled,
              isAlreadySeen: isSeenOrInBatch,
            );
            networkRequestsUsed += used;
            if (isCancelled()) {
              restoreStagedToBuffers();
              return [];
            }
            if (_KeywordWorker.isRiskControlError(
              worker.lastErrorMsg,
              code: worker.lastErrorCode,
            )) {
              riskControlTripped = true;
              BiliFeedRequestScheduler.instance.tripRiskControlCooldown(
                domain: activeDomain,
              );
              break;
            }
            if (worker.buffer.isNotEmpty) {
              fetchedThisRound++;
            }
          }

          if (isCancelled()) {
            restoreStagedToBuffers();
            return [];
          }

          bool progressed = true;
          while (remainingSlots > 0 && progressed) {
            progressed = false;
            for (final worker in orderedWorkers) {
              if (remainingSlots <= 0) break;
              if (tryTakeOne(worker)) {
                remainingSlots--;
                progressed = true;
              }
            }
          }
        }
      }

      if (isCancelled()) {
        restoreStagedToBuffers();
        return [];
      }

      // 6. 批量落盘所有词条的最新分页游标，单次拉取仅触发 1 次 Hive 写入
      onNetworkRequestsUsed?.call(networkRequestsUsed);
      final Map<String, int> pagesToUpdate = {};
      for (final worker in _workers) {
        pagesToUpdate[worker.rule.id] = worker.rule.currentPage;
      }
      await BiliFeedStorage.updateRulePages(
        pagesToUpdate,
        channelId: channelId,
      );

      if (isCancelled()) {
        restoreStagedToBuffers();
        return [];
      }

      // 批次最终落定后统一提交已投递 ID 与全局去重集
      for (final entry in staged) {
        if (entry.idKey.isNotEmpty) {
          entry.worker.deliveredIds.add(entry.idKey);
          _addSeenId(entry.idKey);
        }
      }
      staged.clear();
    } catch (_) {
      restoreStagedToBuffers();
      rethrow;
    }

    // 更新「是否还有更多」：所有词条都真正翻到底时置 false
    _refreshHasMore();

    // 7. 按频道排序方式整理本批次结果：默认排序随机打散交织，其余排序按对应指标稳定降序排列
    sortFeedBatch(batch, currentSortOrder);
    return batch;
  }

  /// 切换当前频道「仅精选」即时过滤并持久化
  Future<void> toggleOnlyCuratedQuality() async {
    final next = !onlyCuratedQuality.value;
    onlyCuratedQuality.value = next;
    final channels = BiliFeedStorage.getChannels();
    final idx = channels.indexWhere((c) => c.id == channelId);
    if (idx >= 0) {
      channels[idx].onlyCuratedQuality = next;
      await BiliFeedStorage.saveChannels(channels);
    }
  }

  /// 取消当前频道的本地最低时长二次筛选并持久化：
  /// 仅退回当前大档位全量（如 20-30分钟 -> 10-30分钟；UP 主频道退回不限），0 网络请求即时恢复存量视频。
  Future<void> clearMinDurationFilter() async {
    if (minDurationMinutes.value == null) return;
    minDurationMinutes.value = null;
    final ch = BiliFeedStorage.getChannel(channelId);
    if (ch == null) return;
    final nextSelection = VideoSearchFilterSelection(
      pubTimeType: ch.resolvedPubTimeType,
      customBegin: ch.customPubBeginDate,
      customEnd: ch.customPubEndDate,
      durationType: ch.resolvedDurationType,
      minDurationMinutes: null,
      zoneType: ch.resolvedZoneType,
    );
    await BiliFeedStorage.updateChannelSearchFilter(channelId, nextSelection);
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

  bool _handleRiskControlCooldownIfActive() {
    final domain = _requestDomain;
    if (!BiliFeedRequestScheduler.instance.isDomainInRiskControlCooldown(
      domain,
    )) {
      return false;
    }
    final msg = BiliFeedRequestScheduler.instance.cooldownHintMessageFor(
      domain,
    );
    if (items.isEmpty) {
      loadingState.value = Error(msg);
    } else if (BiliFeedRequestScheduler.instance.shouldShowCooldownToast(
      domain: domain,
    )) {
      _showToast(msg);
    }
    return true;
  }

  void _clearCapsuleRefreshStateIfNeeded(bool fromCapsule) {
    if (fromCapsule) {
      isCapsuleRefreshing.value = false;
      _capsuleSnapshot = null;
    }
  }

  /// 下拉刷新 / 点击「上次看到这里」触发：拉取新批次并头插到列表顶部
  @override
  Future<void> onRefresh({
    String emptyToast = '没有更多了',
    bool fromCapsule = false,
  }) async {
    await _awaitPendingDiskHydration();
    if (isClosed) {
      _clearCapsuleRefreshStateIfNeeded(fromCapsule);
      return;
    }
    if (_isLoading) {
      _clearCapsuleRefreshStateIfNeeded(fromCapsule);
      _showToast('正在加载中，请稍候');
      return;
    }
    if (_handleRiskControlCooldownIfActive()) {
      _clearCapsuleRefreshStateIfNeeded(fromCapsule);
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
      if (epoch != _requestEpoch || isClosed) return;
      if (newBatch == null) {
        final domain = _requestDomain;
        if (BiliFeedRequestScheduler.instance.isDomainInRiskControlCooldown(
          domain,
        )) {
          final msg = BiliFeedRequestScheduler.instance.cooldownHintMessageFor(
            domain,
          );
          if (items.isEmpty) {
            loadingState.value = Error(msg);
          } else if (BiliFeedRequestScheduler.instance.shouldShowCooldownToast(
            domain: domain,
          )) {
            _showToast(msg);
          }
        }
        return;
      }
      if (newBatch.isNotEmpty) {
        // 先去掉选推页中与新批次重复的旧视频
        _removeDuplicatesFromItems(newBatch);
        // 头插到索引 0，并将分隔卡片位置设为新插入的数量，标记新旧内容分界线
        items.insertAll(0, newBatch);
        lastRefreshAt = newBatch.length;
        // 列表保留上限与规则数动态上限对齐，不再强制截断为 200 条
        final cap = maxInMemoryItems;
        if (items.length > cap) {
          items.removeRange(cap, items.length);
        }
        // 更新本地缓存（Hive 秒开快照 + 完整列表与库存 buffer 文件），并通知 Obx 重绘界面
        _persistFeedCache();
        loadingState.value = Success(List<BiliFeedVideoItemModel>.from(items));
      } else {
        if (_workers.isEmpty) {
          if (items.isEmpty) {
            loadingState.value = const Success(<BiliFeedVideoItemModel>[]);
          }
          final isUpSpace =
              BiliFeedStorage.getChannel(channelId)?.isUpSpaceChannel ?? false;
          _showToast(isUpSpace ? '当前未启用任何UP主' : '当前未启用任何选推规则');
        } else {
          final errMsg = _workers
              .map((w) => w.lastErrorMsg?.trim())
              .whereType<String>()
              .where((m) => m.isNotEmpty)
              .firstOrNull;
          if (items.isEmpty) {
            loadingState.value = errMsg != null
                ? Error(errMsg)
                : const Success(<BiliFeedVideoItemModel>[]);
          }
          _showToast(
            errMsg != null ? '刷新失败：$errMsg' : emptyToast,
          );
        }
      }
    } catch (e) {
      if (epoch != _requestEpoch || isClosed) return;
      if (items.isEmpty) {
        loadingState.value = Error(e.toString());
      } else {
        _showToast('刷新失败：$e');
      }
    } finally {
      if (epoch == _requestEpoch) {
        _isLoading = false;
        loadingRx.value = false;
        if (fromCapsule) {
          isCapsuleRefreshing.value = false;
          _capsuleSnapshot = null;
        }
      }
    }
  }

  /// 单批网络请求预算上限（用于常规刷新与增量同步补拉，防止触发风控）
  static const int _maxNetworkRequestsPerBatch = 8;

  /// 单次触底加载（跨多轮深扫共享）总网络请求预算上限，防止严苛过滤下脉冲打穿风控窗口
  static const int _maxNetworkRequestsPerLoadMore = 6;

  /// 每条启用规则对应的选推列表内存上限
  static const int maxInMemoryItemsPerRule = 1000;

  /// 当前频道列表内存上限（按启用规则数动态扩展：每条规则 1000 条）
  int get maxInMemoryItems =>
      math.max(1, _workers.length) * maxInMemoryItemsPerRule;

  /// 上滑触底触发：拉取新批次并追加到列表尾部
  /// 若本轮扫描窗口没有新视频但接口仍有后续页，会继续向后扫描（上限若干轮），
  /// 直到拉到内容或真正翻到底，避免「无数据又无提示」的悬空状态
  Future<void> onLoadMore({
    bool force = false,
    bool fromCapsule = false,
  }) async {
    if (!force) {
      await _awaitPendingDiskHydration();
      if (isClosed) {
        _clearCapsuleRefreshStateIfNeeded(fromCapsule);
        return;
      }
    }
    if (!force && (_isLoading || !hasMore.value)) {
      _clearCapsuleRefreshStateIfNeeded(fromCapsule);
      if (!_isLoading && items.isEmpty && loadingState.value is Loading) {
        loadingState.value = const Success(<BiliFeedVideoItemModel>[]);
      }
      return;
    }
    if (_workers.isEmpty) {
      _reloadWorkers();
    }
    if (items.length >= maxInMemoryItems) {
      hasMore.value = false;
      _clearCapsuleRefreshStateIfNeeded(fromCapsule);
      return;
    }
    if (_handleRiskControlCooldownIfActive()) {
      _clearCapsuleRefreshStateIfNeeded(fromCapsule);
      return;
    }
    _isLoading = true;
    _isLoadingMore = !fromCapsule;
    loadingRx.value = true;
    _emptyBatchCount = 0;
    final int epoch = _requestEpoch;
    // 单次触底最多连续深扫 3 轮，且所有轮次共享总请求预算，防止脉冲打穿风控窗口
    const int maxScanRounds = 3;
    int remainingLoadMoreBudget = _maxNetworkRequestsPerLoadMore;

    try {
      while (true) {
        if (epoch != _requestEpoch || isClosed) return;
        final newBatch = await _fetchBatch(
          requestType: BiliFeedRequestType.loadMore,
          epoch: epoch,
          maxNetworkBudget: remainingLoadMoreBudget,
          onNetworkRequestsUsed: (used) {
            remainingLoadMoreBudget = math.max(
              0,
              remainingLoadMoreBudget - used,
            );
          },
        );
        if (epoch != _requestEpoch || isClosed) return;
        if (newBatch == null) {
          final domain = _requestDomain;
          if (BiliFeedRequestScheduler.instance.isDomainInRiskControlCooldown(
            domain,
          )) {
            final msg = BiliFeedRequestScheduler.instance
                .cooldownHintMessageFor(domain);
            if (items.isEmpty) {
              loadingState.value = Error(msg);
            } else if (BiliFeedRequestScheduler.instance
                .shouldShowCooldownToast(domain: domain)) {
              _showToast(msg);
            }
          }
          return;
        }
        if (newBatch.isNotEmpty) {
          _lastEmptyErrorMsg = null;
          _emptyBatchCount = 0;
          final prevLen = items.length;
          // 先去掉选推页中与新批次重复的旧视频
          _removeDuplicatesFromItems(newBatch);
          final removedAny = items.length < prevLen;
          // 上拉加载只向尾部追加、不做头部裁剪，避免视口跳动与底部循环触发；
          // 列表上限按启用规则数动态扩展（每条规则 1000 条）
          final cap = maxInMemoryItems;
          final remaining = cap - items.length;
          if (remaining <= 0) {
            hasMore.value = false;
            break;
          }
          final toAppend = newBatch.length > remaining
              ? newBatch.sublist(0, remaining)
              : newBatch;
          items.addAll(toAppend);
          if (items.length >= cap) {
            hasMore.value = false;
          }
          // Hive 冷启动快照仅保留前 100 条，跳过冗余写盘；完整列表与剩余库存 buffer 统一防抖落盘到独立文件
          _persistFeedCache(saveHiveTop100: prevLen < 100 || removedAny);
          loadingState.value = Success(
            List<BiliFeedVideoItemModel>.from(items),
          );
          break;
        }
        // 未拉到新批次：先检查接口报错（风控/网络），首屏报错直接展示 Error 而非吞成空 Success
        final errMsg = _workers
            .map((w) => w.lastErrorMsg?.trim())
            .whereType<String>()
            .where((m) => m.isNotEmpty)
            .firstOrNull;
        if (errMsg != null) {
          if (items.isEmpty) {
            loadingState.value = Error(errMsg);
          } else if (errMsg != _lastEmptyErrorMsg) {
            _lastEmptyErrorMsg = errMsg;
            _showToast('加载失败：$errMsg');
          }
          break;
        }
        // 本轮扫描窗口内全被筛掉，但接口还有后续页：允许跨 maxScanRounds 继续向后深扫（含首屏客户端筛选）
        if (!hasMore.value) {
          if (items.isEmpty) {
            loadingState.value = const Success(<BiliFeedVideoItemModel>[]);
          }
          break;
        }
        _emptyBatchCount++;
        if (_emptyBatchCount >= maxScanRounds) {
          // 深扫仍无结果，视为暂时到底（下拉刷新可继续向后尝试）
          hasMore.value = false;
          if (items.isEmpty) {
            loadingState.value = const Success(<BiliFeedVideoItemModel>[]);
          }
          break;
        }
        if (debugFetchBatch == null && remainingLoadMoreBudget <= 0) {
          // 本次触底总网络预算已耗尽：中止本轮自动深扫但保留 hasMore，供用户稍后继续加载
          if (items.isEmpty) {
            loadingState.value = const Success(<BiliFeedVideoItemModel>[]);
          }
          break;
        }
        if (debugFetchBatch == null) {
          final ok = await BiliFeedRequestScheduler.instance.cancellableDelay(
            channelId: channelId,
            duration: const Duration(milliseconds: 200),
            domain: _requestDomain,
            isCancelled: () => epoch != _requestEpoch || isClosed,
          );
          if (!ok) return;
        }
      }
    } catch (e) {
      if (epoch != _requestEpoch || isClosed) return;
      if (items.isEmpty) {
        loadingState.value = Error(e.toString());
      }
    } finally {
      if (epoch == _requestEpoch) {
        _isLoading = false;
        _isLoadingMore = false;
        loadingRx.value = false;
        if (fromCapsule) {
          isCapsuleRefreshing.value = false;
          _capsuleSnapshot = null;
        }
      }
    }
  }

  /// 取消当前由左下角悬浮胶囊发起的刷新/重拉请求：停止旋转、丢弃在途结果并回滚快照
  void cancelCapsuleRefresh() {
    if (!isCapsuleRefreshing.value) return;
    final snapshot = _capsuleSnapshot;
    _capsuleSnapshot = null;
    _requestEpoch++;
    BiliFeedRequestScheduler.instance.cancelChannel(channelId);
    isCapsuleRefreshing.value = false;
    _isLoading = false;
    _isLoadingMore = false;
    loadingRx.value = false;
    if (snapshot != null) {
      _restoreCapsuleSnapshot(snapshot);
    }
    _showToast('已取消刷新请求');
  }

  /// 左下角悬浮胶囊刷新按钮单击入口：
  /// - 胶囊请求进行中再次点击：取消请求、停止旋转并无损回滚；
  /// - 空闲或存在非胶囊请求（如上拉加载更多）：抢占旧请求并启动从第 1 页无损捞新。
  Future<void> onCapsuleRefreshTap() async {
    if (isCapsuleRefreshing.value) {
      cancelCapsuleRefresh();
      return;
    }
    await _awaitPendingDiskHydration();
    if (isClosed || isCapsuleRefreshing.value) return;
    if (_handleRiskControlCooldownIfActive()) return;
    if (_isLoading) {
      _preemptInFlightRequest();
    }
    if (_workers.isEmpty) {
      _reloadWorkers();
    }
    _capsuleSnapshot = _captureCapsuleSnapshot(isFullReload: false);
    isCapsuleRefreshing.value = true;
    await _refreshFromFirstPageInternal(fromCapsule: true);
  }

  /// 左下角悬浮胶囊刷新按钮长按确认后的重拉入口：
  /// 拍完整快照后再清空列表进入骨架屏，且不提前把规则页码 1 覆写落盘到 Hive，
  /// 中途单击刷新按钮可无损回滚原列表并退出骨架屏。
  Future<void> onCapsuleReload() async {
    if (isCapsuleRefreshing.value) return;
    if (_handleRiskControlCooldownIfActive()) return;
    if (_isLoading) {
      _preemptInFlightRequest();
    }
    _capsuleSnapshot = _captureCapsuleSnapshot(isFullReload: true);
    isCapsuleRefreshing.value = true;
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
    await onLoadMore(force: true, fromCapsule: true);
  }

  /// 无损回到第 1 页捞新视频：保留当前列表与全局去重集，不闪骨架屏，将新视频头插到顶部
  Future<void> onRefreshFromFirstPage() async {
    await _awaitPendingDiskHydration();
    if (isClosed) return;
    if (_isLoading) {
      _showToast('正在加载中，请稍候');
      return;
    }
    if (_handleRiskControlCooldownIfActive()) return;
    if (_workers.isEmpty) {
      _reloadWorkers();
    }
    await _refreshFromFirstPageInternal(fromCapsule: false);
  }

  Future<void> _refreshFromFirstPageInternal({required bool fromCapsule}) async {
    _lastEmptyErrorMsg = null;
    _emptyBatchCount = 0;
    for (final w in _workers) {
      w.searchController.page = 1;
      w.searchController.isEnd = false;
      w.searchController.clearSeenVideoIds();
      w.rule.currentPage = 1;
      w.buffer.clear();
      w
        ..lastErrorMsg = null
        ..lastErrorCode = null;
    }
    _refreshHasMore();
    animateToTop();
    await onRefresh(
      emptyToast: '第 1 页暂无新视频',
      fromCapsule: fromCapsule,
    );
  }

  /// 全量重置并重新加载（清空列表、全局去重集与各规则页码）
  Future<void> onReload() async {
    _requestEpoch++;
    final int epoch = _requestEpoch;
    BiliFeedRequestScheduler.instance.cancelChannel(channelId);
    _lastEmptyErrorMsg = null;
    _emptyBatchCount = 0;
    _isLoading = false;
    _isLoadingMore = false;
    loadingRx.value = false;
    isCapsuleRefreshing.value = false;
    _capsuleSnapshot = null;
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
    await BiliFeedStorage.clearLastFeedItems(channelId: channelId);
    if (epoch != _requestEpoch || isClosed) return;
    await BiliFeedStorage.updateRulePages(
      {for (final w in _workers) w.rule.id: 1},
      channelId: channelId,
    );
    if (epoch != _requestEpoch || isClosed) return;
    await onLoadMore(force: true);
  }

  /// 增量同步规则变化：仅移除被关闭/删除/改词规则对应的旧视频，其余规则的页码与展示内容原样保留；
  /// 若频道级语法开关、三项内容筛选或排序方式发生变化，则清理旧缓存并自动切换为全量重载。
  Future<void> _syncRulesIncrementally() async {
    final channel = BiliFeedStorage.getChannel(channelId);
    minDurationMinutes.value = channel?.resolvedMinDurationMinutes;
    final isUpSpaceChannel = channel?.isUpSpaceChannel ?? false;
    final newRules = BiliFeedStorage.getRules(channelId: channelId)
        .where((r) => r.enabled && (!isUpSpaceChannel || r.isUpRule))
        .toList();
    final useFilterSyntax = channel?.filterSyntaxEnabled ?? true;
    final searchFilter =
        channel?.searchFilterSelection ?? VideoSearchFilterSelection.empty;
    final filterFp = channel?.searchFilterFingerprint ?? '';
    final sortOrder =
        channel?.resolvedSortOrder ?? ArchiveFilterType.totalrank;
    final newChannelConfigFp = _calcChannelConfigFingerprint(
      isUpSpaceChannel: isUpSpaceChannel,
      useFilterSyntax: useFilterSyntax,
      searchFilterFingerprint: filterFp,
      sortOrder: sortOrder,
    );
    if (newChannelConfigFp != _channelConfigFingerprint) {
      await BiliFeedStorage.clearLastFeedItems(channelId: channelId);
      await onReload();
      return;
    }

    final newFingerprint = _calcRulesFingerprint(
      newRules,
      isUpSpaceChannel: isUpSpaceChannel,
      useFilterSyntax: useFilterSyntax,
      searchFilterFingerprint: filterFp,
      sortOrder: sortOrder,
    );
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

    // 变更 Worker 池前先递增世代并中止该频道在途请求，防止旧任务继续使用已 dispose 的 Worker 或回写旧规则视频
    _requestEpoch++;
    BiliFeedRequestScheduler.instance.cancelChannel(channelId);
    _isLoading = false;
    _isLoadingMore = false;
    loadingRx.value = false;
    isCapsuleRefreshing.value = false;
    _capsuleSnapshot = null;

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
          newRule.upMid != oldW.rule.upMid ||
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
          searchFilter: searchFilter,
          sortOrder: sortOrder,
          isUpSpaceChannel: isUpSpaceChannel,
        );
        updatedWorkers.add(fresh);
        addedWorkers.add(fresh);
      }
    }

    _workers
      ..clear()
      ..addAll(updatedWorkers);
    _rulesFingerprint = newFingerprint;
    hasEnabledRules.value = _workers.isNotEmpty;
    _refreshHasMore();

    // 3. 若没有新增/改词规则，或当前列表已空：直接更新视图或拉取首屏
    if (addedWorkers.isEmpty) {
      _persistFeedCache();
      loadingState.value = Success(List<BiliFeedVideoItemModel>.from(items));
      return;
    }

    if (items.isEmpty) {
      _persistFeedCache();
      loadingState.value = LoadingState.loading();
      await onLoadMore(force: true);
      return;
    }

    // 先将已删除/禁用规则的列表裁剪结果即时反映到 UI 与缓存，避免后续受风控冷却或取消影响残留旧视频
    _persistFeedCache();
    loadingState.value = Success(List<BiliFeedVideoItemModel>.from(items));

    // 4. 仅针对新增/改词的 Worker 拉取一批新视频插入顶部，不影响其他规则的页码与内容
    final int epoch = _requestEpoch;
    _isLoading = true;
    _isLoadingMore = false;
    try {
      final int quota = math.max(1, 15 ~/ math.max(1, _workers.length));
      final syncDomain = _requestDomain;
      final scheduledOk = await BiliFeedRequestScheduler.instance
          .schedule<bool>(
            channelId: channelId,
            channelOrder: _resolveChannelOrder(),
            type: BiliFeedRequestType.refresh,
            domain: syncDomain,
            task: (isCancelled) async {
              bool cancelled() =>
                  isCancelled() || epoch != _requestEpoch || isClosed;
              bool isSeenInGlobal(BiliFeedVideoItemModel item) {
                final key = _getItemFeedKey(item);
                return key.isNotEmpty && _globalSeenIds.contains(key);
              }

              int networkRequestsUsed = 0;
              final int maxAttemptsPerWorker = addedWorkers.length > 4 ? 1 : 2;
              for (final worker in addedWorkers) {
                if (cancelled() ||
                    networkRequestsUsed >= _maxNetworkRequestsPerBatch) {
                  break;
                }
                final remainingBudget =
                    _maxNetworkRequestsPerBatch - networkRequestsUsed;
                final used = await worker.replenish(
                  quota,
                  maxAttempts: math.min(maxAttemptsPerWorker, remainingBudget),
                  isCancelled: cancelled,
                  isAlreadySeen: isSeenInGlobal,
                );
                networkRequestsUsed += used;
                if (cancelled()) return false;
                if (_KeywordWorker.isRiskControlError(
                  worker.lastErrorMsg,
                  code: worker.lastErrorCode,
                )) {
                  BiliFeedRequestScheduler.instance.tripRiskControlCooldown(
                    domain: syncDomain,
                  );
                  break;
                }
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
          final idKey = _getItemFeedKey(item);
          if (idKey.isNotEmpty) {
            if (batchIds.contains(idKey) || _globalSeenIds.contains(idKey)) {
              continue;
            }
            batchIds.add(idKey);
            worker.deliveredIds.add(idKey);
            _addSeenId(idKey);
          }
          freshBatch.add(item);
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
        sortFeedBatch(freshBatch, sortOrder);
        _removeDuplicatesFromItems(freshBatch);
        items.insertAll(0, freshBatch);
        lastRefreshAt = freshBatch.length;
        final cap = maxInMemoryItems;
        if (items.length > cap) {
          items.removeRange(cap, items.length);
        }
      }
      _refreshHasMore();
      _persistFeedCache();
      loadingState.value = Success(List<BiliFeedVideoItemModel>.from(items));
    } finally {
      if (epoch == _requestEpoch) {
        _isLoading = false;
        _isLoadingMore = false;
      }
    }
  }

  /// 按对象引用或 bvid/aid 从当前列表中移除指定视频并更新缓存（防止异步弹窗后索引漂移删错条目）
  void removeVideoItem(BiliFeedVideoItemModel item) {
    int idx = items.indexWhere((e) => identical(e, item));
    if (idx < 0) {
      final targetKey = _getItemFeedKey(item);
      if (targetKey.isNotEmpty) {
        idx = items.indexWhere((e) => _getItemFeedKey(e) == targetKey);
      }
    }
    if (idx >= 0) {
      removeItem(idx);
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
      _persistFeedCache();
      loadingState.value = Success(List<BiliFeedVideoItemModel>.from(items));
    }
  }
}

// 别名保证向后兼容
typedef CuratedFeedController = BiliFeedController;
