import 'dart:async';
import 'dart:math';

import 'package:PiliPlus/bili_feed/bili_feed_hook.dart';
import 'package:PiliPlus/bili_feed/core/bili_feed_request_scheduler.dart';
import 'package:PiliPlus/bili_feed/core/bili_route_history_observer.dart';
import 'package:PiliPlus/http/api.dart';
import 'package:PiliPlus/http/init.dart';
import 'package:PiliPlus/models/common/home_tab_type.dart';
import 'package:PiliPlus/models/common/nav_bar_config.dart';
import 'package:PiliPlus/pages/common/common_controller.dart';
import 'package:PiliPlus/pages/main/controller.dart';
import 'package:PiliPlus/services/account_service.dart';
import 'package:PiliPlus/utils/extension/get_ext.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:PiliPlus/utils/wbi_sign.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

/// 从设置页或频道管理页跳转至首页对应选推 Tab 的结果
enum CuratedChannelJumpResult {
  success(''),
  channelDisabled('该频道未启用，请先在选推频道管理中开启'),
  curatedTabHidden('首页标签页未开启「选推」，请在首页标签页设置中启用'),
  homeNavHidden('底部导航栏未开启「首页」，无法跳转'),
  homeUnavailable('首页尚未初始化，请返回首页查看')
  ;

  final String message;
  const CuratedChannelJumpResult(this.message);

  bool get isSuccess => this == CuratedChannelJumpResult.success;
}

