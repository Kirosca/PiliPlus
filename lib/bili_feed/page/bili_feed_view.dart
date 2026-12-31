import 'dart:async';

import 'package:PiliPlus/bili_feed/model/bili_feed_rule.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_video_item.dart';
import 'package:PiliPlus/bili_feed/model/bili_quality_video_data.dart';
import 'package:PiliPlus/bili_feed/page/bili_feed_controller.dart';
import 'package:PiliPlus/bili_feed/page/bili_feed_hub_view.dart';
import 'package:PiliPlus/bili_feed/page/bili_feed_setting_view.dart';
import 'package:PiliPlus/bili_feed/page/bili_quality_setting_view.dart';
import 'package:PiliPlus/models/common/home_tab_type.dart';
import 'package:PiliPlus/common/skeleton/video_card_h.dart';
import 'package:PiliPlus/common/skeleton/video_card_v.dart';
import 'package:PiliPlus/common/sliver_single_child_delegate.dart';
import 'package:PiliPlus/common/style.dart';
import 'package:PiliPlus/common/widgets/flutter/refresh_indicator.dart';
import 'package:PiliPlus/common/widgets/loading_widget/http_error.dart';
import 'package:PiliPlus/common/widgets/video_card/quality_badge.dart';
import 'package:PiliPlus/common/widgets/video_card/video_card_h.dart';
import 'package:PiliPlus/common/widgets/video_card/video_card_v.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/pages/home/controller.dart';
import 'package:PiliPlus/pages/main/controller.dart';
import 'package:PiliPlus/pages/search_panel/video/widgets/video_search_filter_sheet.dart';
import 'package:PiliPlus/utils/extension/get_ext.dart';
import 'package:PiliPlus/utils/grid.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

/// 选推信息流卡片样式全局响应状态（顶部/侧栏模式共用，切换时所有已挂载频道即时生效）
abstract final class BiliFeedLayoutPrefs {
  static final RxBool horizontalCard = Pref.curatedFeedHorizontalCard.obs;

  static void setHorizontalCard(bool value) {
    GStorage.setting.put(SettingBoxKey.curatedFeedHorizontalCard, value);
    if (horizontalCard.value != value) {
      horizontalCard.value = value;
    }
  }

  static void syncFromStorage() {
    final stored = Pref.curatedFeedHorizontalCard;
    if (horizontalCard.value != stored) {
      horizontalCard.value = stored;
    }
  }
}

/// 选推信息流页面（挂载于首页「选推」Tab，支持按 [channelId] 实例化多个独立频道）
class BiliFeedPage extends StatefulWidget {
  final String channelId;
  final bool isSidebarMode;

  const BiliFeedPage({
    super.key,
    this.channelId = BiliFeedStorage.defaultChannelId,
    this.isSidebarMode = false,
  });

  @override
  State<BiliFeedPage> createState() => _BiliFeedPageState();
}

