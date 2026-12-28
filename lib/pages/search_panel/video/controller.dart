import 'package:PiliPlus/common/widgets/modal_bottom_sheet_layout.dart';
import 'package:PiliPlus/common/widgets/view_safe_area.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/http/search.dart';
import 'package:PiliPlus/models/common/search/search_type.dart';
import 'package:PiliPlus/models/common/search/video_search_type.dart';
import 'package:PiliPlus/models/search/result.dart';
import 'package:PiliPlus/pages/search_panel/controller.dart';
import 'package:PiliPlus/pages/search_panel/video/widgets/video_search_filter_sheet.dart';
import 'package:PiliPlus/bili_feed/bili_feed_hook.dart';
import 'package:PiliPlus/bili_feed/core/bili_quality_rules_updater.dart';
import 'package:PiliPlus/bili_feed/core/bili_quality_scoring.dart';
import 'package:PiliPlus/bili_feed/page/bili_quality_setting_view.dart';
import 'package:PiliPlus/utils/app_scheme.dart';
import 'package:PiliPlus/utils/grid.dart';
import 'package:PiliPlus/utils/id_utils.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

mixin SearchVideoMixin on SearchVideoController {
  late bool _hasJump2Video = false;

  @override
  void onInit() {
    super.onInit();
    _jump2Video();
  }

  @override
  bool customHandleResponse(bool isRefresh, Success<SearchVideoData> response) {
    if (isRefresh && !_hasJump2Video) {
      _hasJump2Video = true;
      _onPushDetail(response.response.list);
    }
    return super.customHandleResponse(isRefresh, response);
  }

  void _onPushDetail(List<SearchVideoItemModel>? resultList) {
    try {
      final aid = int.tryParse(keyword);
      if (aid != null && resultList?.firstOrNull?.aid == aid) {
        PiliScheme.videoPush(aid, null, showDialog: false);
      }
    } catch (_) {}
  }

  void _jump2Video() {
    if (IdUtils.avRegexExact.hasMatch(keyword)) {
      _hasJump2Video = true;
      PiliScheme.videoPush(
        int.parse(keyword.substring(2)),
        null,
        showDialog: false,
      );
    } else if (IdUtils.bvRegexExact.hasMatch(keyword)) {
      _hasJump2Video = true;
      PiliScheme.videoPush(null, keyword, showDialog: false);
    }
  }
}

