import 'package:PiliPlus/bili_feed/model/bili_feed_channel.dart';
import 'package:PiliPlus/bili_feed/page/bili_feed_controller.dart';
import 'package:PiliPlus/bili_feed/page/bili_feed_view.dart';
import 'package:PiliPlus/common/style.dart';
import 'package:PiliPlus/common/widgets/gesture/horizontal_drag_gesture_recognizer.dart';
import 'package:PiliPlus/common/widgets/scroll_physics.dart'
    show tabBarScrollPhysics;
import 'package:PiliPlus/pages/home/controller.dart';
import 'package:PiliPlus/utils/feed_back.dart';
import 'package:flutter/gestures.dart'
    show Drag, HorizontalDragGestureRecognizer;
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

/// 一级选推分组承载页：
/// - 在视频流上方直接叠放顶部通栏半透明二级子 Tab 栏（文字 + 下划线指示器，不留顶部 padding）；
/// - 与子频道左下角悬浮胶囊共用 [_floatingVisible]，实现上滑同步隐藏、下拉/回顶同步浮现；
/// - 组内支持左右手势滑切子频道，滑到最左/最右端继续拖时无缝接力给外层一级 `TabBarView`。
class BiliFeedGroupPage extends StatefulWidget {
  final String groupId;
  final List<BiliFeedChannel> channels;

  const BiliFeedGroupPage({
    super.key,
    required this.groupId,
    required this.channels,
  });

  @override
  State<BiliFeedGroupPage> createState() => _BiliFeedGroupPageState();
}

