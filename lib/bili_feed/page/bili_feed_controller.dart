import 'dart:async';
import 'dart:math' as math;

import 'package:PiliPlus/bili_feed/core/bili_filter_engine.dart';
import 'package:PiliPlus/bili_feed/core/chinese_converter.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_rule.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_video_item.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/models/common/search/search_type.dart';
import 'package:PiliPlus/models/search/result.dart';
import 'package:PiliPlus/pages/common/common_controller.dart';
import 'package:PiliPlus/pages/search_panel/video/controller.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

/// 单个关键词规则的拉取工作器（Worker）
/// 每个启用中的 [BiliFeedRule] 对应一个 Worker，内部复用独立的 [SearchVideoController]
/// 负责按页向 B 站请求搜索结果、执行布尔过滤与去重，并将合格视频暂存至 [buffer]。
class _KeywordWorker {
  final BiliFeedRule rule;
  late final SearchVideoController searchController;

  /// 过滤后待抽取的视频缓冲区，供上层按配额抽取
  final List<SearchVideoItemModel> buffer = [];

  _KeywordWorker({required this.rule}) {
    searchController = SearchVideoController(
      keyword: rule.keyword,
      searchType: SearchType.video,
      tag: 'curated_${rule.id}',
    );
    // 选推默认开启标题精确匹配，避免无关描述命中导致推流质量下降
    searchController.titleMatchOnly.value = true;
    // 恢复上次持久化保存的分页游标
    searchController.page = rule.currentPage;
  }

  /// 重置页码与缓冲区（规则变更或手动重载时调用）
  void reset() {
    searchController.page = 1;
    searchController.isEnd = false;
    rule.currentPage = 1;
    buffer.clear();
  }

  /// 向接口补充拉取视频，直到缓冲区数量达到 [targetCount] 或达到单次最大翻页次数（4 页）
  Future<void> replenish(int targetCount) async {
    int attempts = 0;
    // 单次补仓最多请求 4 页，避免极端过滤条件导致无限翻页或触发风控
    while (buffer.length < targetCount && attempts < 4) {
      attempts++;
      if (searchController.isEnd) {
        // 枯竭从头循环：内存中重置到第 1 页，后续批处理统一落盘
        searchController.page = 1;
        searchController.isEnd = false;
        rule.currentPage = 1;
      }

      // 发起单页搜索请求（底层调用 SearchHttp.searchByType）
      final res = await searchController.customGetData();
      if (res case Success(:final response)) {
        final rawList = response.list;
        if (rawList == null || rawList.isEmpty) {
          // B 站当前轮到底，标记 isEnd 并重置页码，下次刷新从第 1 页重新循环
          searchController.isEnd = true;
          searchController.page = 1;
          rule.currentPage = 1;
          break;
        }

        // 复用搜索模块四维过滤（黑名单 / NOT 排除 / OR-AND 分支 / _seenVideoIds 去重）
        final filtered = searchController.getDataList(response);
        // 无论本页过滤后是否为空，页码都向前推进，确保下次不会卡死在同一页
        searchController.page++;
        rule.currentPage = searchController.page;

        if (filtered != null && filtered.isNotEmpty) {
          // 选推专属额外筛选层：剔除课堂视频（PUGV）与充电视频（充电专属）
          final validList = filtered.where((item) {
            if (BiliFilterEngine.isClassroomVideo(item)) return false;
            if (BiliFilterEngine.isChargingVideo(item)) return false;
            return true;
          }).toList();
          if (validList.isNotEmpty) {
            buffer.addAll(validList);
            // 缓冲区已满足配额要求，立即结束本次补仓
            if (buffer.length >= targetCount) {
              break;
            }
          } else {
            // 本页全为课堂/充电视频，短暂休眠 100ms 后继续翻下一页
            await Future.delayed(const Duration(milliseconds: 100));
          }
        } else {
          // 本页全被过滤或已全部看过，间隔 100ms 防止高频连续请求触发风控
          await Future.delayed(const Duration(milliseconds: 100));
        }
      } else {
        // 请求返回 Error（如网络异常、412、v_voucher 风控）时终止当前 Worker 补仓
        break;
      }
    }
  }
}

/// 选推信息流主控制器（挂载于首页「选推」Tab）
/// 负责管理多词条 Worker 池、均分配额拉取、跨词条全局去重、列表缓存与刷新状态。
class BiliFeedController extends GetxController with ScrollOrRefreshMixin {
  /// 标记规则是否发生变更；当页面重新激活或构建时若为 true，将触发全量重载
  bool needReload = false;
  bool get needRefresh => needReload;
  set needRefresh(bool v) => needReload = v;

  void markNeedRefresh() => markNeedReload();
  void markNeedReload() {
    needReload = true;
  }

