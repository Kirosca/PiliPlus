import 'dart:async';

import 'package:PiliPlus/bili_feed/model/bili_feed_rule.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_video_item.dart';
import 'package:PiliPlus/bili_feed/model/bili_quality_video_data.dart';
import 'package:PiliPlus/bili_feed/page/bili_feed_controller.dart';
import 'package:PiliPlus/bili_feed/page/bili_feed_setting_view.dart';
import 'package:PiliPlus/bili_feed/page/bili_quality_setting_view.dart';
import 'package:PiliPlus/common/skeleton/video_card_v.dart';
import 'package:PiliPlus/common/sliver_single_child_delegate.dart';
import 'package:PiliPlus/common/style.dart';
import 'package:PiliPlus/common/widgets/flutter/refresh_indicator.dart';
import 'package:PiliPlus/common/widgets/loading_widget/http_error.dart';
import 'package:PiliPlus/common/widgets/video_card/quality_badge.dart';
import 'package:PiliPlus/common/widgets/video_card/video_card_v.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/pages/home/controller.dart';
import 'package:PiliPlus/pages/main/controller.dart';
import 'package:PiliPlus/utils/extension/get_ext.dart';
import 'package:PiliPlus/utils/grid.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

/// 选推信息流页面（挂载于首页「选推」Tab，支持按 [channelId] 实例化多个独立频道）
class BiliFeedPage extends StatefulWidget {
  final String channelId;