class HomeController extends GetxController
    with GetTickerProviderStateMixin, ScrollOrRefreshMixin {
  late List<HomeTabEntry> tabEntries;
  List<HomeTabType> get tabs => tabEntries.map((e) => e.type).toList();
  final RxInt tabsRevision = 0.obs;
  final RxInt activeTabIndex = 0.obs;
  late TabController tabController;

  RxBool? showTopBar;
  late final bool hideTopBar;

  bool enableSearchWord = Pref.enableSearchWord;
  late final RxString defaultSearch = ''.obs;
  late int lateCheckSearchAt = 0;

  late final ScrollController _emptyScrollController = ScrollController();

  bool _hasPendingReload = false;
  String? _pendingTargetEntryKey;
  final List<TabController> _staleTabControllers = <TabController>[];
  bool _disposeStaleScheduled = false;

  bool get isEmptyTabs => tabEntries.isEmpty;

  ScrollOrRefreshMixin? get _currentController =>
      (tabEntries.isNotEmpty && tabController.index < tabEntries.length)
      ? tabEntries[tabController.index].ctr()
      : null;

  @override
  ScrollController get scrollController =>
      _currentController?.scrollController ?? _emptyScrollController;

  AccountService accountService = Get.find<AccountService>();

  @override
  void onInit() {
    super.onInit();

    hideTopBar = !Pref.useSideBar && Pref.hideTopBar;
    if (hideTopBar) {
      final mainCtr = Get.find<MainController>();
      switch (mainCtr.barHideType) {
        case .instant:
          showTopBar = RxBool(true);
        case .sync:
          mainCtr.barOffset ??= RxDouble(0.0);
      }
    }

    if (enableSearchWord) {
      lateCheckSearchAt = DateTime.now().millisecondsSinceEpoch;
      querySearchDefault();
    }

    setTabConfig();
    BiliRouteHistoryObserver.instance.addRootReturnListener(
      flushPendingReloadTabs,
    );
  }

  @override
  void animateToTop() => _currentController?.animateToTop();

  @override
  Future<void> onRefresh() => _currentController?.onRefresh() ?? Future.value();

  @override
  Future<void> showRefresh() =>
      _currentController?.showRefresh() ?? Future.value();

  @override
  void toTopOrRefresh() {
    if (isEmptyTabs) return;
    super.toTopOrRefresh();
  }

  List<HomeTabEntry> _buildTabEntries() {
    final rawSort = GStorage.setting.get(SettingBoxKey.tabBarSort) as List?;
    final baseTypes = rawSort != null
        ? rawSort.map((i) => HomeTabType.values[i]).toList()
        : HomeTabType.values;

    final entries = <HomeTabEntry>[];
    for (final type in baseTypes) {
      if (type == HomeTabType.curated) {
        final channels =
            BiliFeedStorage.getChannels().where((c) => c.enabled).toList();
        for (final channel in channels) {
          final chId = channel.id;
          entries.add(
            HomeTabEntry(
              type: HomeTabType.curated,
              label: channel.name,
              channelId: chId,
              ctr: () => Get.putOrFind<BiliFeedController>(
                () => BiliFeedController(
                  channelId: chId,
                  deferInitialLoadUntilActive: true,
                ),
                tag: 'curated_$chId',
              ),
              pageBuilder: () => CuratedFeedPage(
                key: ValueKey('curated_$chId'),
                channelId: chId,
              ),
            ),
          );
        }
      } else {
        entries.add(
          HomeTabEntry(
            type: type,
            label: type.label,
            ctr: type.ctr,
            pageBuilder: () => type.page,
          ),
        );
      }
    }

    return entries;
  }

  void _syncForegroundCuratedChannel(int index) {
    final String? channelId =
        (index >= 0 &&
            index < tabEntries.length &&
            tabEntries[index].type == HomeTabType.curated)
        ? tabEntries[index].channelId
        : null;
    BiliFeedRequestScheduler.instance.setForegroundChannel(channelId);
  }

  void _onTabChanged() {
    if (activeTabIndex.value != tabController.index) {
      activeTabIndex.value = tabController.index;
      _syncForegroundCuratedChannel(tabController.index);
    }
  }

  void setTabConfig() {
    tabEntries = _buildTabEntries();
    final rcmdIdx = tabEntries.indexWhere((e) => e.type == HomeTabType.rcmd);
    final initIdx = max(0, rcmdIdx);
    tabController = TabController(
      initialIndex: initIdx,
      length: tabEntries.length,
      vsync: this,
    )..addListener(_onTabChanged);
    activeTabIndex.value = initIdx;
    _syncForegroundCuratedChannel(initIdx);
  }

  bool _isCuratedTabEnabledInHome() {
    final rawSort = GStorage.setting.get(SettingBoxKey.tabBarSort) as List?;
    if (rawSort == null) return true;
    return rawSort.contains(HomeTabType.curated.index);
  }

  /// 热更新首页 Tab 栏（在选推频道增删、改名、排序或启停后调用，无需重启 App）。
  ///
  /// 若当前首页被子页面（如关于页/设置页/频道管理页）覆盖，则延迟至退回首页根路由时再执行，
  /// 避免离屏状态下 `TabBarView` 误挂新 Tab 导致 GetX 将其控制器错误绑定到子路由并在 pop 时销毁。
  void reloadTabs({String? targetEntryKey}) {
    if (BiliRouteHistoryObserver.instance.isCoveredByPageRoute) {
      _hasPendingReload = true;
      if (targetEntryKey != null) {
        _pendingTargetEntryKey = targetEntryKey;
      }
      return;
    }
    _hasPendingReload = false;
    _pendingTargetEntryKey = null;
    _applyReloadTabs(targetEntryKey: targetEntryKey);
  }

  /// 退回首页根路由时冲刷挂起的 Tab 重载（此时 `Get.routing.current` 已恢复为根路由）
  void flushPendingReloadTabs() {
    if (!_hasPendingReload ||
        BiliRouteHistoryObserver.instance.isCoveredByPageRoute) {
      return;
    }
    final target = _pendingTargetEntryKey;
    _hasPendingReload = false;
    _pendingTargetEntryKey = null;
    _applyReloadTabs(targetEntryKey: target);
  }

  void _applyReloadTabs({String? targetEntryKey}) {
    final currentKey =
        targetEntryKey ??
        ((tabEntries.isNotEmpty && tabController.index < tabEntries.length)
            ? tabEntries[tabController.index].entryKey
            : null);
    final newEntries = _buildTabEntries();
    int newIndex = currentKey != null
        ? newEntries.indexWhere((e) => e.entryKey == currentKey)
        : -1;
    if (newIndex < 0) {
      newIndex = max(0, newEntries.indexWhere((e) => e.type == HomeTabType.rcmd));
    }

    final oldController = tabController
      ..removeListener(_onTabChanged);
    _staleTabControllers.add(oldController);
    tabEntries = newEntries;
    tabController = TabController(
      initialIndex: newIndex,
      length: tabEntries.length,
      vsync: this,
    )..addListener(_onTabChanged);
    activeTabIndex.value = newIndex;
    _syncForegroundCuratedChannel(newIndex);
    tabsRevision.value++;
  }

  /// 仅在 `HomePage.build()` 已将新 `tabController` 交给 `TabBar`/`TabBarView` 后，
  /// 于帧末安全释放旧的 `TabController`，杜绝离屏未重建时提前 dispose 引发空指针崩溃。
  void scheduleDisposeStaleTabControllers() {
    if (_staleTabControllers.isEmpty || _disposeStaleScheduled) return;
    _disposeStaleScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _disposeStaleScheduled = false;
      final toDispose = List<TabController>.from(_staleTabControllers);
      _staleTabControllers.clear();
      for (final ctr in toDispose) {
        if (!identical(ctr, tabController)) {
          ctr.dispose();
        }
      }
    });
  }

  /// 切换到首页对应的选推频道 Tab（必要时先热同步 Tab 列表并切回首页主导航，直接定位到位）
  CuratedChannelJumpResult jumpToCuratedChannel(String channelId) {
    if (!_isCuratedTabEnabledInHome()) {
      return CuratedChannelJumpResult.curatedTabHidden;
    }

    MainController? mainCtr;
    int homeNavIdx = -1;
    if (Get.isRegistered<MainController>()) {
      mainCtr = Get.find<MainController>();
      homeNavIdx = mainCtr.navigationBars.indexOf(NavigationBarType.home);
      if (homeNavIdx == -1) {
        return CuratedChannelJumpResult.homeNavHidden;
      }
    }

    final targetKey = 'curated_$channelId';
    if (BiliRouteHistoryObserver.instance.isCoveredByPageRoute) {
      final channel = BiliFeedStorage.getChannel(channelId);
      if (channel == null || !channel.enabled) {
        return CuratedChannelJumpResult.channelDisabled;
      }
      if (mainCtr != null) {
        if (mainCtr.selectedIndex.value != homeNavIdx) {
          mainCtr.setIndex(homeNavIdx, animate: false);
        }
        showTopBar?.value = true;
        mainCtr.barOffset?.value = 0.0;
      }
      reloadTabs(targetEntryKey: targetKey);
      return CuratedChannelJumpResult.success;
    }

    int targetIdx = tabEntries.indexWhere(
      (e) => e.type == HomeTabType.curated && e.channelId == channelId,
    );
    if (targetIdx < 0) {
      reloadTabs(targetEntryKey: targetKey);
      targetIdx = tabEntries.indexWhere(
        (e) => e.type == HomeTabType.curated && e.channelId == channelId,
      );
      if (targetIdx < 0) {
        return CuratedChannelJumpResult.channelDisabled;
      }
    }

    if (mainCtr != null) {
      if (mainCtr.selectedIndex.value != homeNavIdx) {
        mainCtr.setIndex(homeNavIdx, animate: false);
      }
      showTopBar?.value = true;
      mainCtr.barOffset?.value = 0.0;
    }

    if (tabController.index != targetIdx) {
      // 直接通过新 TabController(initialIndex: targetIdx) 触发 TabBarView.didUpdateWidget 的
      // _jumpToPage(targetIdx) 真正 0ms 瞬切，避免 `tabController.index = targetIdx` 触发
      // Flutter TabBarView._warpToCurrentIndex() 的 300ms 补动画与子页换位闪烁。
      reloadTabs(targetEntryKey: targetKey);
    } else if (activeTabIndex.value != targetIdx) {
      activeTabIndex.value = targetIdx;
      _syncForegroundCuratedChannel(targetIdx);
    }
    return CuratedChannelJumpResult.success;
  }

  /// 从任意页面直达首页对应选推 Tab（兼容默认页非首页导致 HomeController 尚未初始化的场景）
  static CuratedChannelJumpResult jumpToCuratedChannelFromAnywhere(
    String channelId,
  ) {
    if (Get.isRegistered<MainController>()) {
      final mainCtr = Get.find<MainController>();
      if (!mainCtr.navigationBars.contains(NavigationBarType.home)) {
        return CuratedChannelJumpResult.homeNavHidden;
      }
      return mainCtr.homeController.jumpToCuratedChannel(channelId);
    }
    if (Get.isRegistered<HomeController>()) {
      return Get.find<HomeController>().jumpToCuratedChannel(channelId);
    }
    return CuratedChannelJumpResult.homeUnavailable;
  }

  @override
  void dispose() {
    BiliFeedRequestScheduler.instance.setForegroundChannel(null);
    BiliRouteHistoryObserver.instance.removeRootReturnListener(
      flushPendingReloadTabs,
    );
    for (final ctr in _staleTabControllers) {
      if (!identical(ctr, tabController)) {
        ctr.dispose();
      }
    }
    _staleTabControllers.clear();
    tabController.removeListener(_onTabChanged);
    tabController.dispose();
    _emptyScrollController.dispose();
    super.dispose();
  }

  Future<void> querySearchDefault() async {
    try {
      final res = await Request().get(
        Api.searchDefault,
        queryParameters: await WbiSign.makSign({'web_location': 333.1365}),
      );
      if (res.data['code'] == 0) {
        defaultSearch.value = res.data['data']?['name'] ?? '';
        // defaultSearch.value = res.data['data']?['show_name'] ?? '';
      }
    } catch (_) {}
  }
}
