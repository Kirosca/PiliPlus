import 'dart:async';

import 'package:PiliPlus/bili_feed/core/bili_feed_request_scheduler.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_channel.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_rule.dart';
import 'package:PiliPlus/bili_feed/page/bili_feed_controller.dart';
import 'package:PiliPlus/bili_feed/page/bili_feed_view.dart';
import 'package:PiliPlus/common/widgets/flutter/vertical_tabs.dart';
import 'package:PiliPlus/models/common/home_tab_type.dart';
import 'package:PiliPlus/pages/common/common_controller.dart';
import 'package:PiliPlus/pages/home/controller.dart';
import 'package:PiliPlus/utils/extension/get_ext.dart';
import 'package:PiliPlus/utils/feed_back.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

/// 将选推频道名格式化为适合左侧窄分栏展示的文本：
/// - 1~2 字单行直出；
/// - 4 个宽字符（常见 4 字中文频道名如「硬核科普」）自动 2×2 换行，避免 awkward 的 3+1 折行；
/// - 其余由 Text 的 maxLines=2 自动折行并省略溢出。
String formatSidebarChannelLabel(String rawName) {
  final name = rawName.trim();
  final runes = name.runes.toList();
  if (runes.length == 4 && runes.every((r) => r > 0x7F)) {
    return '${String.fromCharCodes(runes.sublist(0, 2))}\n'
        '${String.fromCharCodes(runes.sublist(2))}';
  }
  return name;
}

/// 选推侧栏聚合页控制器（对应分区页的左竖栏 + 右内容区架构）
class BiliFeedHubController extends GetxController
    with GetTickerProviderStateMixin, ScrollOrRefreshMixin {
  /// 当尚未挂载 [BiliFeedHubPage] 时，由 `HomeController.jumpToCuratedChannel` 暂存的目标频道 ID
  static String? pendingInitialChannelId;

  late List<BiliFeedChannel> channels;
  late TabController tabController;
  final RxInt activeTabIndex = 0.obs;
  final RxInt channelsRevision = 0.obs;
  final RxBool horizontalCard = Pref.curatedFeedSidebarHorizontalCard.obs;

  void setHorizontalCard(bool value) {
    if (horizontalCard.value != value) {
      horizontalCard.value = value;
    }
  }

  final List<TabController> _staleTabControllers = <TabController>[];
  late final ScrollController _emptyScrollController = ScrollController();

  String? get activeChannelId {
    final idx = activeTabIndex.value;
    if (channels.isEmpty || idx < 0 || idx >= channels.length) return null;
    return channels[idx].id;
  }

  BiliFeedController? get currentFeedController {
    final chId = activeChannelId;
    if (chId == null) return null;
    return Get.putOrFind<BiliFeedController>(
      () => BiliFeedController(
        channelId: chId,
        deferInitialLoadUntilActive: true,
      ),
      tag: 'curated_$chId',
    );
  }

  @override
  ScrollController get scrollController =>
      currentFeedController?.scrollController ?? _emptyScrollController;

  @override
  void onInit() {
    super.onInit();
    channels = BiliFeedStorage.getChannels().where((c) => c.enabled).toList();
    final targetId = pendingInitialChannelId;
    pendingInitialChannelId = null;
    int initIdx = 0;
    if (targetId != null) {
      final found = channels.indexWhere((c) => c.id == targetId);
      if (found >= 0) initIdx = found;
    }
    tabController = TabController(
      initialIndex: channels.isEmpty ? 0 : initIdx,
      length: channels.length,
      vsync: this,
    )..addListener(_onTabChanged);
    activeTabIndex.value = channels.isEmpty ? 0 : initIdx;
    _syncForegroundIfParentActive();
  }

  bool _isParentCuratedTabActive() {
    if (!Get.isRegistered<HomeController>()) return true;
    final homeCtr = Get.find<HomeController>();
    final idx = homeCtr.activeTabIndex.value;
    return idx >= 0 &&
        idx < homeCtr.tabEntries.length &&
        homeCtr.tabEntries[idx].type == HomeTabType.curated;
  }

  void _syncForegroundIfParentActive() {
    if (_isParentCuratedTabActive()) {
      BiliFeedRequestScheduler.instance.setForegroundChannel(activeChannelId);
    }
  }

  void _onTabChanged() {
    if (activeTabIndex.value != tabController.index) {
      activeTabIndex.value = tabController.index;
      _syncForegroundIfParentActive();
    }
  }

  /// 同步启用频道列表并可选定位到 [targetChannelId]
  void reloadChannels({String? targetChannelId}) {
    final desiredId = targetChannelId ?? activeChannelId;
    final newChannels = BiliFeedStorage.getChannels()
        .where((c) => c.enabled)
        .toList();
    int newIdx = desiredId != null
        ? newChannels.indexWhere((c) => c.id == desiredId)
        : -1;
    if (newIdx < 0) newIdx = 0;
    if (newChannels.isEmpty) newIdx = 0;

    final oldController = tabController..removeListener(_onTabChanged);
    _staleTabControllers.add(oldController);
    channels = newChannels;
    tabController = TabController(
      initialIndex: newIdx,
      length: channels.length,
      vsync: this,
    )..addListener(_onTabChanged);
    activeTabIndex.value = newIdx;
    _syncForegroundIfParentActive();
    channelsRevision.value++;
  }

  /// 切换至指定启用频道，成功返回 true
  bool selectChannel(String channelId) {
    int idx = channels.indexWhere((c) => c.id == channelId);
    if (idx < 0) {
      reloadChannels(targetChannelId: channelId);
      idx = channels.indexWhere((c) => c.id == channelId);
      return idx >= 0;
    }
    if (tabController.index != idx) {
      reloadChannels(targetChannelId: channelId);
    } else if (activeTabIndex.value != idx) {
      activeTabIndex.value = idx;
      _syncForegroundIfParentActive();
    }
    return true;
  }

  void scheduleDisposeStaleTabControllers() {
    if (_staleTabControllers.isEmpty) return;
    final toDispose = List<TabController>.from(_staleTabControllers);
    _staleTabControllers.clear();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final ctr in toDispose) {
        if (!identical(ctr, tabController)) {
          ctr.dispose();
        }
      }
    });
  }

  @override
  void animateToTop() => currentFeedController?.animateToTop();

  @override
  Future<void> onRefresh() =>
      currentFeedController?.onRefresh() ?? Future.value();

  @override
  Future<void> showRefresh() =>
      currentFeedController?.showRefresh() ?? Future.value();

  @override
  void onClose() {
    for (final ctr in _staleTabControllers) {
      if (!identical(ctr, tabController)) {
        ctr.dispose();
      }
    }
    _staleTabControllers.clear();
    tabController.removeListener(_onTabChanged);
    tabController.dispose();
    _emptyScrollController.dispose();
    super.onClose();
  }
}

