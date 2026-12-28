import 'package:PiliPlus/bili_feed/core/bili_quality_scoring.dart';
import 'package:PiliPlus/bili_feed/page/bili_quality_setting_view.dart';
import 'package:PiliPlus/common/skeleton/video_card_v.dart';
import 'package:PiliPlus/common/sliver_single_child_delegate.dart';
import 'package:PiliPlus/common/style.dart';
import 'package:PiliPlus/common/widgets/sliver/sliver_floating_header.dart';
import 'package:PiliPlus/common/widgets/video_card/quality_badge.dart';
import 'package:PiliPlus/common/widgets/video_card/video_card_h.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/models/common/search/video_search_type.dart';
import 'package:PiliPlus/models/search/result.dart';
import 'package:PiliPlus/pages/search/widgets/search_text.dart';
import 'package:PiliPlus/pages/search_panel/video/controller.dart';
import 'package:PiliPlus/pages/search_panel/video/widgets/search_video_card_v.dart';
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

  /// 仅当默认横向卡片布局为单列（屏幕宽度 <= Grid.smallCardWidth * 2）时允许切换为多列竖卡；
  /// 宽屏/横屏/桌面拉宽后自动隐藏切换按钮并恢复原生多列横向视频卡片。
  bool _isSingleColumnWidth(BuildContext context) =>
      MediaQuery.sizeOf(context).width <= Grid.smallCardWidth * 2;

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
              if (!Pref.qualityBadgeEnabled) return const SizedBox.shrink();
              final state = controller.loadingState.value;
              final loadedList = state is Success<List<SearchVideoItemModel>?>
                  ? (state.response ?? const <SearchVideoItemModel>[])
                  : const <SearchVideoItemModel>[];
              final counts = controller.computeQualityCounts(loadedList);
              final selectedKey = controller.selectedQualityKey.value;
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
                          ? selectedKey == null
                          : selectedKey == opt.key;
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
                                      .withValues(
                                        alpha: hasItems ? 0.55 : 0.25,
                                      ),
                            borderRadius: BorderRadius.circular(14),
                            border: isSelected
                                ? Border.all(
                                    color: colorScheme.primary.withValues(
                                      alpha: 0.45,
                                    ),
                                    width: 0.8,
                                  )
                                : null,
                          ),
                          alignment: Alignment.center,
                          child: QualityBadge.buildLabelText(
                            opt.label,
                            suffix: ' ($count)',
                            maxLines: 1,
                            baseStyle: TextStyle(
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
    final showQualityBadge = Pref.qualityBadgeEnabled;
    final selectedKey = controller.selectedQualityKey.value;
    final List<SearchVideoItemModel> displayList =
        (showQualityBadge && selectedKey != null)
        ? list.where((item) {
            return controller.evalQualityFor(item)?.quadrant.className ==
                selectedKey;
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

    Widget buildCalmPlaceholder() => ColoredBox(
      color: colorScheme.onInverseSurface.withValues(alpha: 0.35),
    );
    final itemKeys = <Key, int>{};
    for (int i = 0; i < displayList.length; i++) {
      itemKeys[ValueKey(_itemWidgetKey(displayList[i], i))] = i;
    }

    final isGrid = _isSingleColumnWidth(context) && controller.isGridMode.value;
    if (isGrid) {
      final vDelegate = SliverGridDelegateWithExtentAndRatio(
        mainAxisSpacing: Style.cardSpace,
        crossAxisSpacing: Style.cardSpace,
        maxCrossAxisExtent: Pref.recommendCardWidth,
        childAspectRatio: Style.aspectRatio,
        mainAxisExtent: MediaQuery.textScalerOf(context).scale(90),
      );
      return SliverPadding(
        padding: const EdgeInsets.symmetric(
          horizontal: Style.safeSpace,
          vertical: Style.cardSpace,
        ),
        sliver: SliverGrid.builder(
          key: const ValueKey('search_video_grid'),
          gridDelegate: vDelegate,
          itemBuilder: (context, index) {
            if (index == displayList.length - 1) {
              controller.onLoadMore();
            }
            final item = displayList[index];
            final card = SearchVideoCardV(
              videoItem: item,
              imagePlaceholder: buildCalmPlaceholder,
              qualityBadge: showQualityBadge
                  ? QualityBadge.fromResult(controller.evalQualityFor(item))
                  : null,
              onRemove: () => controller.loadingState
                ..value.data?.remove(item)
                ..refresh(),
            );
            return _DimmedVideoCard(
              key: ValueKey(_itemWidgetKey(item, index)),
              dimmed: controller.isVideoDimmed(item),
              child: card,
            );
          },
          findChildIndexCallback: (key) => itemKeys[key],
          itemCount: displayList.length,
        ),
      );
    }

    return SliverGrid.builder(
      key: const ValueKey('search_video_list'),
      gridDelegate: gridDelegate,
      itemBuilder: (context, index) {
        if (index == displayList.length - 1) {
          controller.onLoadMore();
        }
        final item = displayList[index];
        final card = VideoCardH(
          videoItem: item,
          imagePlaceholder: buildCalmPlaceholder,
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
        return _DimmedVideoCard(
          key: ValueKey(_itemWidgetKey(item, index)),
          dimmed: controller.isVideoDimmed(item),
          child: card,
        );
      },
      findChildIndexCallback: (key) => itemKeys[key],
      itemCount: displayList.length,
    );
  }

  String _itemWidgetKey(SearchVideoItemModel item, int fallbackIndex) {
    final unique = SearchVideoController.videoUniqueKey(item);
    if (unique.isNotEmpty) return 'search_$unique';
    return 'search_idx_$fallbackIndex';
  }

  @override
  Widget get buildLoading {
    if (_isSingleColumnWidth(context) && controller.isGridMode.value) {
      final vDelegate = SliverGridDelegateWithExtentAndRatio(
        mainAxisSpacing: Style.cardSpace,
        crossAxisSpacing: Style.cardSpace,
        maxCrossAxisExtent: Pref.recommendCardWidth,
        childAspectRatio: Style.aspectRatio,
        mainAxisExtent: MediaQuery.textScalerOf(context).scale(90),
      );
      return SliverPadding(
        padding: const EdgeInsets.symmetric(
          horizontal: Style.safeSpace,
          vertical: Style.cardSpace,
        ),
        sliver: SliverGrid(
          gridDelegate: vDelegate,
          delegate: const SliverSingleChildDelegate(
            count: 10,
            child: VideoCardVSkeleton(),
          ),
        ),
      );
    }
    return gridSkeleton;
  }
}

/// 虚化显示效果（基于脚本 `.bili-cleaner-dimmed` 适配移动端可读性）：
/// 常态 opacity 0.36 + grayscale(85%) contrast(85%)，桌面端悬停或移动端触摸按住时原地平滑恢复清晰；
/// 非虚化态直接透传 [child]，不引入额外 ColorFiltered 图层开销，并保持外层节点 Key 稳定。
class _DimmedVideoCard extends StatefulWidget {
  final Widget child;
  final bool dimmed;

  const _DimmedVideoCard({
    super.key,
    required this.child,
    this.dimmed = true,
  });

  @override
  State<_DimmedVideoCard> createState() => _DimmedVideoCardState();
}

class _DimmedVideoCardState extends State<_DimmedVideoCard> {
  // W3C CSS grayscale(85%) + contrast(85%) 组合色彩矩阵
  static const ColorFilter _dimmedColorFilter = ColorFilter.matrix(<double>[
    0.2811,
    0.5167,
    0.0522,
    0,
    19.125,
    0.1807,
    0.6442,
    0.0522,
    0,
    19.125,
    0.1807,
    0.5167,
    0.1797,
    0,
    19.125,
    0,
    0,
    0,
    1,
    0,
  ]);

  // 透传滤镜：保持 ColorFiltered 节点始终留在 Widget 树中，避免触摸切换时重建子树打断 InkWell 点击手势
  static const ColorFilter _identityColorFilter = ColorFilter.mode(
    Colors.transparent,
    BlendMode.dst,
  );

  bool _hovered = false;
  bool _pressed = false;

  bool get _isRevealed => _hovered || _pressed;

  @override
  void didUpdateWidget(covariant _DimmedVideoCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.dimmed && !widget.dimmed) {
      _hovered = false;
      _pressed = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.dimmed) {
      return widget.child;
    }
    final revealed = _isRevealed;
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) {
        if (!_pressed) setState(() => _pressed = true);
      },
      onPointerUp: (_) {
        if (_pressed) setState(() => _pressed = false);
      },
      onPointerCancel: (_) {
        if (_pressed) setState(() => _pressed = false);
      },
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: AnimatedOpacity(
          duration: const Duration(milliseconds: 250),
          curve: Curves.ease,
          opacity: revealed ? 0.95 : 0.36,
          child: ColorFiltered(
            colorFilter: revealed ? _identityColorFilter : _dimmedColorFilter,
            child: widget.child,
          ),
        ),
      ),
    );
  }
}
