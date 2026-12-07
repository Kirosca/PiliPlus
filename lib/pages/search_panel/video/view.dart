import 'package:PiliPlus/bili_feed/core/bili_quality_scoring.dart';
import 'package:PiliPlus/bili_feed/page/bili_quality_setting_view.dart';
import 'package:PiliPlus/common/widgets/sliver/sliver_floating_header.dart';
import 'package:PiliPlus/common/widgets/video_card/quality_badge.dart';
import 'package:PiliPlus/common/widgets/video_card/video_card_h.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/models/common/search/video_search_type.dart';
import 'package:PiliPlus/models/search/result.dart';
import 'package:PiliPlus/pages/search/widgets/search_text.dart';
import 'package:PiliPlus/pages/search_panel/video/controller.dart';
import 'package:PiliPlus/pages/search_panel/view.dart';
import 'package:PiliPlus/utils/grid.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

class SearchVideoPanel extends CommonSearchPanel {
  const SearchVideoPanel({
    super.key,
    required super.keyword,
    required super.tag,
    required super.searchType,
  });

  @override
  State<SearchVideoPanel> createState() => _SearchVideoPanelState();
}

class _SearchVideoPanelState
    extends
        CommonSearchPanelState<
          SearchVideoPanel,
          SearchVideoData,
          SearchVideoItemModel
        >
    with GridMixin, SearchVideoPanelMixin<SearchVideoPanel> {
  @override
  late final SearchVideoController controller;

  @override
  void initState() {
    super.initState();
    controller = Get.put(
      SearchVideoController(
        keyword: widget.keyword,
        searchType: widget.searchType,
        tag: widget.tag,
      ),
      tag: widget.searchType.name + widget.tag,
    );
  }
}

mixin SearchVideoPanelMixin<S extends SearchVideoPanel>
    on
        CommonSearchPanelState<S, SearchVideoData, SearchVideoItemModel>,
        GridMixin {
  @override
  SearchVideoController get controller;

  @override
  Widget buildHeader() {
    return SliverFloatingHeaderWidget(
      backgroundColor: colorScheme.surface,
      child: Padding(
        padding: const .fromLTRB(12, 0, 12, 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Wrap(
                      children: [
                        for (final e in ArchiveFilterType.values)
                          Obx(
                            () => SearchText(
                              fontSize: 13,
                              text: e.desc,
                              bgColor: Colors.transparent,
                              textColor: controller.selectedType.value == e
                                  ? colorScheme.primary
                                  : colorScheme.outline,
                              onTap: (_) => controller
                                ..order = e == .totalrank ? '' : e.name
                                ..selectedType.value = e
                                ..onSortSearch(getBack: false),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                const VerticalDivider(indent: 7, endIndent: 8),
                const SizedBox(width: 3),
                SizedBox(
                  width: 32,
                  height: 32,
                  child: IconButton(
                    tooltip: '筛选',
                    style: const ButtonStyle(
                      padding: WidgetStatePropertyAll(EdgeInsets.zero),
                    ),
                    onPressed: () => controller.onShowFilterDialog(context),
                    icon: Icon(
                      Icons.filter_list_outlined,
                      size: 18,
                      color: colorScheme.primary,
                    ),
                  ),
                ),
              ],
            ),
            Obx(() {
              BiliQualityPrefs.version.value;
              if (!Pref.qualityBadgeSearch) return const SizedBox.shrink();
              final state = controller.loadingState.value;
              final loadedList = state is Success<List<SearchVideoItemModel>?>
                  ? (state.response ?? const <SearchVideoItemModel>[])
                  : const <SearchVideoItemModel>[];
              final counts = controller.computeQualityCounts(loadedList);
              final selected = controller.selectedQualityKeys.toSet();
              return Padding(
                padding: const EdgeInsets.only(top: 2, bottom: 2),
                child: SizedBox(
                  height: 30,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: qualityFilterOptions.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 6),
                    itemBuilder: (context, idx) {
                      final opt = qualityFilterOptions[idx];
                      final isSelected = opt.isAll
                          ? selected.isEmpty
                          : selected.contains(opt.key);
                      final count = counts[opt.key] ?? 0;
                      final hasItems = opt.isAll || count > 0 || isSelected;
                      return GestureDetector(
                        onTap: () => controller.toggleQualityKey(opt.key),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 9,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: isSelected
                                ? colorScheme.secondaryContainer
                                : colorScheme.surfaceContainerHighest
                                    .withValues(alpha: hasItems ? 0.55 : 0.25),
                            borderRadius: BorderRadius.circular(14),
                            border: isSelected
                                ? Border.all(
                                    color: colorScheme.primary
                                        .withValues(alpha: 0.45),
                                    width: 0.8,
                                  )
                                : null,
                          ),
                          alignment: Alignment.center,
                          child: Text(
                            '${opt.label} ($count)',
                            style: TextStyle(
                              fontSize: 11.5,
                              height: 1.1,
                              fontWeight: isSelected
                                  ? FontWeight.w600
                                  : FontWeight.w400,
                              color: isSelected
                                  ? colorScheme.onSecondaryContainer
                                  : colorScheme.onSurfaceVariant.withValues(
                                      alpha: hasItems ? 0.9 : 0.45,
                                    ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              );
            }),
          ],
        ),
      ),
    );
  }

  @override
  Widget buildList(List<SearchVideoItemModel> list) {
    BiliQualityPrefs.version.value;
    final showQualityBadge = Pref.qualityBadgeSearch;
    final selectedKeys = controller.selectedQualityKeys;
    final List<SearchVideoItemModel> displayList =
        (showQualityBadge && selectedKeys.isNotEmpty)
            ? list.where((item) {
                final cls = controller.evalQualityFor(item)?.quadrant.className;
                return cls != null && selectedKeys.contains(cls);
              }).toList()
            : list;

    if (displayList.isEmpty && list.isNotEmpty) {
      return SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 48),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '当前已加载的 ${list.length} 条结果中暂无命中已选品质的视频',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13.5,
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 10,
                children: [
                  if (!controller.isEnd)
                    FilledButton.tonal(
                      onPressed: controller.onLoadMore,
                      child: const Text('加载下一页'),
                    ),
                  OutlinedButton(
                    onPressed: controller.clearQualityFilter,
                    child: const Text('重置品质筛选'),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    }

    return SliverGrid.builder(
      gridDelegate: gridDelegate,
      itemBuilder: (context, index) {
        if (index == displayList.length - 1) {
          controller.onLoadMore();
        }
        final item = displayList[index];
        final card = VideoCardH(
          videoItem: item,
          qualityBadge: showQualityBadge
              ? QualityBadge.fromResult(
                  controller.evalQualityFor(item),
                  compact: true,
                )
              : null,
          onRemove: () => controller.loadingState
            ..value.data?.remove(item)
            ..refresh(),
        );
        if (controller.isVideoDimmed(item)) {
          return Opacity(opacity: 0.30, child: card);
        }
        return card;
      },
      itemCount: displayList.length,
    );
  }

  @override
  Widget get buildLoading => gridSkeleton;
}