class SearchVideoController
    extends SearchPanelController<SearchVideoData, SearchVideoItemModel> {
  SearchVideoController({
    required super.keyword,
    required super.searchType,
    required super.tag,
  });

  final RxBool titleMatchOnly = Pref.searchFilterSyntax.obs;
  final RxBool dimmedMode = Pref.searchFilterDimmed.obs;
  final RxBool isGridMode = Pref.searchVideoGridMode.obs;

  Future<void> toggleGridMode() async {
    final next = !isGridMode.value;
    isGridMode.value = next;
    await GStorage.setting.put(SettingBoxKey.searchVideoGridMode, next);
  }

  /// 开启「虚化显示」时，未命中语法过滤但原位保留的视频唯一键集合
  final Set<String> dimmedVideoKeys = <String>{};

  /// 顶部品质药丸栏当前单选的品级 className（null 表示「全部」）
  final RxnString selectedQualityKey = RxnString();

  /// 已加载视频的品质评估缓存，避免药丸计数与卡片渲染重复计算
  final Map<String, QualityEvaluationResult?> _qualityEvalCache =
      <String, QualityEvaluationResult?>{};
  int _qualityEvalRulesVersion = BiliQualityRulesUpdater.stateVersion.value;

  static String videoUniqueKey(SearchVideoItemModel item) {
    final bvid = item.bvid?.trim();
    if (bvid != null && bvid.isNotEmpty) return bvid;
    if (item.aid != null) return 'av${item.aid}';
    return item.title;
  }

  bool isVideoDimmed(SearchVideoItemModel item) =>
      titleMatchOnly.value &&
      dimmedMode.value &&
      dimmedVideoKeys.contains(videoUniqueKey(item));

  /// 虚化显示模式下的候选集划分：
  /// 保留所有非黑名单、去重且符合时长的视频，将未命中完整筛选语法（标题/排除/标签/UP主）的项记为需虚化。
  static ({List<SearchVideoItemModel> candidates, Set<String> dimmedKeys})
  partitionDimmedResults(
    List<SearchVideoItemModel> rawList, {
    required String keyword,
    VideoDurationType? targetDuration,
    Set<String>? seenVideoIds,
  }) {
    final candidates =
        BiliFeedHook.applyFilter(
              rawList,
              keyword: keyword,
              enableSyntax: false,
              titleMatchOnly: false,
              seenVideoIds: seenVideoIds,
            )
            .where(
              (item) => VideoSearchFilterHelper.matchesDurationFilter(
                durationSeconds: item.duration,
                isLive: item.isLive == true,
                durationType: targetDuration,
              ),
            )
            .toList();
    final passed = BiliFeedHook.applyFilter(
      candidates,
      keyword: keyword,
      enableSyntax: true,
      titleMatchOnly: true,
    );
    final passedKeys = passed.map(videoUniqueKey).toSet();
    final dimmedKeys = <String>{};
    for (final item in candidates) {
      final k = videoUniqueKey(item);
      if (!passedKeys.contains(k)) {
        dimmedKeys.add(k);
      }
    }
    return (candidates: candidates, dimmedKeys: dimmedKeys);
  }

  QualityEvaluationResult? evalQualityFor(SearchVideoItemModel item) {
    final currentRulesVer = BiliQualityRulesUpdater.stateVersion.value;
    if (_qualityEvalRulesVersion != currentRulesVer) {
      _qualityEvalCache.clear();
      _qualityEvalRulesVersion = currentRulesVer;
    }
    final key = videoUniqueKey(item);
    if (_qualityEvalCache.containsKey(key)) {
      return _qualityEvalCache[key];
    }
    final res = evaluateVideoQuality(QualityVideoData.fromSearchItem(item));
    _qualityEvalCache[key] = res;
    return res;
  }

  void toggleQualityKey(String key) {
    if (key == 'all' || selectedQualityKey.value == key) {
      selectedQualityKey.value = null;
      return;
    }
    selectedQualityKey.value = key;
  }

  void clearQualityFilter() {
    selectedQualityKey.value = null;
  }

  Map<String, int> computeQualityCounts(List<SearchVideoItemModel> list) {
    final counts = <String, int>{'all': list.length};
    for (final item in list) {
      final cls = evalQualityFor(item)?.quadrant.className;
      if (cls != null) {
        counts[cls] = (counts[cls] ?? 0) + 1;
      }
    }
    return counts;
  }

  final Set<String> _seenVideoIds = <String>{};

  /// 已从 B 站接口拉取的原始视频缓存，供切换「虚化显示」或同请求词的「筛选语法」时 0ms 本地瞬切
  final List<SearchVideoItemModel> _rawItems = <SearchVideoItemModel>[];

  /// 最近一次发起网络刷新时实际传给 B 站接口的 cleanSearchKeyword
  String? _lastRequestCleanKeyword;

  /// 清空当前控制器的已看视频去重集合与原始缓存（供选推回绕第 1 页时调用）
  void clearSeenVideoIds() {
    _seenVideoIds.clear();
    _rawItems.clear();
    _lastRequestCleanKeyword = null;
  }

  /// 移除单条视频（同步清理原始缓存与展示列表，防止切换虚化开关时死灰复燃）
  void removeVideoItem(SearchVideoItemModel item) {
    final targetKey = videoUniqueKey(item);
    _rawItems.removeWhere((e) => videoUniqueKey(e) == targetKey);
    dimmedVideoKeys.remove(targetKey);
    loadingState
      ..value.data?.remove(item)
      ..refresh();
  }

  /// 基于已拉取的本地原始列表 [_rawItems] 即时重算筛选/虚化结果（0 网络请求、不弹 Loading 遮罩）。
  /// 返回 true 表示已完成本地重算；返回 false 表示尚无本地原始数据，需走网络重载。
  bool reapplyLocalFilter({bool autoLoadMoreIfEmpty = true}) {
    if (_rawItems.isEmpty) return false;
    final VideoDurationType? targetDuration = videoDurationType;
    _seenVideoIds.clear();
    dimmedVideoKeys.clear();
    final bool useDimmed = titleMatchOnly.value && dimmedMode.value;
    final List<SearchVideoItemModel> filteredList;
    if (useDimmed) {
      final partitioned = partitionDimmedResults(
        _rawItems,
        keyword: keyword,
        targetDuration: targetDuration,
        seenVideoIds: _seenVideoIds,
      );
      dimmedVideoKeys.addAll(partitioned.dimmedKeys);
      filteredList = partitioned.candidates;
    } else {
      filteredList =
          BiliFeedHook.applyFilter(
                _rawItems,
                keyword: keyword,
                enableSyntax: titleMatchOnly.value,
                titleMatchOnly: titleMatchOnly.value,
                seenVideoIds: _seenVideoIds,
              )
              .where((item) => _matchesDurationFilter(item, targetDuration))
              .toList();
    }
    loadingState.value = Success(filteredList);
    if (autoLoadMoreIfEmpty && filteredList.isEmpty && !isEnd && !isLoading) {
      onLoadMore();
    }
    return true;
  }

  @visibleForTesting
  void debugSeedRawItems(
    List<SearchVideoItemModel> items, {
    String? lastRequestCleanKeyword,
  }) {
    _rawItems
      ..clear()
      ..addAll(items);
    _lastRequestCleanKeyword = lastRequestCleanKeyword ?? cleanSearchKeyword;
  }

  @override
  void onClose() {
    _rawItems.clear();
    _seenVideoIds.clear();
    dimmedVideoKeys.clear();
    _qualityEvalCache.clear();
    super.onClose();
  }

  int _consecutiveEmptyCount = 0;
  int _requestEpoch = 0;

  /// 客户端二次校验视频时长，兜底过滤登录态下 B 站强行插入的时长不匹配个性化推荐视频
  bool _matchesDurationFilter(
    SearchVideoItemModel item,
    VideoDurationType? targetDuration,
  ) => VideoSearchFilterHelper.matchesDurationFilter(
    durationSeconds: item.duration,
    isLive: item.isLive == true,
    durationType: targetDuration,
  );

  @override
  void onInit() {
    super.onInit();
    videoDurationType = .all;
    videoZoneType = .all;
    DateTime now = DateTime.now();
    pubBeginDate = DateTime(now.year, now.month, 1, 0, 0, 0);
    pubEndDate = DateTime(now.year, now.month, now.day, 23, 59, 59);
  }

  @override
  Future<void> queryData([bool isRefresh = true]) async {
    if (!isRefresh && (isLoading || isEnd)) return;
    isLoading = true;
    if (isRefresh) {
      _requestEpoch++;
    }
    final int epoch = _requestEpoch;
    final VideoDurationType? targetDuration = videoDurationType;

    if (isRefresh) {
      page = 1;
      isEnd = false;
      _seenVideoIds.clear();
      _rawItems.clear();
      _lastRequestCleanKeyword = cleanSearchKeyword;
      dimmedVideoKeys.clear();
      _qualityEvalCache.clear();
      _consecutiveEmptyCount = 0;
      _noAlgoRcmdAnchorNow = DateTime.now();
    }

    try {
      while (!isEnd && _consecutiveEmptyCount < 4) {
        if (_consecutiveEmptyCount > 0) {
          await Future.delayed(const Duration(milliseconds: 100));
          if (epoch != _requestEpoch || isClosed) return;
        }
        final LoadingState<SearchVideoData> res = await customGetData();
        if (epoch != _requestEpoch || isClosed) return;
        if (res case Success(:final response)) {
          final rawList = response.list;
          // B 站接口本身没有更多数据了，说明真正到底了
          if (rawList == null || rawList.isEmpty) {
            isEnd = true;
            break;
          }

          if (!customHandleResponse(isRefresh, res)) {
            _rawItems.addAll(rawList);
            final bool useDimmed = titleMatchOnly.value && dimmedMode.value;
            final List<SearchVideoItemModel> filteredList;
            if (useDimmed) {
              // 虚化显示模式：保留所有去重且符合时长的视频，标记未命中语法者以便半透明展示
              final partitioned = partitionDimmedResults(
                rawList,
                keyword: keyword,
                targetDuration: targetDuration,
                seenVideoIds: _seenVideoIds,
              );
              dimmedVideoKeys.addAll(partitioned.dimmedKeys);
              filteredList = partitioned.candidates;
            } else {
              filteredList =
                  BiliFeedHook.applyFilter(
                        rawList,
                        keyword: keyword,
                        enableSyntax: titleMatchOnly.value,
                        titleMatchOnly: titleMatchOnly.value,
                        seenVideoIds: _seenVideoIds,
                      )
                      .where(
                        (item) => _matchesDurationFilter(item, targetDuration),
                      )
                      .toList();
            }
            page++;

            if (filteredList.isNotEmpty) {
              _consecutiveEmptyCount = 0;
              handleListResponse(filteredList);
              if (isRefresh &&
                  (loadingState.value is! Success ||
                      (loadingState.value as Success).response == null ||
                      page == 2)) {
                checkIsEnd(filteredList.length);
                loadingState.value = Success(filteredList);
              } else if (loadingState.value case Success(:final response)) {
                response!.addAll(filteredList);
                checkIsEnd(response.length);
                loadingState.refresh();
              } else {
                loadingState.value = Success(filteredList);
              }
              break; // 成功找到符合条件的视频，停止循环，直接渲染！
            } else {
              // 当前页全部被过滤掉，但 B 站接口还有后续数据：
              _consecutiveEmptyCount++;
              // 自动继续循环，静默去拉取第 2 页、第 3 页... 直到找到视频！
            }
          } else {
            break;
          }
        } else {
          // 遇到接口报错或异常（如 412/风控/网络中断），立即熔断终止补页循环
          isEnd = true;
          if (isRefresh && !handleError(res is Error ? res.errMsg : null)) {
            loadingState.value = res as Error;
          }
          break;
        }
      }

      // 如果全部扫描完毕后仍未找到符合条件的视频，优雅结束加载并展示“暂无更多相关视频”
      if (loadingState.value is! Success && loadingState.value is! Error) {
        loadingState.value = const Success(<SearchVideoItemModel>[]);
      } else if (hasFooter == true) {
        loadingState.refresh();
      }
    } finally {
      if (epoch == _requestEpoch) {
        isLoading = false;
      }
    }
  }

  // 提取用于发送给 B 站 API 的搜索词（通过 BiliFeedHook 统一处理）
  String get cleanSearchKeyword => titleMatchOnly.value
      ? BiliFeedHook.cleanKeyword(keyword)
      : BiliFeedHook.stripSyntax(keyword);

  DateTime? _noAlgoRcmdAnchorNow;

  ({int? pubBegin, int? pubEnd}) _resolveRequestPubTimeRange() {
    if (searchType_ == SearchType.video && Pref.searchRemoveAlgoRcmd) {
      return VideoSearchFilterHelper.applyNoAlgoRcmdPubTimeFallback(
        pubBegin: pubBegin,
        pubEnd: pubEnd,
        now: _noAlgoRcmdAnchorNow ??= DateTime.now(),
      );
    }
    return (pubBegin: pubBegin, pubEnd: pubEnd);
  }

  @override
  Future<LoadingState<SearchVideoData>> customGetData() {
    final pubRange = _resolveRequestPubTimeRange();
    return SearchHttp.searchByType<SearchVideoData>(
      searchType: searchType_,
      keyword: cleanSearchKeyword,
      page: page,
      order: order,
      duration: videoDurationType?.index,
      tids: videoZoneType?.tids,
      pubBegin: pubRange.pubBegin,
      pubEnd: pubRange.pubEnd,
      gaiaVtoken: gaiaVtoken,
      onSuccess: (String gaiaVtoken) {
        this.gaiaVtoken = gaiaVtoken;
        queryData(page == 1);
      },
    );
  }

  @override
  List<SearchVideoItemModel>? getDataList(SearchVideoData response) {
    final list = response.list;
    if (list == null || list.isEmpty) return list;
    return BiliFeedHook.applyFilter(
      list,
      keyword: keyword,
      enableSyntax: titleMatchOnly.value,
      titleMatchOnly: titleMatchOnly.value,
      seenVideoIds: _seenVideoIds,
    );
  }

  final Rx<ArchiveFilterType> selectedType = ArchiveFilterType.totalrank.obs;
  VideoPubTimeType? pubTimeType = VideoPubTimeType.all;
  late DateTime pubBeginDate;
  late DateTime pubEndDate;
  bool customPubBeginDate = false;
  bool customPubEndDate = false;

  void onShowFilterDialog(BuildContext context) {
    final now = DateTime.now();
    DateTime defaultBegin() => DateTime(now.year, now.month, 1, 0, 0, 0);
    DateTime defaultEnd() => DateTime(now.year, now.month, now.day, 23, 59, 59);

    VideoPubTimeType? draftPubTimeType = pubTimeType;
    DateTime draftPubBeginDate = pubBeginDate;
    DateTime draftPubEndDate = pubEndDate;
    bool draftCustomPubBeginDate = customPubBeginDate;
    bool draftCustomPubEndDate = customPubEndDate;
    VideoDurationType draftDurationType =
        videoDurationType ?? VideoDurationType.all;
    VideoZoneType draftZoneType = videoZoneType ?? VideoZoneType.all;

    showModalBottomSheet(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      isDismissible: false,
      showDragHandle: true,
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.9,
      ),
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setState) {
          final theme = Theme.of(context);
          final hasAnyDraft =
              (draftPubTimeType != null &&
                  draftPubTimeType != VideoPubTimeType.all) ||
              (draftPubTimeType == null &&
                  (draftCustomPubBeginDate || draftCustomPubEndDate)) ||
              draftDurationType != VideoDurationType.all ||
              draftZoneType != VideoZoneType.all;

          void applyDraftAndClose() {
            final nextRange = VideoSearchFilterHelper.computePubTimeRange(
              pubTimeType: draftPubTimeType,
              customBegin:
                  draftPubTimeType == null && draftCustomPubBeginDate
                  ? draftPubBeginDate
                  : null,
              customEnd: draftPubTimeType == null && draftCustomPubEndDate
                  ? draftPubEndDate
                  : null,
            );
            final changed =
                pubTimeType != draftPubTimeType ||
                pubBegin != nextRange.pubBegin ||
                pubEnd != nextRange.pubEnd ||
                (videoDurationType ?? VideoDurationType.all) !=
                    draftDurationType ||
                (videoZoneType ?? VideoZoneType.all) != draftZoneType;

            pubTimeType = draftPubTimeType;
            pubBeginDate = draftPubBeginDate;
            pubEndDate = draftPubEndDate;
            customPubBeginDate = draftCustomPubBeginDate;
            customPubEndDate = draftCustomPubEndDate;
            pubBegin = nextRange.pubBegin;
            pubEnd = nextRange.pubEnd;
            videoDurationType = draftDurationType;
            videoZoneType = draftZoneType;

            Navigator.of(sheetContext).pop();
            if (changed) {
              onSortSearch(getBack: false);
            }
          }

          final child = SingleChildScrollView(
            child: ViewSafeArea.bottom(
              minTop: 4,
              minLeft: 16,
              minRight: 16,
              minBottom: 24,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('🗝️ 筛选语法过滤', style: TextStyle(fontSize: 16)),
                      Obx(
                        () => Switch(
                          value: titleMatchOnly.value,
                          onChanged: (val) {
                            titleMatchOnly.value = val;
                            final canReapplyLocally =
                                _lastRequestCleanKeyword == cleanSearchKeyword;
                            if (!canReapplyLocally || !reapplyLocalFilter()) {
                              onSortSearch(getBack: false);
                            }
                            GStorage.setting.put(
                              SettingBoxKey.searchFilterSyntax,
                              val,
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                  Obx(() {
                    if (!titleMatchOnly.value) return const SizedBox.shrink();
                    return Padding(
                      padding: const EdgeInsets.only(left: 16),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            '└─ 虚化显示模糊内容',
                            style: TextStyle(
                              fontSize: 14,
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                          Switch(
                            value: dimmedMode.value,
                            onChanged: (val) {
                              dimmedMode.value = val;
                              if (!reapplyLocalFilter()) {
                                onSortSearch(getBack: false);
                              }
                              GStorage.setting.put(
                                SettingBoxKey.searchFilterDimmed,
                                val,
                              );
                            },
                          ),
                        ],
                      ),
                    );
                  }),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        '🏷️ 视频品质标签',
                        style: TextStyle(fontSize: 16),
                      ),
                      Obx(() {
                        BiliQualityPrefs.version.value;
                        return Switch(
                          value: Pref.qualityBadgeEnabled,
                          onChanged: (val) async {
                            await BiliQualityPrefs.setEnabled(
                              SettingBoxKey.qualityBadgeEnabled,
                              val,
                            );
                            if (!val) clearQualityFilter();
                            loadingState.refresh();
                          },
                        );
                      }),
                    ],
                  ),
                  Obx(() {
                    BiliQualityPrefs.version.value;
                    if (!Pref.qualityBadgeEnabled) {
                      return const SizedBox.shrink();
                    }
                    return Padding(
                      padding: const EdgeInsets.only(left: 16),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                '├─ 标签可见范围：${Pref.qualityBadgeFullMode ? '📑 全部展示' : '✨ 仅精选'}',
                                style: TextStyle(
                                  fontSize: 14,
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                              Switch(
                                value: Pref.qualityBadgeFullMode,
                                onChanged: (val) async {
                                  await BiliQualityPrefs.setEnabled(
                                    SettingBoxKey.qualityBadgeFullMode,
                                    val,
                                  );
                                  loadingState.refresh();
                                },
                              ),
                            ],
                          ),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                '└─ 封面显性评分',
                                style: TextStyle(
                                  fontSize: 14,
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                              Switch(
                                value: Pref.qualityBadgeShowScore,
                                onChanged: (val) async {
                                  await BiliQualityPrefs.setEnabled(
                                    SettingBoxKey.qualityBadgeShowScore,
                                    val,
                                  );
                                  loadingState.refresh();
                                },
                              ),
                            ],
                          ),
                        ],
                      ),
                    );
                  }),
                  if (MediaQuery.sizeOf(context).width <=
                      Grid.smallCardWidth * 2)
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text('📖 双列视频展示', style: TextStyle(fontSize: 16)),
                        Obx(
                          () => Switch(
                            value: isGridMode.value,
                            onChanged: (_) => toggleGridMode(),
                          ),
                        ),
                      ],
                    ),
                  const Divider(),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      const Expanded(
                        child: Text(
                          '内容筛选',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: hasAnyDraft
                            ? () {
                                setState(() {
                                  draftPubTimeType = VideoPubTimeType.all;
                                  draftCustomPubBeginDate = false;
                                  draftCustomPubEndDate = false;
                                  draftPubBeginDate = defaultBegin();
                                  draftPubEndDate = defaultEnd();
                                  draftDurationType = VideoDurationType.all;
                                  draftZoneType = VideoZoneType.all;
                                });
                              }
                            : null,
                        child: const Text('重置筛选'),
                      ),
                      const SizedBox(width: 4),
                      FilledButton(
                        onPressed: applyDraftAndClose,
                        child: const Text('完成'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  VideoSearchFilterSections(
                    pubTimeType: draftPubTimeType,
                    pubBeginDate: draftPubBeginDate,
                    pubEndDate: draftPubEndDate,
                    customPubBeginDate: draftCustomPubBeginDate,
                    customPubEndDate: draftCustomPubEndDate,
                    durationType: draftDurationType,
                    zoneType: draftZoneType,
                    allowOpenEndedCustomRange: true,
                    onPubTimeSelected: (e) {
                      setState(() {
                        draftPubTimeType = e;
                        draftCustomPubBeginDate = false;
                        draftCustomPubEndDate = false;
                      });
                    },
                    onCustomBeginDateSelected: (selectedDate) {
                      SmartDialog.dismiss();
                      setState(() {
                        draftCustomPubBeginDate = true;
                        draftPubBeginDate = selectedDate;
                        if (!draftCustomPubEndDate &&
                            draftPubBeginDate.isAfter(draftPubEndDate)) {
                          draftPubEndDate = selectedDate;
                        }
                        draftPubTimeType = null;
                      });
                    },
                    onCustomEndDateSelected: (selectedDate) {
                      SmartDialog.dismiss();
                      setState(() {
                        draftCustomPubEndDate = true;
                        draftPubEndDate = selectedDate;
                        if (!draftCustomPubBeginDate &&
                            draftPubBeginDate.isAfter(draftPubEndDate)) {
                          draftPubBeginDate = selectedDate;
                        }
                        draftPubTimeType = null;
                      });
                    },
                    onDurationSelected: (e) {
                      setState(() {
                        draftDurationType = e;
                      });
                    },
                    onZoneSelected: (e) {
                      setState(() {
                        draftZoneType = e;
                      });
                    },
                  ),
                ],
              ),
            ),
          );
          return ModalBottomSheetLayout.width(child: child);
        },
      ),
    );
  }
}
