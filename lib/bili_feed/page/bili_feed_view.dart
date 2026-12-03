import 'package:PiliPlus/bili_feed/model/bili_feed_rule.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_video_item.dart';
import 'package:PiliPlus/bili_feed/page/bili_feed_controller.dart';
import 'package:PiliPlus/common/skeleton/video_card_v.dart';
import 'package:PiliPlus/common/sliver_single_child_delegate.dart';
import 'package:PiliPlus/common/style.dart';
import 'package:PiliPlus/common/widgets/flutter/refresh_indicator.dart';
import 'package:PiliPlus/common/widgets/loading_widget/http_error.dart';
import 'package:PiliPlus/common/widgets/video_card/video_card_v.dart';
import 'package:PiliPlus/http/loading_state.dart';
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
  late final controller = Get.putOrFind(
    () => BiliFeedController(channelId: widget.channelId),
    tag: 'curated_${widget.channelId}',
  );

  /// 保持 Tab 页签切换时滚动位置与列表状态不被销毁
  @override
  bool get wantKeepAlive => true;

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
        child: CustomScrollView(
          controller: controller.scrollController,
          // 即使内容不足一屏也允许下拉手势触发刷新
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverPadding(
              padding: const .only(top: Style.cardSpace, bottom: 100),
              // 监听 controller.loadingState 变化，自动切换骨架屏 / 网格列表 / 错误页
              sliver: Obx(
                () => _buildBody(colorScheme, controller.loadingState.value),
              ),
            ),
          ],
        ),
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
    return switch (loadingState) {
      Loading() => _buildSkeleton,
      Success(:final response) =>
        response != null && response.isNotEmpty
            ? SliverGrid.builder(
                gridDelegate: gridDelegate,
                itemBuilder: (context, index) {
                  // 滑动至最后一项时自动预加载下一批
                  if (index == response.length - 1) {
                    controller.onLoadMore();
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
                    return VideoCardV(
                      videoItem: response[actualIndex],
                      onRemove: () => controller.removeItem(actualIndex),
                    );
                  } else {
                    return VideoCardV(
                      videoItem: response[index],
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