/// 选推侧栏聚合页：左侧窄竖排频道栏（仿分区页），右侧双列（或宽屏多列）选推视频流
class BiliFeedHubPage extends StatefulWidget {
  const BiliFeedHubPage({super.key});

  @override
  State<BiliFeedHubPage> createState() => _BiliFeedHubPageState();
}

class _BiliFeedHubPageState extends State<BiliFeedHubPage>
    with AutomaticKeepAliveClientMixin {
  final BiliFeedHubController _hubController = Get.putOrFind(
    BiliFeedHubController.new,
  );

  int _selectedIndexBeforeTap = -1;

  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return Obx(() {
      _hubController.channelsRevision.value;
      final useHorizontalCard = _hubController.horizontalCard.value;
      _hubController.scheduleDisposeStaleTabControllers();
      final channels = _hubController.channels;
      if (channels.isEmpty) {
        return const SizedBox.shrink();
      }
      return Row(
        children: [
          _buildVerticalTabBar(context, channels),
          Expanded(
            child: TabBarView(
              physics: const NeverScrollableScrollPhysics(),
              controller: _hubController.tabController,
              children: channels
                  .map(
                    (ch) => KeyedSubtree(
                      key: ValueKey('curated_hub_${ch.id}'),
                      child: BiliFeedPage(
                        key: ValueKey('curated_${ch.id}'),
                        channelId: ch.id,
                        isSidebarMode: true,
                        useHorizontalCard: useHorizontalCard,
                      ),
                    ),
                  )
                  .toList(),
            ),
          ),
        ],
      );
    });
  }

  Widget _buildVerticalTabBar(
    BuildContext context,
    List<BiliFeedChannel> channels,
  ) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) =>
          _selectedIndexBeforeTap = _hubController.tabController.index,
      child: VerticalTabBar(
        dividerWidth: 0,
        isScrollable: true,
        indicatorWeight: 3,
        indicatorSize: .tab,
        controller: _hubController.tabController,
        padding: EdgeInsets.only(
          bottom: MediaQuery.paddingOf(context).bottom + 105,
        ),
        tabs: channels.map((ch) {
          final formatted = formatSidebarChannelLabel(ch.name);
          final isCompact = ch.name.trim().runes.length > 2;
          return VerticalTab(
            width: 51,
            child: Text(
              formatted,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: isCompact ? 12.5 : 14.5,
                height: isCompact ? 1.2 : 1.25,
              ),
            ),
          );
        }).toList(),
        onTap: (index) {
          feedBack();
          final isTapCurrent = index == _selectedIndexBeforeTap;
          _selectedIndexBeforeTap = -1;
          if (isTapCurrent) {
            _hubController.animateToTop();
          } else {
            _hubController.tabController.animateTo(index);
          }
        },
      ),
    );
  }
}
