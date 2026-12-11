import 'package:PiliPlus/bili_feed/model/bili_feed_rule.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_video_item.dart';
import 'package:PiliPlus/bili_feed/model/bili_quality_video_data.dart';
import 'package:PiliPlus/bili_feed/page/bili_feed_controller.dart';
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
import 'package:PiliPlus/utils/extension/get_ext.dart';
import 'package:PiliPlus/utils/grid.dart';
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
    return Container(
      clipBehavior: .hardEdge,
      margin: const .symmetric(horizontal: Style.safeSpace),
      decoration: const BoxDecoration(borderRadius: Style.mdRadius),
      // 下拉刷新容器，绑定 refreshKey 以支持 showRefresh() 顶部转圈动画
      child: refreshIndicator(
        key: controller.refreshKey,
        onRefresh: controller.onRefresh,
        child: Obx(() {
          BiliQualityPrefs.version.value;
          final loadingState = controller.loadingState.value;
          return CustomScrollView(
            controller: controller.scrollController,
            // 即使内容不足一屏也允许下拉手势触发刷新
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverPadding(
                padding: const .only(top: Style.cardSpace),
                // 监听 controller.loadingState 与品质开关变化，自动切换骨架屏 / 网格列表 / 错误页
                sliver: _buildBody(colorScheme, loadingState),
              ),
              SliverToBoxAdapter(
                child: _buildFooter(colorScheme, loadingState),
              ),
            ],
          );
        }),
      ),
    );
  }

  /// 响应式多列网格布局配置（根据屏幕宽度与用户设置的卡片宽度自动计算列数）
  late final gridDelegate = SliverGridDelegateWithExtentAndRatio(
    mainAxisSpacing: Style.cardSpace,
    crossAxisSpacing: Style.cardSpace,
    maxCrossAxisExtent: Pref.recommendCardWidth,
    childAspectRatio: Style.aspectRatio,
    mainAxisExtent: MediaQuery.textScalerOf(context).scale(90),
  );

  /// 根据控制器 [loadingState] 构建骨架屏、视频网格或空/错误状态页
  Widget _buildBody(
    ColorScheme colorScheme,
    LoadingState<List<BiliFeedVideoItemModel>?> loadingState,
  ) {
    final showQualityBadge = Pref.qualityBadgeEnabled;
    return switch (loadingState) {
      Loading() => _buildSkeleton,
      Success(:final response) =>
        response != null && response.isNotEmpty
            ? SliverGrid.builder(
                gridDelegate: gridDelegate,
                itemBuilder: (context, index) {
                  // 滑动至最后一项时自动预加载下一批（已到底则不再请求）
                  if (index == response.length - 1) {
                    if (controller.hasMore.value) {
                      controller.onLoadMore();
                    }
                  }
                  // 在上次刷新的分界位置插入「上次看到这里 / 点击刷新」卡片
                  if (controller.lastRefreshAt != null) {
                    if (controller.lastRefreshAt == index) {
                      return GestureDetector(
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
                    // 分界卡片之后的元素索引需减 1 才能对应 response 中的真实下标
                    final actualIndex = index > controller.lastRefreshAt!
                        ? index - 1
                        : index;
                    final item = response[actualIndex];
                    return VideoCardV(
                      videoItem: item,
                      qualityBadge: showQualityBadge
                          ? QualityBadge.fromData(
                              QualityVideoData.fromFeedItem(item),
                            )
                          : null,
                      onRemove: () => controller.removeItem(actualIndex),
                    );
                  } else {
                    final item = response[index];
                    return VideoCardV(
                      videoItem: item,
                      qualityBadge: showQualityBadge
                          ? QualityBadge.fromData(
                              QualityVideoData.fromFeedItem(item),
                            )
                          : null,
                      onRemove: () => controller.removeItem(index),
                    );
                  }
                },
                // 若存在「上次看到这里」分隔卡片，总网格项数需 +1
                itemCount: controller.lastRefreshAt != null
                    ? response.length + 1
                    : response.length,
              )
            // 列表为空时展示空态/重试页，点击触发全量重载
            : HttpError(onReload: controller.onReload),
      Error(:final errMsg) => HttpError(
        errMsg: errMsg,
        onReload: controller.onReload,
      ),
    };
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

// 别名保证向后兼容
typedef CuratedFeedPage = BiliFeedPage;