  const BiliFeedPage({
    super.key,
    this.channelId = BiliFeedStorage.defaultChannelId,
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

  String get _controllerTag => 'curated_${widget.channelId}';

  late final BiliFeedController controller = Get.putOrFind(
    () => BiliFeedController(channelId: widget.channelId),
    tag: _controllerTag,
  );

  bool _shouldKeepAlive = true;
  Worker? _tabIndexWorker;
  Worker? _tabsRevWorker;
  Worker? _capsuleRefreshingWorker;
  Worker? _localSearchOpenWorker;
  final ValueNotifier<bool> _showFloatingBar = ValueNotifier<bool>(true);

  final TextEditingController _localSearchTextCtr = TextEditingController();
  final FocusNode _localSearchFocusNode = FocusNode();
  Timer? _localSearchDebounceTimer;
  String _lastHandledSearchText = '';
  double? _savedScrollOffsetBeforeSearch;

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
    _capsuleRefreshingWorker = ever<bool>(
      controller.isCapsuleRefreshing,
      (refreshing) {
        if (refreshing) _cancelReloadHold();
      },
    );
    _localSearchOpenWorker = ever<bool>(
      controller.isLocalSearchOpen,
      (isOpen) {
        if (!isOpen) {
          _localSearchDebounceTimer?.cancel();
          _localSearchFocusNode.unfocus();
          _lastHandledSearchText = '';
          if (_localSearchTextCtr.text.isNotEmpty) {
            _localSearchTextCtr.clear();
          }
        }
      },
    );
    _localSearchTextCtr.addListener(_onLocalSearchControllerChanged);
  }

  bool _computeShouldKeepAlive() {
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
  }

  @override
  void dispose() {
    _longPressDelayTimer?.cancel();
    _localSearchDebounceTimer?.cancel();
    _reloadHoldController.removeStatusListener(_onReloadHoldStatusChanged);
    _reloadHoldController.dispose();
    _capsuleRefreshingWorker?.dispose();
    _localSearchOpenWorker?.dispose();
    _tabIndexWorker?.dispose();
    _tabsRevWorker?.dispose();
    _localSearchTextCtr
      ..removeListener(_onLocalSearchControllerChanged)
      ..dispose();
    _localSearchFocusNode.dispose();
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
    // 若规则在后台/设置页发生过修改，则在帧绘制后触发重载
    if (controller.needReload) {
      controller.needReload = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        controller.onReload();
      });
    }
    final colorScheme = ColorScheme.of(context);
    return Stack(
      children: [
        Column(
          children: [
            RepaintBoundary(child: _buildLocalSearchBar(colorScheme)),
            Expanded(
              child: RepaintBoundary(
                child: Stack(
                  children: [
                  Container(
                    clipBehavior: .hardEdge,
                    margin: const .symmetric(horizontal: Style.safeSpace),
                    decoration: const BoxDecoration(
                      borderRadius: Style.mdRadius,
                    ),
                    // 下拉刷新容器，绑定 refreshKey 以支持 showRefresh() 顶部转圈动画
                    child: refreshIndicator(
                      key: controller.refreshKey,
                      onRefresh: controller.onRefresh,
                      child: NotificationListener<ScrollUpdateNotification>(
                        onNotification: _onScrollUpdate,
                        child: CustomScrollView(
                          controller: controller.scrollController,
                          // 即使内容不足一屏也允许下拉手势触发刷新
                          physics: const AlwaysScrollableScrollPhysics(),
                          slivers: [
                            SliverPadding(
                              padding: const .only(top: Style.cardSpace),
                              // 监听 controller.loadingState、品质开关与存量搜索变化，自动切换视图
                              sliver: Obx(() {
                                BiliQualityPrefs.version.value;
                                controller.localSearchVersion.value;
                                return _buildBody(
                                  colorScheme,
                                  controller.loadingState.value,
                                  onlyCurated:
                                      controller.onlyCuratedQuality.value,
                                  hasEnabledRules:
                                      controller.hasEnabledRules.value,
                                  localSearchActive:
                                      controller.isLocalSearchActive,
                                );
                              }),
                            ),
                            SliverToBoxAdapter(
                              child: Obx(() {
                                BiliQualityPrefs.version.value;
                                controller.localSearchVersion.value;
                                return _buildFooter(
                                  colorScheme,
                                  controller.loadingState.value,
                                  onlyCurated:
                                      controller.onlyCuratedQuality.value,
                                  localSearchActive:
                                      controller.isLocalSearchActive,
                                );
                              }),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: _buildTopRefreshDisc(colorScheme),
                  ),
                ],
                ),
              ),
            ),
          ],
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

  void _openChannelSettings() {
    final channelName =
        BiliFeedStorage.getChannel(widget.channelId)?.name ?? '选推';
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => BiliFeedSettingPage(
          channelId: widget.channelId,
          channelName: channelName,
        ),
      ),
    );
  }

  void _toggleLocalSearch() {
    if (controller.isLocalSearchOpen.value) {
      _closeLocalSearch();
    } else {
      controller.openLocalSearch();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && controller.isLocalSearchOpen.value) {
          _localSearchFocusNode.requestFocus();
        }
      });
    }
  }

  void _applyLocalSearchQuery(String query) {
    final wasActive = controller.isLocalSearchActive;
    final willBeActive =
        controller.isLocalSearchOpen.value && query.trim().isNotEmpty;
    if (!wasActive && willBeActive) {
      if (controller.scrollController.hasClients) {
        _savedScrollOffsetBeforeSearch = controller.scrollController.offset;
        if (_savedScrollOffsetBeforeSearch! > 0) {
          controller.scrollController.jumpTo(0);
        }
      }
    }
    controller.setLocalSearchQuery(query);
    if (wasActive && !willBeActive) {
      _restoreSavedScrollOffset();
    }
  }

  void _restoreSavedScrollOffset() {
    final saved = _savedScrollOffsetBeforeSearch;
    _savedScrollOffsetBeforeSearch = null;
    if (saved == null || saved <= 0) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || controller.isLocalSearchActive) return;
      final sc = controller.scrollController;
      if (!sc.hasClients) return;
      final clamped = saved.clamp(0.0, sc.position.maxScrollExtent);
      sc.jumpTo(clamped);
    });
  }

  void _onLocalSearchControllerChanged() {
    if (!controller.isLocalSearchOpen.value) return;
    final value = _localSearchTextCtr.value;
    // 中文/日文输入法拼音组合阶段不触发检索与网格重建；候选词上屏（即使 text 未变仅 composing 清空）也会触发本监听
    if (value.composing.isValid && !value.composing.isCollapsed) {
      _localSearchDebounceTimer?.cancel();
      return;
    }
    final text = value.text;
    if (text == _lastHandledSearchText) return;
    _lastHandledSearchText = text;
    _localSearchDebounceTimer?.cancel();
    if (text.trim().isEmpty) {
      _applyLocalSearchQuery('');
      return;
    }
    _localSearchDebounceTimer = Timer(const Duration(milliseconds: 220), () {
      if (!mounted) return;
      final latest = _localSearchTextCtr.value;
      if (latest.composing.isValid && !latest.composing.isCollapsed) return;
      _applyLocalSearchQuery(latest.text);
    });
  }

  void _onLocalSearchSubmitted(String value) {
    _localSearchDebounceTimer?.cancel();
    _lastHandledSearchText = value;
    _applyLocalSearchQuery(value);
  }

  void _clearLocalSearch() {
    _localSearchDebounceTimer?.cancel();
    _lastHandledSearchText = '';
    _localSearchTextCtr.clear();
    _applyLocalSearchQuery('');
  }