class _BiliFeedGroupPageState extends State<BiliFeedGroupPage>
    with AutomaticKeepAliveClientMixin, TickerProviderStateMixin {
  late TabController _subTabController;
  late PageController _subPageController;
  final ValueNotifier<bool> _floatingVisible = ValueNotifier<bool>(true);

  int _activeIndex = 0;
  int _selectedIndexBeforeTap = -1;
  int _pageAnimSeq = 0;
  bool _isActive = true;
  bool _isSyncingFromPage = false;
  bool _isSyncingFromHome = false;
  Worker? _subChannelWorker;

  @override
  bool get wantKeepAlive => true;

  HomeController? get _homeController =>
      Get.isRegistered<HomeController>() ? Get.find<HomeController>() : null;

  int _resolveInitialIndex() {
    if (widget.channels.isEmpty) return 0;
    final desiredId =
        _homeController?.activeSubChannelByGroupId[widget.groupId];
    if (desiredId != null) {
      final idx = widget.channels.indexWhere((c) => c.id == desiredId);
      if (idx >= 0) return idx;
    }
    return 0;
  }

  @override
  void initState() {
    super.initState();
    _activeIndex = _resolveInitialIndex();
    _subTabController = TabController(
      initialIndex: _activeIndex,
      length: widget.channels.length,
      vsync: this,
    );
    _subPageController = PageController(initialPage: _activeIndex);

    final homeCtr = _homeController;
    if (homeCtr != null && widget.channels.isNotEmpty) {
      final initialChannelId = widget.channels[_activeIndex].id;
      if (homeCtr.activeSubChannelByGroupId[widget.groupId] !=
          initialChannelId) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          homeCtr.setActiveSubChannel(widget.groupId, initialChannelId);
        });
      }
      _subChannelWorker = ever<Map<String, String>>(
        homeCtr.activeSubChannelByGroupId,
        _onExternalSubChannelChanged,
      );
    }
  }

  @override
  void activate() {
    super.activate();
    _isActive = true;
  }

  @override
  void deactivate() {
    _isActive = false;
    super.deactivate();
  }

  void _onExternalSubChannelChanged(Map<String, String> map) {
    if (!mounted || !_isActive || _isSyncingFromHome || widget.channels.isEmpty) {
      return;
    }
    final targetId = map[widget.groupId];
    if (targetId == null) return;
    final targetIdx = widget.channels.indexWhere((c) => c.id == targetId);
    if (targetIdx < 0 || targetIdx == _activeIndex) return;
    _activeIndex = targetIdx;
    _floatingVisible.value = true;
    if (_subTabController.index != targetIdx) {
      _subTabController.index = targetIdx;
    }
    if (_subPageController.positions.length == 1) {
      _isSyncingFromPage = true;
      _subPageController.jumpToPage(targetIdx);
      _isSyncingFromPage = false;
    }
  }

  @override
  void didUpdateWidget(covariant BiliFeedGroupPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldIds = oldWidget.channels.map((c) => c.id).toList();
    final newIds = widget.channels.map((c) => c.id).toList();
    final idsChanged =
        oldIds.length != newIds.length ||
        [
          for (int i = 0; i < oldIds.length; i++) oldIds[i] != newIds[i],
        ].any((diff) => diff);

    if (!idsChanged) return;

    final prevActiveId =
        (_activeIndex >= 0 && _activeIndex < oldWidget.channels.length)
        ? oldWidget.channels[_activeIndex].id
        : null;
    int nextIndex = _resolveInitialIndex();
    if (prevActiveId != null) {
      final preservedIdx = widget.channels.indexWhere(
        (c) => c.id == prevActiveId,
      );
      if (preservedIdx >= 0) {
        nextIndex = preservedIdx;
      }
    }
    nextIndex = widget.channels.isEmpty
        ? 0
        : nextIndex.clamp(0, widget.channels.length - 1);

    final oldTabCtr = _subTabController;
    final oldPageCtr = _subPageController;
    _activeIndex = nextIndex;
    _subTabController = TabController(
      initialIndex: nextIndex,
      length: widget.channels.length,
      vsync: this,
    );
    _subPageController = PageController(initialPage: nextIndex);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      oldTabCtr.dispose();
      oldPageCtr.dispose();
      if (mounted && widget.channels.isNotEmpty) {
        _syncActiveSubChannelToHome(widget.channels[_activeIndex].id);
      }
    });
  }

  void _syncActiveSubChannelToHome(String channelId) {
    final homeCtr = _homeController;
    if (homeCtr == null) return;
    _isSyncingFromHome = true;
    try {
      homeCtr.setActiveSubChannel(widget.groupId, channelId);
    } finally {
      _isSyncingFromHome = false;
    }
  }

  void _onPageChanged(int index) {
    if (_isSyncingFromPage || index < 0 || index >= widget.channels.length) {
      return;
    }
    _activeIndex = index;
    _floatingVisible.value = true;
    if (_subTabController.index != index) {
      _subTabController.animateTo(index);
    }
    _syncActiveSubChannelToHome(widget.channels[index].id);
  }

  void _onSubTabTap(int index) {
    feedBack();
    final isTapCurrent = index == _selectedIndexBeforeTap;
    _selectedIndexBeforeTap = -1;
    if (index < 0 || index >= widget.channels.length) return;
    if (isTapCurrent) {
      final tag = 'curated_${widget.channels[index].id}';
      if (Get.isRegistered<BiliFeedController>(tag: tag)) {
        Get.find<BiliFeedController>(tag: tag).animateToTop();
      }
      _floatingVisible.value = true;
      return;
    }
    _activeIndex = index;
    _floatingVisible.value = true;
    _syncActiveSubChannelToHome(widget.channels[index].id);
    if (_subPageController.positions.length == 1) {
      final seq = ++_pageAnimSeq;
      _isSyncingFromPage = true;
      _subPageController
          .animateToPage(
            index,
            duration: const Duration(milliseconds: 240),
            curve: Curves.easeOutCubic,
          )
          .whenComplete(() {
            if (_pageAnimSeq == seq) {
              _isSyncingFromPage = false;
            }
          });
    }
  }

  @override
  void dispose() {
    _subChannelWorker?.dispose();
    _subTabController.dispose();
    _subPageController.dispose();
    _floatingVisible.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    if (widget.channels.isEmpty) {
      return const SizedBox.shrink();
    }
    final colorScheme = ColorScheme.of(context);
    return Stack(
      children: [
        _NestedOverscrollPageView(
          controller: _subPageController,
          itemCount: widget.channels.length,
          onPageChanged: _onPageChanged,
          findChildIndexCallback: (Key key) {
            if (key is ValueKey<String>) {
              final idx = widget.channels.indexWhere(
                (c) => 'curated_sub_${widget.groupId}_${c.id}' == key.value,
              );
              return idx >= 0 ? idx : null;
            }
            return null;
          },
          itemBuilder: (context, index) {
            final channel = widget.channels[index];
            return BiliFeedPage(
              key: ValueKey('curated_sub_${widget.groupId}_${channel.id}'),
              channelId: channel.id,
              groupId: widget.groupId,
              sharedFloatingBarNotifier: _floatingVisible,
            );
          },
        ),
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: ValueListenableBuilder<bool>(
            valueListenable: _floatingVisible,
            builder: (context, visible, child) {
              return IgnorePointer(
                ignoring: !visible,
                child: AnimatedSlide(
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.easeOutCubic,
                  offset: visible ? Offset.zero : const Offset(0, -1.05),
                  child: AnimatedOpacity(
                    duration: const Duration(milliseconds: 180),
                    opacity: visible ? 1 : 0,
                    child: child,
                  ),
                ),
              );
            },
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: colorScheme.surface.withValues(alpha: 0.88),
                border: Border(
                  bottom: BorderSide(
                    width: 0.5,
                    color: colorScheme.outlineVariant.withValues(alpha: 0.35),
                  ),
                ),
              ),
              child: Listener(
                behavior: HitTestBehavior.translucent,
                onPointerDown: (_) =>
                    _selectedIndexBeforeTap = _subTabController.index,
                child: TabBar(
                  controller: _subTabController,
                  tabs: widget.channels
                      .map((c) => Tab(height: 36, text: c.name))
                      .toList(),
                  isScrollable: true,
                  tabAlignment: TabAlignment.start,
                  dividerColor: Colors.transparent,
                  dividerHeight: 0,
                  splashBorderRadius: Style.mdRadius,
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  labelPadding: const EdgeInsets.symmetric(horizontal: 12),
                  onTap: _onSubTabTap,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

enum _NestedDragTarget { none, inner, outer }

/// 支持边界无缝穿透的嵌套水平翻页容器：
/// - 在二级页面内部左右拖动时驱动内层 [PageView]；
/// - 滑到最左/最右边界后继续向边界外拖动时，无需抬手直接将拖动接力给外层一级 `TabBarView` 的水平 `ScrollPosition`。
class _NestedOverscrollPageView extends StatefulWidget {
  final PageController controller;
  final int itemCount;
  final ValueChanged<int> onPageChanged;
  final ChildIndexGetter? findChildIndexCallback;
  final IndexedWidgetBuilder itemBuilder;

  const _NestedOverscrollPageView({
    required this.controller,
    required this.itemCount,
    required this.onPageChanged,
    this.findChildIndexCallback,
    required this.itemBuilder,
  });

  @override
  State<_NestedOverscrollPageView> createState() =>
      _NestedOverscrollPageViewState();
}

class _NestedOverscrollPageViewState extends State<_NestedOverscrollPageView> {
  static const double _edgeEpsilon = 0.5;

  ScrollPosition? _outerPosition;
  Drag? _activeDrag;
  _NestedDragTarget _activeTarget = _NestedDragTarget.none;

  void _handleDragStart(DragStartDetails details) {
    _activeDrag = null;
    _activeTarget = _NestedDragTarget.none;
    _outerPosition = Scrollable.maybeOf(context, axis: Axis.horizontal)?.position;

    if (widget.itemCount <= 1) {
      _startOuterDrag(details);
    }
  }

  bool _canInnerConsume(double delta) {
    if (widget.itemCount <= 1 || !widget.controller.hasClients) return false;
    final pos = widget.controller.position;
    if (delta > 0) {
      // 向右拖（前往上一页）：尚未到达最左端
      return pos.pixels > pos.minScrollExtent + _edgeEpsilon;
    }
    if (delta < 0) {
      // 向左拖（前往下一页）：尚未到达最右端
      return pos.pixels < pos.maxScrollExtent - _edgeEpsilon;
    }
    return true;
  }

  void _startInnerDrag(DragStartDetails details) {
    if (!widget.controller.hasClients) return;
    _activeTarget = _NestedDragTarget.inner;
    _activeDrag = widget.controller.position.drag(details, _onDragCanceled);
  }

  void _startOuterDrag(DragStartDetails details) {
    final outer = _outerPosition;
    if (outer == null) return;
    _activeTarget = _NestedDragTarget.outer;
    _activeDrag = outer.drag(details, _onDragCanceled);
  }

  void _onDragCanceled() {
    _activeDrag = null;
    _activeTarget = _NestedDragTarget.none;
  }

  void _handleDragUpdate(DragUpdateDetails details) {
    final dx = details.primaryDelta ?? details.delta.dx;
    if (dx == 0) return;

    if (_activeTarget == _NestedDragTarget.none) {
      final start = DragStartDetails(
        sourceTimeStamp: details.sourceTimeStamp,
        globalPosition: details.globalPosition,
        localPosition: details.localPosition,
      );
      if (_canInnerConsume(dx)) {
        _startInnerDrag(start);
      } else {
        _startOuterDrag(start);
      }
      _activeDrag?.update(details);
      return;
    }

    if (_activeTarget == _NestedDragTarget.inner &&
        !_canInnerConsume(dx) &&
        _outerPosition != null) {
      // 内层已触及最左或最右边界且手指继续向外拖：平滑结束内层拖动并无抬手接力给外层一级 Tab
      final prevDrag = _activeDrag;
      _activeDrag = null;
      _activeTarget = _NestedDragTarget.none;
      prevDrag?.end(DragEndDetails());

      _startOuterDrag(
        DragStartDetails(
          sourceTimeStamp: details.sourceTimeStamp,
          globalPosition: details.globalPosition,
          localPosition: details.localPosition,
        ),
      );
      _activeDrag?.update(details);
      return;
    }

    _activeDrag?.update(details);
  }

  void _handleDragEnd(DragEndDetails details) {
    final drag = _activeDrag;
    _activeDrag = null;
    _activeTarget = _NestedDragTarget.none;
    drag?.end(details);
  }

  void _handleDragCancel() {
    final drag = _activeDrag;
    _activeDrag = null;
    _activeTarget = _NestedDragTarget.none;
    drag?.cancel();
  }

  @override
  void dispose() {
    _activeDrag?.cancel();
    _activeDrag = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RawGestureDetector(
      behavior: HitTestBehavior.translucent,
      gestures: <Type, GestureRecognizerFactory>{
        HorizontalDragGestureRecognizer:
            GestureRecognizerFactoryWithHandlers<
              HorizontalDragGestureRecognizer
            >(
              () => CustomHorizontalDragGestureRecognizer(debugOwner: this),
              (instance) {
                instance
                  ..onStart = _handleDragStart
                  ..onUpdate = _handleDragUpdate
                  ..onEnd = _handleDragEnd
                  ..onCancel = _handleDragCancel;
              },
            ),
      },
      child: PageView.builder(
        controller: widget.controller,
        // 水平手势由外层 RawGestureDetector 统一协调，保留 tabBarScrollPhysics 的物理回弹曲线供 drag 驱动
        physics: const NeverScrollableScrollPhysics(
          parent: tabBarScrollPhysics,
        ),
        itemCount: widget.itemCount,
        onPageChanged: widget.onPageChanged,
        findChildIndexCallback: widget.findChildIndexCallback,
        itemBuilder: widget.itemBuilder,
      ),
    );
  }
}