  /// 设置页保存/退出且规则有变化时调用，立即清库并重置拉取
  void onRulesChanged() {
    needReload = false;
    onReload();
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

  /// 驱动 UI 状态切换的响应式对象（Loading / Success / Error）
  final Rx<LoadingState<List<BiliFeedVideoItemModel>?>> loadingState =
      Rx<LoadingState<List<BiliFeedVideoItemModel>?>>(LoadingState.loading());

  /// 计算启用规则列表的指纹字符串（包含 id、关键词、启用状态、排序）
  String _calcRulesFingerprint(List<BiliFeedRule> rules) {
    return rules
        .map((r) => '${r.id}:${r.keyword}:${r.enabled}:${r.order}')
        .join(';');
  }

  @override
  void onInit() {
    super.onInit();
    _reloadWorkers();

    // 优先读取本地缓存实现冷启动秒开；同时过滤掉历史缓存中可能残留的课堂/充电视频
    final cached = BiliFeedStorage.getLastFeedItems();
    if (cached.isNotEmpty) {
      final validCached = cached.where((item) {
        if (BiliFilterEngine.isClassroomVideo(item)) {
          return false;
        }
        final title =
            ChineseConverter.toSimplified(item.title.toLowerCase());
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
        if (key.isNotEmpty) _addSeenId(key);
      }
      loadingState.value = Success(List<BiliFeedVideoItemModel>.from(items));
    } else {
      // 无本地缓存时立即发起首屏拉取
      onLoadMore();
    }
  }

  @override
  void dispose() {
    scrollController.dispose();
    super.dispose();
  }

  /// 根据本地最新启用的规则列表重建所有 Worker
  void _reloadWorkers() {
    final rules =
        BiliFeedStorage.getRules().where((r) => r.enabled).toList();
    _rulesFingerprint = _calcRulesFingerprint(rules);
    _workers.clear();
    for (final rule in rules) {
      _workers.add(_KeywordWorker(rule: rule));
    }
  }

  /// 提取视频唯一标识键（优先 bvid，其次 aid / id），用于全局去重
  String _getIdKey(SearchVideoItemModel item) {
    return (item.bvid != null && item.bvid!.isNotEmpty)
        ? item.bvid!
        : (item.aid != null && item.aid != 0)
            ? item.aid.toString()
            : item.id?.toString() ?? '';
  }

  /// 调度多词条 Worker 拉取并组装一批新视频（单批上限 21 条）
  /// 流程：检测规则指纹 -> 串行补仓 -> 均分配额抽取 -> 余数按存量降序补位 -> 落盘页码 -> 随机打散
  Future<List<BiliFeedVideoItemModel>> _fetchBatch() async {
    // 1. 每次拉取前比对规则指纹，若设置页外围修改了规则则自动重建 Worker 池
    final currentRules =
        BiliFeedStorage.getRules().where((r) => r.enabled).toList();
    final newFingerprint = _calcRulesFingerprint(currentRules);
    if (newFingerprint != _rulesFingerprint) {
      _reloadWorkers();
    }

    // 所有规则均被禁用时直接返回空批次
    if (_workers.isEmpty) return [];

    // 2. 计算单批配额：每批最多 21 条（适配 3 列/多列网格排版），按启用规则数均分
    const int maxTotal = 21;
    final int n = _workers.length;
    final int baseQuota = maxTotal ~/ n;
    final int minTargetPerWorker = math.max(1, baseQuota);

    // 3. 串行遍历各 Worker 检查缓冲区，不足 minTargetPerWorker 时向 API 补仓
    //    Worker 间间隔 100ms，降低并发请求触发 B 站风控的概率
    for (final worker in _workers) {
      if (worker.buffer.length < minTargetPerWorker) {
        await worker.replenish(minTargetPerWorker);
        await Future.delayed(const Duration(milliseconds: 100));
      }
    }

    final List<BiliFeedVideoItemModel> batch = [];

    // 4. 第一阶段抽取：从每个 Worker 缓冲区最多提取 baseQuota 条（经全局去重）
    if (baseQuota > 0) {
      for (final worker in _workers) {
        int count = 0;
        while (worker.buffer.isNotEmpty && count < baseQuota) {
          final item = worker.buffer.removeAt(0);
          final idKey = _getIdKey(item);

          // 若该视频已在其他规则下出现过，跳过并继续取下一条
          if (idKey.isNotEmpty && _globalSeenIds.contains(idKey)) {
            continue;
          }
          if (idKey.isNotEmpty) {
            _addSeenId(idKey);
          }
          batch.add(BiliFeedVideoItemModel.fromSearchItem(
            item,
            worker.rule.keyword,
          ));
          count++;
        }
      }
    }

    // 5. 第二阶段补位：如果除不尽（21 % n != 0）或某些冷门规则出货不足，
    //    按缓冲区剩余存量从高到低排序，依次补足剩余空位直至凑满 21 条
    int remainingSlots = maxTotal - batch.length;
    if (remainingSlots > 0) {
      final sortedWorkers = List<_KeywordWorker>.from(_workers)
        ..sort((a, b) => b.buffer.length.compareTo(a.buffer.length));

      for (final worker in sortedWorkers) {
        if (remainingSlots <= 0) break;
        while (worker.buffer.isNotEmpty && remainingSlots > 0) {
          final item = worker.buffer.removeAt(0);
          final idKey = _getIdKey(item);

          if (idKey.isNotEmpty && _globalSeenIds.contains(idKey)) {
            continue;
          }
          if (idKey.isNotEmpty) {
            _addSeenId(idKey);
          }
          batch.add(BiliFeedVideoItemModel.fromSearchItem(
            item,
            worker.rule.keyword,
          ));
          remainingSlots--;
        }
      }
    }

    // 6. 批量落盘所有词条的最新分页游标，单次拉取仅触发 1 次 Hive 写入
    final Map<String, int> pagesToUpdate = {};
    for (final worker in _workers) {
      pagesToUpdate[worker.rule.id] = worker.rule.currentPage;
    }
    await BiliFeedStorage.updateRulePages(pagesToUpdate);

    // 7. 随机打散交织，避免同一关键词的视频连续扎堆出现
    batch.shuffle(math.Random());
    return batch;
  }

  /// 下拉刷新 / 点击「上次看到这里」触发：拉取新批次并头插到列表顶部
  @override
  Future<void> onRefresh() async {
    if (_isLoading) return;
    _isLoading = true;

    try {
      if (_workers.isEmpty) {
        _reloadWorkers();
      }
      final newBatch = await _fetchBatch();
      if (newBatch.isNotEmpty) {
        // 头插到索引 0，并将分隔卡片位置设为新插入的数量，标记新旧内容分界线
        items.insertAll(0, newBatch);
        lastRefreshAt = newBatch.length;
        // 列表最多保留 200 条，超出部分从尾部裁剪
        if (items.length > 200) {
          items.removeRange(200, items.length);
        }
        // 更新本地冷启动缓存，并通知 Obx 重绘界面
        BiliFeedStorage.saveLastFeedItems(items);
        loadingState.value = Success(List<BiliFeedVideoItemModel>.from(items));
      } else if (items.isEmpty) {
        // 仅当列表原本为空且未拉到数据时才切换为空态 Success，避免覆盖已有内容
        loadingState.value = const Success(<BiliFeedVideoItemModel>[]);
      }
    } catch (e) {
      // 仅在首屏无数据时展示错误页，有数据时静默保留当前列表
      if (items.isEmpty) {
        loadingState.value = Error(e.toString());
      }
    } finally {
      _isLoading = false;
    }
  }

  /// 上滑触底触发：拉取新批次并追加到列表尾部
  Future<void> onLoadMore() async {
    if (_isLoading) return;
    _isLoading = true;

    try {
      if (_workers.isEmpty) {
        _reloadWorkers();
      }
      final newBatch = await _fetchBatch();
      if (newBatch.isNotEmpty) {
        items.addAll(newBatch);
        // 列表超出 200 条时从头部裁剪，并同步修正分隔卡片索引 lastRefreshAt
        if (items.length > 200) {
          final removeCount = items.length - 200;
          items.removeRange(0, removeCount);
          if (lastRefreshAt != null) {
            lastRefreshAt = math.max(0, lastRefreshAt! - removeCount);
          }
        }
        BiliFeedStorage.saveLastFeedItems(items);
        loadingState.value = Success(List<BiliFeedVideoItemModel>.from(items));
      } else if (items.isEmpty) {
        loadingState.value = const Success(<BiliFeedVideoItemModel>[]);
      }
    } catch (e) {
      if (items.isEmpty) {
        loadingState.value = Error(e.toString());
      }
    } finally {
      _isLoading = false;
    }
  }

  /// 全量重置并重新加载（清空列表、全局去重集与各规则页码）
  Future<void> onReload() async {
    items.clear();
    _globalSeenIds.clear();
    lastRefreshAt = null;
    loadingState.value = LoadingState.loading();
    _reloadWorkers();
    for (final w in _workers) {
      w.reset();
    }
    await BiliFeedStorage.updateRulePages({for (final w in _workers) w.rule.id: 1});
    await onLoadMore();
  }

  /// 从当前列表中移除指定索引的视频卡片并更新缓存
  void removeItem(int index) {
    if (index >= 0 && index < items.length) {
      // 若删除的卡片位于分隔线之前，分隔线索引同步前移 1 位以保持位置准确
      if (lastRefreshAt != null && index < lastRefreshAt!) {
        lastRefreshAt = lastRefreshAt! - 1;
      }
      items.removeAt(index);
      BiliFeedStorage.saveLastFeedItems(items);
      loadingState.value = Success(List<BiliFeedVideoItemModel>.from(items));
    }
  }
}

// 别名保证向后兼容
typedef CuratedFeedController = BiliFeedController;
