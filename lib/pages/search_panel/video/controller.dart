import 'dart:math';

import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/http/search.dart';
import 'package:PiliPlus/models/common/search/video_search_type.dart';
import 'package:PiliPlus/models/search/result.dart';
import 'package:PiliPlus/pages/search/widgets/search_text.dart';
import 'package:PiliPlus/pages/search_panel/controller.dart';
import 'package:PiliPlus/bili_feed/bili_feed_hook.dart';
import 'package:PiliPlus/bili_feed/core/bili_quality_scoring.dart';
import 'package:PiliPlus/bili_feed/page/bili_quality_setting_view.dart';
import 'package:PiliPlus/utils/app_scheme.dart';
import 'package:PiliPlus/utils/date_utils.dart';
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

  QualityEvaluationResult? evalQualityFor(SearchVideoItemModel item) {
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

  /// 清空当前控制器的已看视频去重集合（供选推回绕第 1 页时调用）
  void clearSeenVideoIds() => _seenVideoIds.clear();

  int _consecutiveEmptyCount = 0;
  int _requestEpoch = 0;

  /// 客户端二次校验视频时长，兜底过滤登录态下 B 站强行插入的时长不匹配个性化推荐视频
  bool _matchesDurationFilter(
    SearchVideoItemModel item,
    VideoDurationType? targetDuration,
  ) {
    if (targetDuration == null || targetDuration == VideoDurationType.all) {
      return true;
    }
    if (item.isLive == true) return false;
    final d = item.duration;
    return switch (targetDuration) {
      VideoDurationType.all => true,
      VideoDurationType.tenMins => d >= 0 && d <= 600,
      VideoDurationType.halfHour => d >= 600 && d <= 1800,
      VideoDurationType.hour => d >= 1800 && d <= 3600,
      VideoDurationType.hourPlus => d >= 3600,
    };
  }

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
      dimmedVideoKeys.clear();
      _qualityEvalCache.clear();
      _consecutiveEmptyCount = 0;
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
            final bool useDimmed = titleMatchOnly.value && dimmedMode.value;
            final List<SearchVideoItemModel> filteredList;
            if (useDimmed) {
              // 虚化显示模式：保留所有去重且符合时长的视频，标记未命中语法者以便半透明展示
              final candidates =
                  BiliFeedHook.applyFilter(
                        rawList,
                        keyword: keyword,
                        titleMatchOnly: false,
                        seenVideoIds: _seenVideoIds,
                      )
                      .where(
                        (item) => _matchesDurationFilter(item, targetDuration),
                      )
                      .toList();
              final passed = BiliFeedHook.applyFilter(
                candidates,
                keyword: keyword,
                titleMatchOnly: true,
              );
              final passedKeys = passed.map(videoUniqueKey).toSet();
              for (final item in candidates) {
                final k = videoUniqueKey(item);
                if (!passedKeys.contains(k)) {
                  dimmedVideoKeys.add(k);
                }
              }
              filteredList = candidates;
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

  @override
  Future<LoadingState<SearchVideoData>> customGetData() =>
      SearchHttp.searchByType<SearchVideoData>(
        searchType: searchType_,
        keyword: cleanSearchKeyword,
        page: page,
        order: order,
        duration: videoDurationType?.index,
        tids: videoZoneType?.tids,
        pubBegin: pubBegin,
        pubEnd: pubEnd,
        gaiaVtoken: gaiaVtoken,
        onSuccess: (String gaiaVtoken) {
          this.gaiaVtoken = gaiaVtoken;
          queryData(page == 1);
        },
      );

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
    showModalBottomSheet(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      constraints: BoxConstraints(
        maxWidth: min(640, MediaQuery.shortestSideOf(context)),
      ),
      builder: (context) => DraggableScrollableSheet(
        expand: false,
        snap: true,
        minChildSize: 0,
        maxChildSize: 0.95,
        initialChildSize: 0.78,
        snapSizes: const [0.78],
        builder: (context, scrollController) => StatefulBuilder(
          builder: (context, setState) {
            final theme = Theme.of(context);
            Widget dateWidget([bool isFirst = true]) {
              final enable =
                  pubTimeType == null &&
                  (isFirst ? customPubBeginDate : customPubEndDate);
              return SearchText(
                text: DateFormatUtils.longFormat.format(
                  isFirst ? pubBeginDate : pubEndDate,
                ),
                textAlign: TextAlign.center,
                onTap: (text) {
                  showDatePicker(
                    context: context,
                    initialDate: isFirst ? pubBeginDate : pubEndDate,
                    firstDate: isFirst ? DateTime(2009, 6, 26) : pubBeginDate,
                    lastDate: isFirst ? pubEndDate : DateTime.now(),
                  ).then((selectedDate) {
                    if (selectedDate != null) {
                      if (isFirst) {
                        customPubBeginDate = true;
                        pubBeginDate = selectedDate;
                      } else {
                        customPubEndDate = true;
                        pubEndDate = selectedDate;
                      }
                      pubTimeType = null;
                      SmartDialog.dismiss();
                      pubBegin =
                          DateTime(
                            pubBeginDate.year,
                            pubBeginDate.month,
                            pubBeginDate.day,
                            0,
                            0,
                            0,
                          ).millisecondsSinceEpoch ~/
                          1000;
                      pubEnd =
                          DateTime(
                            pubEndDate.year,
                            pubEndDate.month,
                            pubEndDate.day,
                            23,
                            59,
                            59,
                          ).millisecondsSinceEpoch ~/
                          1000;
                      setState(() {});
                      onSortSearch(getBack: false);
                    }
                  });
                },
                bgColor: enable
                    ? theme.colorScheme.secondaryContainer
                    : theme.colorScheme.outline.withValues(alpha: 0.1),
                textColor: enable
                    ? theme.colorScheme.onSecondaryContainer
                    : theme.colorScheme.outline.withValues(alpha: 0.8),
              );
            }

            return SingleChildScrollView(
              controller: scrollController,
              padding: EdgeInsets.only(
                top: 4,
                left: 16,
                right: 16,
                bottom: 32 + MediaQuery.viewPaddingOf(context).bottom,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SizedBox(height: 10),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('🗝️ 筛选语法过滤', style: TextStyle(fontSize: 16)),
                      Obx(
                        () => Switch(
                          value: titleMatchOnly.value,
                          onChanged: (val) async {
                            titleMatchOnly.value = val;
                            await GStorage.setting.put(
                              SettingBoxKey.searchFilterSyntax,
                              val,
                            );
                            onSortSearch(getBack: false);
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
                            onChanged: (val) async {
                              dimmedMode.value = val;
                              await GStorage.setting.put(
                                SettingBoxKey.searchFilterDimmed,
                                val,
                              );
                              onSortSearch(getBack: false);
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
                    if (!Pref.qualityBadgeEnabled)
                      return const SizedBox.shrink();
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
                  const SizedBox(height: 10),
                  const Text('发布时间', style: TextStyle(fontSize: 16)),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: VideoPubTimeType.values.map(
                      (e) {
                        final isCurr = e == pubTimeType;
                        return SearchText(
                          text: e.label,
                          onTap: (text) {
                            pubTimeType = e;
                            DateTime now = DateTime.now();
                            if (e == VideoPubTimeType.all) {
                              pubBegin = null;
                              pubEnd = null;
                            } else {
                              pubBegin =
                                  DateTime(
                                    now.year,
                                    now.month,
                                    now.day -
                                        (e == VideoPubTimeType.day
                                            ? 0
                                            : e == VideoPubTimeType.week
                                            ? 6
                                            : 179),
                                    0,
                                    0,
                                    0,
                                  ).millisecondsSinceEpoch ~/
                                  1000;
                              pubEnd =
                                  DateTime(
                                    now.year,
                                    now.month,
                                    now.day,
                                    23,
                                    59,
                                    59,
                                  ).millisecondsSinceEpoch ~/
                                  1000;
                            }
                            onSortSearch();
                          },
                          bgColor: isCurr
                              ? theme.colorScheme.secondaryContainer
                              : null,
                          textColor: isCurr
                              ? theme.colorScheme.onSecondaryContainer
                              : null,
                        );
                      },
                    ).toList(),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    spacing: 8,
                    children: [
                      Expanded(child: dateWidget()),
                      const Text('至', style: TextStyle(fontSize: 13)),
                      Expanded(child: dateWidget(false)),
                    ],
                  ),
                  const SizedBox(height: 20),
                  const Text('内容时长', style: TextStyle(fontSize: 16)),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: VideoDurationType.values.map(
                      (e) {
                        final isCurr = e == videoDurationType;
                        return SearchText(
                          text: e.label,
                          onTap: (_) {
                            videoDurationType = e;
                            onSortSearch(label: e.label);
                          },
                          bgColor: isCurr
                              ? theme.colorScheme.secondaryContainer
                              : null,
                          textColor: isCurr
                              ? theme.colorScheme.onSecondaryContainer
                              : null,
                        );
                      },
                    ).toList(),
                  ),
                  const SizedBox(height: 20),
                  const Text('内容分区', style: TextStyle(fontSize: 16)),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: VideoZoneType.values.map(
                      (e) {
                        final isCurr = e == videoZoneType;
                        return SearchText(
                          text: e.label,
                          onTap: (_) {
                            videoZoneType = e;
                            onSortSearch(label: e.label);
                          },
                          bgColor: isCurr
                              ? theme.colorScheme.secondaryContainer
                              : null,
                          textColor: isCurr
                              ? theme.colorScheme.onSecondaryContainer
                              : null,
                        );
                      },
                    ).toList(),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}