class _BiliFeedPageState extends State<BiliFeedPage>
    with AutomaticKeepAliveClientMixin, SingleTickerProviderStateMixin {
  /// 仅保活当前 Tab 及左右相邻 2 个 Tab 的控制器，其余远端频道自动回收（切回时由 100 条本地缓存秒开）
  static const int _keepAliveRadius = 2;

  /// 长按刷新按钮起动延迟（避免普通单击时顶部环形条闪现）
  static const Duration _kLongPressDelay = Duration(milliseconds: 150);

  /// 长按蓄力画满一圈的时长（与起动延迟合计 1 秒）
  static const Duration _kLongPressFillDuration = Duration(milliseconds: 850);

  /// 中途松手或触发后环形条回缩收起时长
  static const Duration _kLongPressReverseDuration = Duration(
    milliseconds: 150,
  );

  /// 切入空选推 Tab 时的首屏请求防抖时长（快速划过多个 Tab 时不触发无效排队）
  static const Duration _kActiveTabLoadDebounce = Duration(milliseconds: 180);

  /// 本地过滤后若连续多批自动加载均未产生新的可见卡片，上限后停止自动循环改由底部手动按钮触发
  static const int _maxConsecutiveZeroGrowthAutoLoads = 2;

  String get _controllerTag => 'curated_${widget.channelId}';

  late final BiliFeedController controller = Get.putOrFind(
    () => BiliFeedController(
      channelId: widget.channelId,
      deferInitialLoadUntilActive: Get.isRegistered<HomeController>(),
    ),
    tag: _controllerTag,
  );

  bool _shouldKeepAlive = true;
  int _latestDisplayCount = 0;
  int _lastAutoLoadDisplayCount = -1;
  int _consecutiveZeroGrowthAutoLoads = 0;
  Worker? _tabIndexWorker;
  Worker? _tabsRevWorker;
  Worker? _hubTabIndexWorker;
  Worker? _hubRevWorker;
  Worker? _capsuleRefreshingWorker;
  Timer? _activeLoadDebounceTimer;
  final ValueNotifier<bool> _showFloatingBar = ValueNotifier<bool>(true);

  final GlobalKey _refreshBtnKey = GlobalKey();
  Timer? _longPressDelayTimer;
  int? _holdPointer;
  bool _suppressNextTap = false;
  late final AnimationController _reloadHoldController = AnimationController(
    vsync: this,
    duration: _kLongPressFillDuration,
    reverseDuration: _kLongPressReverseDuration,
    // 防止系统开启「减少动态效果」/ 关闭动画缩放时 850ms 蓄力被 0ms 跳过
    animationBehavior: AnimationBehavior.preserve,
  )..addStatusListener(_onReloadHoldStatusChanged);

  @override
  void initState() {
    super.initState();
    _shouldKeepAlive = _computeShouldKeepAlive();
    if (Get.isRegistered<HomeController>()) {
      final homeCtr = Get.find<HomeController>();
      _tabIndexWorker = ever(homeCtr.activeTabIndex, (_) => _syncKeepAlive());
      _tabsRevWorker = ever(homeCtr.tabsRevision, (_) => _syncKeepAlive());
    }
    if (widget.isSidebarMode && Get.isRegistered<BiliFeedHubController>()) {
      final hubCtr = Get.find<BiliFeedHubController>();
      _hubTabIndexWorker = ever(hubCtr.activeTabIndex, (_) => _syncKeepAlive());
      _hubRevWorker = ever(hubCtr.channelsRevision, (_) => _syncKeepAlive());
    }
    _capsuleRefreshingWorker = ever<bool>(
      controller.isCapsuleRefreshing,
      (refreshing) {
        if (refreshing) _cancelReloadHold();
      },
    );
    _syncActiveTabLoadState();
  }

  bool _isCurrentActiveTab() {
    if (widget.isSidebarMode) {
      if (Get.isRegistered<HomeController>()) {
        final homeCtr = Get.find<HomeController>();
        final homeIdx = homeCtr.activeTabIndex.value;
        final onCuratedTab =
            homeIdx >= 0 &&
            homeIdx < homeCtr.tabEntries.length &&
            homeCtr.tabEntries[homeIdx].type == HomeTabType.curated;
        if (!onCuratedTab) return false;
      }
      if (Get.isRegistered<BiliFeedHubController>()) {
        return Get.find<BiliFeedHubController>().activeChannelId ==
            widget.channelId;
      }
      return true;
    }
    if (!Get.isRegistered<HomeController>()) return true;
    final homeCtr = Get.find<HomeController>();
    final myIdx = homeCtr.tabEntries.indexWhere(
      (e) => e.channelId == widget.channelId,
    );
    if (myIdx < 0) return false;
    return myIdx == homeCtr.activeTabIndex.value;
  }

  void _resetAutoLoadGuard() {
    _lastAutoLoadDisplayCount = -1;
    _consecutiveZeroGrowthAutoLoads = 0;
  }

  void _triggerAutoLoadMore() {
    if (!mounted ||
        controller.isClosed ||
        !_isCurrentActiveTab() ||
        !controller.hasMore.value ||
        controller.isLoading) {
      return;
    }
    if (_lastAutoLoadDisplayCount == _latestDisplayCount) {
      if (_consecutiveZeroGrowthAutoLoads >=
          _maxConsecutiveZeroGrowthAutoLoads) {
        return;
      }
      _consecutiveZeroGrowthAutoLoads++;
    } else {
      _lastAutoLoadDisplayCount = _latestDisplayCount;
      _consecutiveZeroGrowthAutoLoads = 1;
    }
    controller.onLoadMore();
  }

  void _syncActiveTabLoadState() {
    if (!Get.isRegistered<HomeController>()) return;
    if (_isCurrentActiveTab()) {
      if (controller.needReload) {
        _activeLoadDebounceTimer?.cancel();
        _activeLoadDebounceTimer = null;
        controller.needReload = false;
        _resetAutoLoadGuard();
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || controller.isClosed || !_isCurrentActiveTab()) return;
          controller.onReload();
        });
        return;
      }
      if (controller.deferInitialLoadUntilActive &&
          controller.items.isEmpty &&
          controller.hasEnabledRules.value) {
        _activeLoadDebounceTimer?.cancel();
        _activeLoadDebounceTimer = Timer(_kActiveTabLoadDebounce, () {
          _activeLoadDebounceTimer = null;
          if (!mounted || controller.isClosed || !_isCurrentActiveTab()) return;
          controller.triggerInitialLoadIfNeeded();
        });
      } else if (controller.items.isNotEmpty &&
          controller.hasMore.value &&
          !controller.isLoading &&
          controller.scrollController.hasClients &&
          controller.scrollController.position.extentAfter <= 300) {
        _resetAutoLoadGuard();
        _activeLoadDebounceTimer?.cancel();
        _activeLoadDebounceTimer = Timer(_kActiveTabLoadDebounce, () {
          _activeLoadDebounceTimer = null;
          if (!mounted ||
              controller.isClosed ||
              !_isCurrentActiveTab() ||
              !controller.hasMore.value ||
              controller.isLoading) {
            return;
          }
          if (controller.scrollController.hasClients &&
              controller.scrollController.position.extentAfter <= 300) {
            controller.onLoadMore();
          }
        });
      }
    } else {
      _activeLoadDebounceTimer?.cancel();
      _activeLoadDebounceTimer = null;
      controller.cancelPendingOnTabInactive();
    }
  }

  bool _computeShouldKeepAlive() {
    if (widget.isSidebarMode) {
      if (!Get.isRegistered<BiliFeedHubController>()) return true;
      final hubCtr = Get.find<BiliFeedHubController>();
      final myIdx = hubCtr.channels.indexWhere((c) => c.id == widget.channelId);
      if (myIdx < 0) return false;
      return (myIdx - hubCtr.activeTabIndex.value).abs() <= _keepAliveRadius;
    }
    if (!Get.isRegistered<HomeController>()) return true;
    final homeCtr = Get.find<HomeController>();
    final myIdx = homeCtr.tabEntries.indexWhere(
      (e) => e.channelId == widget.channelId,
    );
    if (myIdx < 0) return false;
    return (myIdx - homeCtr.activeTabIndex.value).abs() <= _keepAliveRadius;
  }

  void _syncKeepAlive() {
    final next = _computeShouldKeepAlive();
    if (next != _shouldKeepAlive) {
      _shouldKeepAlive = next;
      updateKeepAlive();
    }
    _syncActiveTabLoadState();
  }

  @override
  void dispose() {
    _activeLoadDebounceTimer?.cancel();
    _longPressDelayTimer?.cancel();
    _reloadHoldController.removeStatusListener(_onReloadHoldStatusChanged);
    _reloadHoldController.dispose();
    _capsuleRefreshingWorker?.dispose();
    _tabIndexWorker?.dispose();
    _tabsRevWorker?.dispose();
    _hubTabIndexWorker?.dispose();
    _hubRevWorker?.dispose();
    _showFloatingBar.dispose();
    // 离开保活窗口被释放时同步回收对应频道控制器，控制无限频道场景下的内存占用
    if (!_shouldKeepAlive &&
        Get.isRegistered<BiliFeedController>(tag: _controllerTag)) {
      Get.delete<BiliFeedController>(tag: _controllerTag, force: true);
    }
    super.dispose();
  }

  /// 在保活窗口内保持 Tab 页签切换时滚动位置与列表状态不被销毁
  @override
  bool get wantKeepAlive => _shouldKeepAlive;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    // 若规则在后台/设置页发生过修改且当前为激活 Tab，则在帧绘制后触发重载；
    // 离屏保活 Tab 保留 needReload 标记，待切入激活时在 _syncActiveTabLoadState 中再触发。
    if (controller.needReload && _isCurrentActiveTab()) {
      controller.needReload = false;
      _resetAutoLoadGuard();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || controller.isClosed || !_isCurrentActiveTab()) return;
        controller.onReload();
      });
    }
    final colorScheme = ColorScheme.of(context);
    return Stack(
      children: [
        Obx(() {
          final useHorizontalCard = BiliFeedLayoutPrefs.horizontalCard.value;
          return Container(
            clipBehavior: .hardEdge,
            margin: useHorizontalCard
                ? EdgeInsets.zero
                : widget.isSidebarMode
                ? const EdgeInsets.only(left: 4, right: Style.safeSpace)
                : const EdgeInsets.symmetric(horizontal: Style.safeSpace),
            decoration: const BoxDecoration(
              borderRadius: Style.mdRadius,
            ),
            // 下拉刷新容器，绑定 refreshKey 以支持 showRefresh() 顶部转圈动画
            child: refreshIndicator(
              key: controller.refreshKey,
              onRefresh: () {
                _resetAutoLoadGuard();
                return controller.onRefresh();
              },
              child: NotificationListener<ScrollUpdateNotification>(
                onNotification: _onScrollUpdate,
                child: CustomScrollView(
                  controller: controller.scrollController,
                  // 即使内容不足一屏也允许下拉手势触发刷新
                  physics: const AlwaysScrollableScrollPhysics(),
                  slivers: [
                    SliverPadding(
                      padding: const .only(top: Style.cardSpace),
                      // 监听 controller.loadingState 与品质开关变化，自动切换骨架屏 / 列表 / 错误视图
                      sliver: Obx(() {
                        BiliQualityPrefs.version.value;
                        return _buildBody(
                          colorScheme,
                          controller.loadingState.value,
                          onlyCurated: controller.onlyCuratedQuality.value,
                          minDurationMinutes:
                              controller.minDurationMinutes.value,
                          hasEnabledRules: controller.hasEnabledRules.value,
                          useHorizontalCard: useHorizontalCard,
                        );
                      }),
                    ),
                    SliverToBoxAdapter(
                      child: Obx(() => _buildFooter(colorScheme)),
                    ),
                  ],
                ),
              ),
            ),
          );
        }),
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: _buildTopRefreshDisc(colorScheme),
        ),
        Positioned(
          left: Style.safeSpace + 8,
          bottom: _resolveFloatingBottomOffset(context),
          child: Obx(() {
            if (!controller.hasEnabledRules.value) {
              return const SizedBox.shrink();
            }
            return ValueListenableBuilder<bool>(
              valueListenable: _showFloatingBar,
              builder: (context, visible, child) {
                return IgnorePointer(
                  ignoring: !visible,
                  child: AnimatedSlide(
                    duration: const Duration(milliseconds: 200),
                    curve: Curves.easeOutCubic,
                    offset: visible ? Offset.zero : const Offset(0, 1.25),
                    child: AnimatedOpacity(
                      duration: const Duration(milliseconds: 180),
                      opacity: visible ? 1 : 0,
                      child: child,
                    ),
                  ),
                );
              },
              child: _buildFloatingToolbar(colorScheme),
            );
          }),
        ),
      ],
    );
  }

  bool _onScrollUpdate(ScrollUpdateNotification notification) {
    if (notification.metrics.axis != Axis.vertical) return false;
    final delta = notification.scrollDelta ?? 0;
    if (notification.metrics.pixels <= 24) {
      if (!_showFloatingBar.value) _showFloatingBar.value = true;
    } else if (delta > 6) {
      if (_showFloatingBar.value) _showFloatingBar.value = false;
    } else if (delta < -6) {
      if (!_showFloatingBar.value) _showFloatingBar.value = true;
    }
    if (delta > 0 &&
        notification.metrics.extentAfter <= 240 &&
        controller.hasMore.value &&
        !controller.isLoading &&
        _isCurrentActiveTab()) {
      _triggerAutoLoadMore();
    }
    return false;
  }

  /// 计算左下角悬浮胶囊的底部避让距离：精确匹配三种手机底栏高度，桌面/侧边栏模式贴近底边
  double _resolveFloatingBottomOffset(BuildContext context) {
    final safeBottom = MediaQuery.viewPaddingOf(context).bottom;
    if (Get.isRegistered<MainController>()) {
      final mainCtr = Get.find<MainController>();
      if (mainCtr.useBottomNav && mainCtr.navigationBars.length > 1) {
        final double navHeight;
        if (mainCtr.floatingNavBar) {
          navHeight = 72.0; // FloatingNavigationBar: 64 + 8
        } else if (mainCtr.enableMYBar) {
          navHeight = 80.0; // Material 3 NavigationBar 默认高度
        } else {
          navHeight = kBottomNavigationBarHeight; // BottomNavigationBar: 56
        }
        return safeBottom + navHeight + 12;
      }
    }
    return safeBottom + 16;
  }

  /// 响应式多列网格布局配置（根据屏幕宽度与用户设置的卡片宽度自动计算列数）
  late final gridDelegate = SliverGridDelegateWithExtentAndRatio(
    mainAxisSpacing: Style.cardSpace,
    crossAxisSpacing: Style.cardSpace,
    maxCrossAxisExtent: Pref.recommendCardWidth,
    childAspectRatio: Style.aspectRatio,
    mainAxisExtent: MediaQuery.textScalerOf(context).scale(90),
  );

  /// 侧栏横卡模式网格配置（与分区页 GridMixin.gridDelegate 完全一致）
  late final _horizontalGridDelegate = Grid.videoCardHDelegate();

  void _openChannelSettings() {
    final channelName =
        BiliFeedStorage.getChannel(widget.channelId)?.name ?? '选推';
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => BiliFeedSettingPage(
          channelId: widget.channelId,
          channelName: channelName,
          entrySource: BiliFeedSettingEntrySource.curatedTab,
        ),
      ),
    );
  }

  /// 长按刷新触发：二次确认后清空当前列表并从第 1 页全量重拉（支持勾选「不再提醒」）
  Future<void> _confirmAndReload() async {
    if (controller.isCapsuleRefreshing.value) return;
    if (Pref.curatedFeedSkipReloadConfirm) {
      _resetAutoLoadGuard();
      controller.onCapsuleReload();
      return;
    }
    bool dontRemind = false;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: const Text('清空并重新加载'),
              content: const Text('清空已加载的视频列表，并从第 1 页重新拉取，是否继续？'),
              actionsPadding: const EdgeInsets.fromLTRB(12, 0, 16, 12),
              actions: [
                Row(
                  children: [
                    InkWell(
                      borderRadius: BorderRadius.circular(6),
                      onTap: () {
                        setDialogState(() {
                          dontRemind = !dontRemind;
                        });
                      },
                      child: Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Checkbox(
                              value: dontRemind,
                              visualDensity: VisualDensity.compact,
                              materialTapTargetSize:
                                  MaterialTapTargetSize.shrinkWrap,
                              onChanged: (val) {
                                setDialogState(() {
                                  dontRemind = val ?? false;
                                });
                              },
                            ),
                            const Text('不再提醒', style: TextStyle(fontSize: 13)),
                          ],
                        ),
                      ),
                    ),
                    const Spacer(),
                    TextButton(
                      onPressed: () => Navigator.of(dialogCtx).pop(false),
                      child: const Text('取消'),
                    ),
                    const SizedBox(width: 4),
                    FilledButton(
                      onPressed: () => Navigator.of(dialogCtx).pop(true),
                      child: const Text('确定'),
                    ),
                  ],
                ),
              ],
            );
          },
        );
      },
    );
    if (confirmed != true) return;
    if (dontRemind) {
      await GStorage.setting.put(
        SettingBoxKey.curatedFeedSkipReloadConfirm,
        true,
      );
    }
    if (!mounted || controller.isClosed || controller.isCapsuleRefreshing.value) {
      return;
    }
    _resetAutoLoadGuard();
    controller.onCapsuleReload();
  }

  void _onReloadHoldStatusChanged(AnimationStatus status) {
    if (status != AnimationStatus.completed) return;
    _longPressDelayTimer?.cancel();
    _holdPointer = null;
    _reloadHoldController.reset();
    if (!mounted || controller.isCapsuleRefreshing.value) return;
    _confirmAndReload();
  }

  void _startReloadHold(int pointer) {
    if (_holdPointer != null) return;
    _suppressNextTap = false;
    if (controller.isCapsuleRefreshing.value) return;
    _longPressDelayTimer?.cancel();
    _holdPointer = pointer;
    _longPressDelayTimer = Timer(_kLongPressDelay, () {
      if (!mounted ||
          _holdPointer != pointer ||
          controller.isCapsuleRefreshing.value) {
        return;
      }
      _suppressNextTap = true;
      _reloadHoldController.forward(from: 0);
    });
  }

  void _updateReloadHoldPointer(PointerMoveEvent event) {
    if (_holdPointer != event.pointer) return;
    final renderBox =
        _refreshBtnKey.currentContext?.findRenderObject() as RenderBox?;
    if (renderBox == null || !renderBox.hasSize) return;
    final localPos = renderBox.globalToLocal(event.position);
    if (!renderBox.paintBounds.inflate(12).contains(localPos)) {
      _cancelReloadHold();
    }
  }

  void _cancelReloadHold([int? pointer]) {
    if (pointer != null && _holdPointer != pointer) return;
    _longPressDelayTimer?.cancel();
    _holdPointer = null;
    if (_reloadHoldController.isAnimating || _reloadHoldController.value > 0) {
      _reloadHoldController.reverse();
    }
  }

  void _handleCapsuleRefreshTap() {
    if (_suppressNextTap) {
      _suppressNextTap = false;
      return;
    }
    _resetAutoLoadGuard();
    controller.onCapsuleRefreshTap();
  }

  /// 顶部正中统一圆形浮层指示器（原生下拉刷新圆盘位置与样式）：
  /// - 长按蓄力中：展示带底轨的 0%→100% 确定进度环形条；
  /// - 单击刷新/确认重拉请求中：展示无限旋转加载转圈。
  Widget _buildTopRefreshDisc(ColorScheme colorScheme) {
    return IgnorePointer(
      child: Obx(() {
        final isRefreshing = controller.isCapsuleRefreshing.value;
        return AnimatedBuilder(
          animation: _reloadHoldController,
          builder: (context, _) {
            final holdProgress = _reloadHoldController.value;
            if (holdProgress > 0) {
              final slideFactor = Curves.easeOutCubic.transform(
                (holdProgress * 4).clamp(0.0, 1.0),
              );
              return Align(
                alignment: Alignment.topCenter,
                child: Transform.translate(
                  offset: Offset(0, -48 + 64 * slideFactor),
                  child: Opacity(
                    opacity: slideFactor,
                    child: Padding(
                      padding: const EdgeInsets.all(4),
                      child: SizedBox.square(
                        dimension: 41,
                        child: Material(
                          type: MaterialType.circle,
                          color: colorScheme.surfaceContainerHigh,
                          elevation: 2,
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: CircularProgressIndicator(
                              key: const ValueKey(
                                'capsule_reload_hold_indicator',
                              ),
                              value: holdProgress,
                              year2023: true,
                              padding: EdgeInsets.zero,
                              strokeWidth:
                                  RefreshProgressIndicator.defaultStrokeWidth,
                              strokeAlign:
                                  CircularProgressIndicator.strokeAlignCenter,
                              color: colorScheme.primary,
                              backgroundColor: colorScheme.outlineVariant
                                  .withValues(alpha: 0.25),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              );
            }
            return Align(
              alignment: Alignment.topCenter,
              child: Padding(
                padding: const EdgeInsets.only(top: 16),
                child: AnimatedSlide(
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOutCubic,
                  offset: isRefreshing ? Offset.zero : const Offset(0, -1.6),
                  child: AnimatedOpacity(
                    duration: const Duration(milliseconds: 160),
                    opacity: isRefreshing ? 1 : 0,
                    child: isRefreshing
                        ? RefreshProgressIndicator(
                            key: const ValueKey('capsule_refreshing_indicator'),
                            color: colorScheme.primary,
                            backgroundColor: colorScheme.surfaceContainerHigh,
                          )
                        : const SizedBox.shrink(),
                  ),
                ),
              ),
            );
          },
        );
      }),
    );
  }

  /// 左下角紧凑悬浮胶囊：频道规则设置 + 刷新（单击顶部圆盘加载/再点取消，长按 1 秒顶部环形进度条蓄力重拉）
  Widget _buildFloatingToolbar(ColorScheme colorScheme) {
    return Material(
      elevation: 3,
      shadowColor: colorScheme.shadow.withValues(alpha: 0.18),
      color: colorScheme.surfaceContainerHigh.withValues(alpha: 0.92),
      shape: StadiumBorder(
        side: BorderSide(
          color: colorScheme.outlineVariant.withValues(alpha: 0.35),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              tooltip:
                  (BiliFeedStorage.getChannel(
                        widget.channelId,
                      )?.isUpSpaceChannel ??
                      false)
                  ? '频道UP主设置'
                  : '频道规则设置',
              visualDensity: VisualDensity.compact,
              iconSize: 18,
              color: colorScheme.onSurfaceVariant,
              onPressed: _openChannelSettings,
              icon: const Icon(Icons.tune_rounded),
            ),
            Obx(() {
              final refreshing = controller.isCapsuleRefreshing.value;
              return Tooltip(
                message: refreshing ? '点击取消刷新' : '刷新（长按重拉）',
                triggerMode: TooltipTriggerMode.manual,
                child: Listener(
                  key: _refreshBtnKey,
                  behavior: HitTestBehavior.translucent,
                  onPointerDown: (event) => _startReloadHold(event.pointer),
                  onPointerMove: _updateReloadHoldPointer,
                  onPointerUp: (event) => _cancelReloadHold(event.pointer),
                  onPointerCancel: (event) => _cancelReloadHold(event.pointer),
                  child: IconButton(
                    visualDensity: VisualDensity.compact,
                    iconSize: 18,
                    color: refreshing
                        ? colorScheme.primary
                        : colorScheme.onSurfaceVariant,
                    onPressed: _handleCapsuleRefreshTap,
                    icon: const Icon(Icons.refresh_rounded),
                  ),
                ),
              );
            }),
          ],
        ),
      ),
    );
  }

  /// 根据控制器 [loadingState] 构建骨架屏、视频网格或空/错误状态页
  Widget _buildBody(
    ColorScheme colorScheme,
    LoadingState<List<BiliFeedVideoItemModel>?> loadingState, {
    required bool onlyCurated,
    required int? minDurationMinutes,
    required bool hasEnabledRules,
    required bool useHorizontalCard,
  }) {
    final showQualityBadge = Pref.qualityBadgeEnabled;
    final effectiveOnlyCurated = showQualityBadge && onlyCurated;
    return switch (loadingState) {
      Loading() => _buildSkeleton(useHorizontalCard),
      Success(:final response) => () {
        if (response == null || response.isEmpty) {
          if (!hasEnabledRules) {
            final isUpSpace =
                BiliFeedStorage.getChannel(widget.channelId)?.isUpSpaceChannel ??
                false;
            return SliverToBoxAdapter(
              key: const ValueKey('feed_empty_no_rules'),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  vertical: 96,
                  horizontal: 24,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      isUpSpace
                          ? Icons.person_add_alt_1_outlined
                          : Icons.tune_rounded,
                      size: 40,
                      color: colorScheme.outline,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      isUpSpace ? '当前频道尚未添加启用的UP主' : '当前频道尚未配置启用规则',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                        color: colorScheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      isUpSpace
                          ? '添加UP主后即可查看投稿'
                          : '配置规则后即可生成专属选推流',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 13,
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 16),
                    FilledButton.tonalIcon(
                      key: const ValueKey('feed_empty_open_settings'),
                      onPressed: _openChannelSettings,
                      icon: const Icon(Icons.add_rounded, size: 18),
                      label: Text(isUpSpace ? '去添加UP主' : '去配置规则'),
                    ),
                  ],
                ),
              ),
            );
          }
          return HttpError(onReload: controller.onReload);
        }
        Widget buildCalmPlaceholder() => ColoredBox(
          color: colorScheme.onInverseSurface.withValues(alpha: 0.35),
        );
        final int? activeMinDuration =
            VideoSearchFilterHelper.normalizeMinDurationMinutes(
              minDurationMinutes,
            );
        final bool hasLocalDisplayFilter =
            effectiveOnlyCurated || activeMinDuration != null;
        final List<BiliFeedVideoItemModel> displayList = hasLocalDisplayFilter
            ? response.where((item) {
                if (effectiveOnlyCurated &&
                    !BiliFeedController.isCuratedItem(item)) {
                  return false;
                }
                if (activeMinDuration != null &&
                    !VideoSearchFilterHelper.matchesDurationFilter(
                      durationSeconds: item.duration,
                      isLive: false,
                      minDurationMinutes: activeMinDuration,
                    )) {
                  return false;
                }
                return true;
              }).toList()
            : response;
        if (_lastAutoLoadDisplayCount >= 0 &&
            displayList.length != _lastAutoLoadDisplayCount) {
          _resetAutoLoadGuard();
        }
        _latestDisplayCount = displayList.length;
        if (displayList.isEmpty) {
          final currentCh = BiliFeedStorage.getChannel(widget.channelId);
          final String? durLabel = activeMinDuration != null
              ? (VideoSearchFilterHelper.formatDurationTag(
                      durationType: currentCh?.resolvedDurationType,
                      minDurationMinutes: activeMinDuration,
                      upSpaceFreeRange: currentCh?.isUpSpaceChannel ?? false,
                    ) ??
                    '≥$activeMinDuration分钟')
              : null;
          final String emptyHint;
          if (effectiveOnlyCurated && durLabel != null) {
            emptyHint = '当前已加载内容中暂无符合「仅精选」且 $durLabel 的视频';
          } else if (durLabel != null) {
            emptyHint = '当前已加载内容中暂无 $durLabel 的视频';
          } else {
            emptyHint = '当前已加载内容中暂无精选视频';
          }
          return SliverToBoxAdapter(
            key: const ValueKey('feed_empty_curated'),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 64, horizontal: 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                spacing: 12,
                children: [
                  Text(
                    emptyHint,
                    textAlign: TextAlign.center,
                    style: TextStyle(color: colorScheme.onSurfaceVariant),
                  ),
                  Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 12,
                    runSpacing: 8,
                    children: [
                      if (controller.hasMore.value)
                        FilledButton.tonal(
                          onPressed: () {
                            _resetAutoLoadGuard();
                            controller.onLoadMore();
                          },
                          child: const Text('继续加载更多'),
                        ),
                      if (effectiveOnlyCurated)
                        OutlinedButton(
                          onPressed: controller.toggleOnlyCuratedQuality,
                          child: const Text('关闭「仅精选」'),
                        ),
                      if (activeMinDuration != null)
                        OutlinedButton(
                          onPressed: controller.clearMinDurationFilter,
                          child: const Text('取消最低时长'),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          );
        }
        final int? dividerIndex = (!hasLocalDisplayFilter &&
                controller.lastRefreshAt != null &&
                controller.lastRefreshAt! > 0 &&
                controller.lastRefreshAt! <= displayList.length)
            ? controller.lastRefreshAt
            : null;
        final itemKeys = <Key, int>{};
        final totalCount = dividerIndex != null
            ? displayList.length + 1
            : displayList.length;
        for (int i = 0; i < totalCount; i++) {
          if (dividerIndex != null && i == dividerIndex) {
            itemKeys[const ValueKey('feed_refresh_divider')] = i;
          } else {
            final actualIdx = (dividerIndex != null && i > dividerIndex)
                ? i - 1
                : i;
            itemKeys[ValueKey(_itemWidgetKey(displayList[actualIdx], actualIdx))] =
                i;
          }
        }
        return SliverGrid(
          key: ValueKey(
            useHorizontalCard ? 'feed_grid_horizontal' : 'feed_grid',
          ),
          gridDelegate: useHorizontalCard
              ? _horizontalGridDelegate
              : gridDelegate,
          delegate: SliverChildBuilderDelegate(
            (context, index) {
              // 滑动至最后一项时自动预加载下一批（仅限当前激活 Tab，避免离屏保活页重建时抢占全局调度槽）
              if (index == displayList.length - 1 &&
                  controller.hasMore.value &&
                  !controller.isLoading &&
                  _isCurrentActiveTab()) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  _triggerAutoLoadMore();
                });
              }
              // 在上次刷新的分界位置插入「上次看到这里 / 点击刷新」卡片
              if (dividerIndex != null && dividerIndex == index) {
                return Padding(
                  padding: useHorizontalCard
                      ? const EdgeInsets.symmetric(
                          horizontal: Style.safeSpace,
                          vertical: 5,
                        )
                      : EdgeInsets.zero,
                  child: GestureDetector(
                    key: const ValueKey('feed_refresh_divider'),
                    onTap: () => controller
                      ..animateToTop()
                      ..showRefresh(),
                    child: Card(
                      child: Container(
                        alignment: Alignment.center,
                        padding: const .symmetric(horizontal: 10),
                        child: Text(
                          '上次看到这里\n点击刷新',
                          textAlign: .center,
                          style: TextStyle(
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              }
              // 分界卡片之后的元素索引需减 1 才能对应 displayList 中的真实下标
              final actualIndex =
                  (dividerIndex != null && index > dividerIndex)
                  ? index - 1
                  : index;
              final item = displayList[actualIndex];
              if (useHorizontalCard) {
                return VideoCardH(
                  key: ValueKey(_itemWidgetKey(item, actualIndex)),
                  videoItem: item,
                  imagePlaceholder: buildCalmPlaceholder,
                  qualityBadge: showQualityBadge
                      ? QualityBadge.fromData(
                          QualityVideoData.fromFeedItem(item),
                          compact: true,
                        )
                      : null,
                  onRemove: () => controller.removeVideoItem(item),
                );
              }
              final compactBadge =
                  widget.isSidebarMode &&
                  MediaQuery.sizeOf(context).width < 480;
              return VideoCardV(
                key: ValueKey(_itemWidgetKey(item, actualIndex)),
                videoItem: item,
                imagePlaceholder: buildCalmPlaceholder,
                qualityBadge: showQualityBadge
                    ? QualityBadge.fromData(
                        QualityVideoData.fromFeedItem(item),
                        compact: compactBadge,
                      )
                    : null,
                onRemove: () => controller.removeVideoItem(item),
              );
            },
            // 若存在「上次看到这里」分隔卡片，总网格项数需 +1
            childCount: totalCount,
            findChildIndexCallback: (key) => itemKeys[key],
          ),
        );
      }(),
      Error(:final errMsg) => HttpError(
        errMsg: errMsg,
        onReload: controller.onReload,
      ),
    };
  }

  String _itemWidgetKey(BiliFeedVideoItemModel item, int fallbackIndex) {
    final bvid = item.bvid;
    if (bvid != null && bvid.isNotEmpty) return 'feed_$bvid';
    final aid = item.aid;
    if (aid != null && aid != 0) return 'feed_av_$aid';
    return 'feed_idx_$fallbackIndex';
  }

  /// 列表底部：加载中显示进度，已到底提示「没有更多了」，否则留白
  Widget _buildFooter(ColorScheme colorScheme) {
    final loadingState = controller.loadingState.value;
    final hasItems = switch (loadingState) {
      Success(:final response) when response != null && response.isNotEmpty =>
        true,
      _ => false,
    };
    if (!hasItems) return const SizedBox(height: 100);
    if (!controller.hasMore.value) {
      return Padding(
        padding: const .only(top: 4, bottom: 90),
        child: Center(
          child: Text(
            '没有更多了',
            style: TextStyle(
              fontSize: 13,
              color: colorScheme.outline,
            ),
          ),
        ),
      );
    }
    if (controller.loadingRx.value) {
      return Padding(
        padding: const .only(top: 12, bottom: 90),
        child: Center(
          child: Row(
            mainAxisSize: .min,
            spacing: 8,
            children: [
              SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: colorScheme.outline,
                ),
              ),
              Text(
                '加载中…',
                style: TextStyle(
                  fontSize: 13,
                  color: colorScheme.outline,
                ),
              ),
            ],
          ),
        ),
      );
    }
    return Padding(
      padding: const .only(top: 4, bottom: 90),
      child: Center(
        child: TextButton(
          key: const ValueKey('feed_footer_load_more'),
          onPressed: () {
            _resetAutoLoadGuard();
            controller.onLoadMore();
          },
          style: TextButton.styleFrom(
            foregroundColor: colorScheme.outline,
            visualDensity: VisualDensity.compact,
          ),
          child: const Text(
            '点击加载更多',
            style: TextStyle(fontSize: 13),
          ),
        ),
      ),
    );
  }

  /// 首屏加载中的占位骨架屏（默认渲染 10 张视频卡片骨架）
  Widget _buildSkeleton(bool useHorizontalCard) => useHorizontalCard
      ? SliverGrid(
          gridDelegate: _horizontalGridDelegate,
          delegate: const SliverSingleChildDelegate(
            count: 10,
            child: VideoCardHSkeleton(),
          ),
        )
      : SliverGrid(
          gridDelegate: gridDelegate,
          delegate: const SliverSingleChildDelegate(
            count: 10,
            child: VideoCardVSkeleton(),
          ),
        );
}

// 别名保证向后兼容
typedef CuratedFeedPage = BiliFeedPage;
