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
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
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
    with AutomaticKeepAliveClientMixin {
  /// 仅保活当前 Tab 及左右相邻 2 个 Tab 的控制器，其余远端频道自动回收（切回时由 100 条本地缓存秒开）
  static const int _keepAliveRadius = 2;

  String get _controllerTag => 'curated_${widget.channelId}';

  late final BiliFeedController controller = Get.putOrFind(
    () => BiliFeedController(channelId: widget.channelId),
    tag: _controllerTag,
  );

  bool _shouldKeepAlive = true;
  Worker? _tabIndexWorker;
  Worker? _tabsRevWorker;
  final ValueNotifier<bool> _showFloatingBar = ValueNotifier<bool>(true);

  @override
  void initState() {
    super.initState();
    _shouldKeepAlive = _computeShouldKeepAlive();
    if (Get.isRegistered<HomeController>()) {
      final homeCtr = Get.find<HomeController>();
      _tabIndexWorker = ever(homeCtr.activeTabIndex, (_) => _syncKeepAlive());
      _tabsRevWorker = ever(homeCtr.tabsRevision, (_) => _syncKeepAlive());
    }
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
    _tabIndexWorker?.dispose();
    _tabsRevWorker?.dispose();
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
        Container(
          clipBehavior: .hardEdge,
          margin: const .symmetric(horizontal: Style.safeSpace),
          decoration: const BoxDecoration(borderRadius: Style.mdRadius),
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
                    // 监听 controller.loadingState 与品质开关变化，自动切换骨架屏 / 网格列表 / 错误页
                    sliver: Obx(() {
                      BiliQualityPrefs.version.value;
                      return _buildBody(
                        colorScheme,
                        controller.loadingState.value,
                        onlyCurated: controller.onlyCuratedQuality.value,
                      );
                    }),
                  ),
                  SliverToBoxAdapter(
                    child: Obx(
                      () => _buildFooter(
                        colorScheme,
                        controller.loadingState.value,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        Positioned(
          left: Style.safeSpace + 8,
          bottom: _resolveFloatingBottomOffset(context),
          child: ValueListenableBuilder<bool>(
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
          ),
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
              content: const Text('将清空当前已加载的视频列表与去重记录，并从第 1 页重新拉取，是否继续？'),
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

  /// 左下角紧凑悬浮胶囊：频道规则设置 + 刷新（单击捞新/再点取消，长按 1 秒清空重拉）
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
              tooltip: '频道规则设置',
              visualDensity: VisualDensity.compact,
              iconSize: 18,
              color: colorScheme.onSurfaceVariant,
              onPressed: _openChannelSettings,
              icon: const Icon(Icons.tune_rounded),
            ),
            Obx(() {
              final spinning = controller.isCapsuleRefreshing.value;
              return Tooltip(
                message: spinning ? '点击取消刷新' : '刷新（长按重拉）',
                triggerMode: TooltipTriggerMode.manual,
                child: RawGestureDetector(
                  behavior: HitTestBehavior.translucent,
                  gestures: <Type, GestureRecognizerFactory>{
                    LongPressGestureRecognizer:
                        GestureRecognizerFactoryWithHandlers<
                          LongPressGestureRecognizer
                        >(
                          () => LongPressGestureRecognizer(
                            duration: const Duration(seconds: 1),
                          ),
                          (LongPressGestureRecognizer instance) {
                            instance.onLongPress = () {
                              if (controller.isCapsuleRefreshing.value) return;
                              HapticFeedback.mediumImpact();
                              _confirmAndReload();
                            };
                          },
                        ),
                  },
                  child: IconButton(
                    visualDensity: VisualDensity.compact,
                    iconSize: 18,
                    color: spinning
                        ? colorScheme.primary
                        : colorScheme.onSurfaceVariant,
                    onPressed: controller.onCapsuleRefreshTap,
                    icon: SpinningRefreshIcon(
                      isSpinning: controller.isCapsuleRefreshing,
                    ),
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
  }) {
    final showQualityBadge = Pref.qualityBadgeEnabled;
    final effectiveOnlyCurated = showQualityBadge && onlyCurated;
    return switch (loadingState) {
      Loading() => _buildSkeleton,
      Success(:final response) => () {
        if (response == null || response.isEmpty) {
          return HttpError(onReload: controller.onReload);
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
        return SliverGrid.builder(
          key: const ValueKey('feed_grid'),
          gridDelegate: gridDelegate,
          itemBuilder: (context, index) {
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
          itemCount: dividerIndex != null
              ? displayList.length + 1
              : displayList.length,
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

  /// 列表底部：加载中显示进度，有更多时保留安全滚动空间，已到底时提示「没有更多了」
  Widget _buildFooter(
    ColorScheme colorScheme,
    LoadingState<List<BiliFeedVideoItemModel>?> loadingState,
  ) {
    final bool hasItems = switch (loadingState) {
      Success(:final response) => response != null && response.isNotEmpty,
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

/// 轻量旋转刷新图标：通过 GetX [ever] 订阅 [isSpinning]，
/// 为 true 时顺时针持续旋转，为 false 时停止并复位，无 build 副作用且不触发父树重建。
@visibleForTesting
class SpinningRefreshIcon extends StatefulWidget {
  final RxBool isSpinning;
  final double? size;
  final Color? color;

  const SpinningRefreshIcon({
    super.key,
    required this.isSpinning,
    this.size,
    this.color,
  });

  @override
  State<SpinningRefreshIcon> createState() => _SpinningRefreshIconState();
}

class _SpinningRefreshIconState extends State<SpinningRefreshIcon>
    with SingleTickerProviderStateMixin {
  late final AnimationController _animController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );
  Worker? _spinWorker;

  void _syncSpinning(bool spinning) {
    if (spinning) {
      if (!_animController.isAnimating) {
        _animController.repeat();
      }
    } else {
      if (_animController.isAnimating || _animController.value != 0) {
        _animController
          ..stop()
          ..reset();
      }
    }
  }

  void _bindWorker() {
    _spinWorker?.dispose();
    _spinWorker = ever<bool>(widget.isSpinning, _syncSpinning);
    _syncSpinning(widget.isSpinning.value);
  }

  @override
  void initState() {
    super.initState();
    _bindWorker();
  }

  @override
  void didUpdateWidget(covariant SpinningRefreshIcon oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.isSpinning, widget.isSpinning)) {
      _bindWorker();
    }
  }

  @override
  void dispose() {
    _spinWorker?.dispose();
    _animController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RotationTransition(
      turns: _animController,
      child: Icon(
        Icons.refresh_rounded,
        size: widget.size,
        color: widget.color,
      ),
    );
  }
}

// 别名保证向后兼容
typedef CuratedFeedPage = BiliFeedPage;