  void _closeLocalSearch() {
    _localSearchDebounceTimer?.cancel();
    _lastHandledSearchText = '';
    _localSearchFocusNode.unfocus();
    _localSearchTextCtr.clear();
    final wasActive = controller.isLocalSearchActive;
    controller.closeLocalSearch();
    if (wasActive) {
      _restoreSavedScrollOffset();
    } else {
      _savedScrollOffsetBeforeSearch = null;
    }
  }

  /// 顶部内嵌存量搜索栏（方案 A）：点击左下角悬浮胶囊的搜索按钮后原地展开，
  /// 不打断当前滚动位置，实时检索已拉取的完整存量与库存 buffer（0 网络请求）。
  /// TextField 与计数/结果监听解耦，避免每次按键重建输入框导致中文输入法卡顿。
  Widget _buildLocalSearchBar(ColorScheme colorScheme) {
    return Obx(() {
      final isOpen = controller.isLocalSearchOpen.value;
      return AnimatedSize(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        alignment: Alignment.topCenter,
        child: isOpen
            ? Padding(
                key: const ValueKey('feed_local_search_bar'),
                padding: const EdgeInsets.fromLTRB(
                  Style.safeSpace,
                  Style.cardSpace,
                  Style.safeSpace,
                  2,
                ),
                child: Material(
                  color: colorScheme.surfaceContainerHigh,
                  shape: StadiumBorder(
                    side: BorderSide(
                      color: colorScheme.outlineVariant.withValues(alpha: 0.45),
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: SizedBox(
                    height: 40,
                    child: Row(
                      children: [
                        const SizedBox(width: 12),
                        Icon(
                          Icons.search_rounded,
                          size: 18,
                          color: colorScheme.onSurfaceVariant,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            key: const ValueKey('feed_local_search_field'),
                            controller: _localSearchTextCtr,
                            focusNode: _localSearchFocusNode,
                            textInputAction: TextInputAction.search,
                            style: TextStyle(
                              fontSize: 13.5,
                              color: colorScheme.onSurface,
                            ),
                            decoration: InputDecoration(
                              isDense: true,
                              border: InputBorder.none,
                              contentPadding: EdgeInsets.zero,
                              hintText: '搜存量（标题 / UP / #标签 / -排除）',
                              hintStyle: TextStyle(
                                fontSize: 13,
                                color: colorScheme.onSurfaceVariant.withValues(
                                  alpha: 0.72,
                                ),
                              ),
                            ),
                            onSubmitted: _onLocalSearchSubmitted,
                          ),
                        ),
                        Obx(() {
                          BiliQualityPrefs.version.value;
                          controller.localSearchVersion.value;
                          final query = controller.localSearchQuery.value;
                          final onlyCurated =
                              Pref.qualityBadgeEnabled &&
                              controller.onlyCuratedQuality.value;
                          final displayed =
                              switch (controller.loadingState.value) {
                                Success(:final response) =>
                                  response ?? const <BiliFeedVideoItemModel>[],
                                _ => const <BiliFeedVideoItemModel>[],
                              };
                          final stock = controller.queryLocalStock(
                            displayed,
                            onlyCurated: onlyCurated,
                          );
                          final hasQuery = query.trim().isNotEmpty;
                          final countLabel = hasQuery
                              ? '${stock.results.length}/${stock.totalCount}'
                              : '存量 ${stock.totalCount}';
                          return Container(
                            key: const ValueKey('feed_local_search_count'),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: hasQuery
                                  ? colorScheme.secondaryContainer
                                  : colorScheme.surfaceContainerHighest,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              countLabel,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w500,
                                color: hasQuery
                                    ? colorScheme.onSecondaryContainer
                                    : colorScheme.onSurfaceVariant,
                              ),
                            ),
                          );
                        }),
                        ValueListenableBuilder<TextEditingValue>(
                          valueListenable: _localSearchTextCtr,
                          builder: (context, value, _) {
                            if (value.text.isEmpty) {
                              return const SizedBox(width: 4);
                            }
                            return IconButton(
                              key: const ValueKey('feed_local_search_clear'),
                              tooltip: '清空',
                              visualDensity: VisualDensity.compact,
                              iconSize: 16,
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(
                                minWidth: 30,
                                minHeight: 30,
                              ),
                              color: colorScheme.onSurfaceVariant,
                              onPressed: _clearLocalSearch,
                              icon: const Icon(Icons.cancel_rounded),
                            );
                          },
                        ),
                        IconButton(
                          key: const ValueKey('feed_local_search_close'),
                          tooltip: '收起搜索',
                          visualDensity: VisualDensity.compact,
                          iconSize: 18,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(
                            minWidth: 34,
                            minHeight: 34,
                          ),
                          color: colorScheme.onSurfaceVariant,
                          onPressed: _closeLocalSearch,
                          icon: const Icon(Icons.close_rounded),
                        ),
                        const SizedBox(width: 2),
                      ],
                    ),
                  ),
                ),
              )
            : const SizedBox.shrink(),
      );
    });
  }

  /// 长按刷新触发：二次确认后清空当前列表并从第 1 页全量重拉（支持勾选「不再提醒」）
  Future<void> _confirmAndReload() async {
    if (controller.isCapsuleRefreshing.value) return;
    if (Pref.curatedFeedSkipReloadConfirm) {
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
    if (!mounted || controller.isCapsuleRefreshing.value) return;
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

  /// 左下角紧凑悬浮胶囊：搜索存量 + 频道规则设置 + 刷新（单击顶部圆盘加载/再点取消，长按 1 秒顶部环形进度条蓄力重拉）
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
            Obx(() {
              final searchOpen = controller.isLocalSearchOpen.value;
              return IconButton(
                key: const ValueKey('capsule_local_search_btn'),
                tooltip: searchOpen ? '收起存量搜索' : '搜索存量内容',
                visualDensity: VisualDensity.compact,
                iconSize: 18,
                color: searchOpen
                    ? colorScheme.primary
                    : colorScheme.onSurfaceVariant,
                onPressed: _toggleLocalSearch,
                icon: const Icon(Icons.search_rounded),
              );
            }),
            IconButton(
              tooltip: '频道规则设置',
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
    required bool hasEnabledRules,
    required bool localSearchActive,
  }) {
    final showQualityBadge = Pref.qualityBadgeEnabled;
    final effectiveOnlyCurated = showQualityBadge && onlyCurated;
    return switch (loadingState) {
      Loading() => _buildSkeleton,
      Success(:final response) => () {
        if (response == null || response.isEmpty) {
          if (!hasEnabledRules) {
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
                      Icons.tune_rounded,
                      size: 40,
                      color: colorScheme.outline,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      '当前频道尚未配置启用规则',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                        color: colorScheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '添加标题、#标签或@UP主规则后即可生成专属选推流',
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
                      label: const Text('去配置规则'),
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
        if (localSearchActive) {
          final localRes = controller.queryLocalStock(
            response,
            onlyCurated: effectiveOnlyCurated,
          );
          if (localRes.results.isEmpty) {
            return SliverToBoxAdapter(
              key: const ValueKey('feed_empty_local_search'),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  vertical: 64,
                  horizontal: 24,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 12,
                  children: [
                    Text(
                      '未在 ${localRes.totalCount} 条本地存量中找到匹配视频',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: colorScheme.onSurfaceVariant),
                    ),
                    Wrap(
                      spacing: 12,
                      children: [
                        FilledButton.tonal(
                          key: const ValueKey('feed_empty_local_search_clear'),
                          onPressed: _clearLocalSearch,
                          child: const Text('清空搜索'),
                        ),
                        if (effectiveOnlyCurated)
                          OutlinedButton(
                            onPressed: controller.toggleOnlyCuratedQuality,
                            child: const Text('关闭「仅精选」'),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          }
          final itemKeys = <Key, int>{};
          for (int i = 0; i < localRes.results.length; i++) {
            itemKeys[ValueKey(_itemWidgetKey(localRes.results[i], i))] = i;
          }
          return SliverGrid(
            key: const ValueKey('feed_grid'),
            gridDelegate: gridDelegate,
            delegate: SliverChildBuilderDelegate(
              (context, index) {
                final item = localRes.results[index];
                return VideoCardV(
                  key: ValueKey(_itemWidgetKey(item, index)),
                  videoItem: item,
                  imagePlaceholder: buildCalmPlaceholder,
                  qualityBadge: showQualityBadge
                      ? QualityBadge.fromData(
                          QualityVideoData.fromFeedItem(item),
                        )
                      : null,
                  onRemove: () => controller.removeItemByModel(item),
                );
              },
              childCount: localRes.results.length,
              findChildIndexCallback: (key) => itemKeys[key],
            ),
          );
        }
        final List<BiliFeedVideoItemModel> displayList = effectiveOnlyCurated
            ? response.where(BiliFeedController.isCuratedItem).toList()
            : response;
        if (displayList.isEmpty) {
          return SliverToBoxAdapter(
            key: const ValueKey('feed_empty_curated'),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 64, horizontal: 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                spacing: 12,
                children: [
                  Text(
                    '当前已加载内容中暂无精选视频',
                    style: TextStyle(color: colorScheme.onSurfaceVariant),
                  ),
                  Wrap(
                    spacing: 12,
                    children: [
                      if (controller.hasMore.value)
                        FilledButton.tonal(
                          onPressed: controller.onLoadMore,
                          child: const Text('继续加载更多'),
                        ),
                      OutlinedButton(
                        onPressed: controller.toggleOnlyCuratedQuality,
                        child: const Text('关闭「仅精选」'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        }
        final int? dividerIndex = (!effectiveOnlyCurated &&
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
          key: const ValueKey('feed_grid'),
          gridDelegate: gridDelegate,
          delegate: SliverChildBuilderDelegate(
            (context, index) {
              // 滑动至最后一项时自动预加载下一批（延后至帧结束后触发，避免 build 期间修改 loadingRx 触发 Obx setState）
              if (index == displayList.length - 1 &&
                  controller.hasMore.value &&
                  !controller.isLoading) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted &&
                      controller.hasMore.value &&
                      !controller.isLoading) {
                    controller.onLoadMore();
                  }
                });
              }
              // 在上次刷新的分界位置插入「上次看到这里 / 点击刷新」卡片
              if (dividerIndex != null) {
                if (dividerIndex == index) {
                  return GestureDetector(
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
                  );
                }
                // 分界卡片之后的元素索引需减 1 才能对应 displayList 中的真实下标
                final actualIndex = index > dividerIndex ? index - 1 : index;
                final item = displayList[actualIndex];
                return VideoCardV(
                  key: ValueKey(_itemWidgetKey(item, actualIndex)),
                  videoItem: item,
                  imagePlaceholder: buildCalmPlaceholder,
                  qualityBadge: showQualityBadge
                      ? QualityBadge.fromData(
                          QualityVideoData.fromFeedItem(item),
                        )
                      : null,
                  onRemove: () => controller.removeItem(actualIndex),
                );
              } else {
                final item = displayList[index];
                final rawIndex = effectiveOnlyCurated
                    ? response.indexOf(item)
                    : index;
                return VideoCardV(
                  key: ValueKey(_itemWidgetKey(item, index)),
                  videoItem: item,
                  imagePlaceholder: buildCalmPlaceholder,
                  qualityBadge: showQualityBadge
                      ? QualityBadge.fromData(
                          QualityVideoData.fromFeedItem(item),
                        )
                      : null,
                  onRemove: () {
                    if (rawIndex >= 0) {
                      controller.removeItem(rawIndex);
                    }
                  },
                );
              }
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

  /// 列表底部：搜索态展示存量命中汇总；正常态加载中显示进度，已到底提示「没有更多了」
  Widget _buildFooter(
    ColorScheme colorScheme,
    LoadingState<List<BiliFeedVideoItemModel>?> loadingState, {
    required bool onlyCurated,
    required bool localSearchActive,
  }) {
    final List<BiliFeedVideoItemModel>? items = switch (loadingState) {
      Success(:final response) when response != null && response.isNotEmpty =>
        response,
      _ => null,
    };
    if (items == null) return const SizedBox(height: 100);
    if (localSearchActive) {
      final localRes = controller.queryLocalStock(
        items,
        onlyCurated: Pref.qualityBadgeEnabled && onlyCurated,
      );
      if (localRes.results.isEmpty) return const SizedBox(height: 100);
      return Padding(
        padding: const .only(top: 8, bottom: 90),
        child: Center(
          child: Text(
            '已检索 ${localRes.totalCount} 条本地存量，命中 ${localRes.results.length} 条',
            key: const ValueKey('feed_local_search_footer'),
            style: TextStyle(
              fontSize: 12.5,
              color: colorScheme.outline,
            ),
          ),
        ),
      );
    }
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
    return const SizedBox(height: 100);
  }

  /// 首屏加载中的占位骨架屏（默认渲染 10 张视频卡片骨架）
  Widget get _buildSkeleton => SliverGrid(
    gridDelegate: gridDelegate,
    delegate: const SliverSingleChildDelegate(
      count: 10,
      child: VideoCardVSkeleton(),
    ),
  );
}

// 别名保证向后兼容
typedef CuratedFeedPage = BiliFeedPage;
