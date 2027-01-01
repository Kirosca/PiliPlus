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

  /// 记录各一级分组当前激活的二级子频道 ID（key = groupId, value = channelId）
  final RxMap<String, String> activeSubChannelByGroupId = <String, String>{}.obs;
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
  final Set<String> _pendingRemovedChannelIds = <String>{};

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
        final topItems = BiliFeedStorage.getTopLevelEntries();
        for (final item in topItems) {
          switch (item) {
            case BiliFeedStandaloneItem(:final channel):
              if (!channel.enabled) continue;
              final chId = channel.id;
              entries.add(
                HomeTabEntry(
                  type: HomeTabType.curated,
                  label: channel.name,
                  channelId: chId,
                  ctr: () => _putOrFindCuratedController(chId),
                  pageBuilder: () => CuratedFeedPage(
                    key: ValueKey('curated_$chId'),
                    channelId: chId,
                  ),
                ),
              );
            case BiliFeedGroupItem(:final group, :final channels):
              if (!group.enabled) continue;
              final enabledSubs = channels
                  .where((c) => c.enabled)
                  .toList(growable: false);
              if (enabledSubs.isEmpty) continue;
              final gid = group.id;
              final subIds = enabledSubs
                  .map((c) => c.id)
                  .toList(growable: false);
              final currentSub = activeSubChannelByGroupId[gid];
              if (currentSub == null || !subIds.contains(currentSub)) {
                activeSubChannelByGroupId[gid] = subIds.first;
              }
              entries.add(
                HomeTabEntry(
                  type: HomeTabType.curated,
                  label: group.name,
                  groupId: gid,
                  subChannelIds: subIds,
                  ctr: () {
                    final activeSubId = activeSubChannelByGroupId[gid];
                    final resolvedId =
                        (activeSubId != null && subIds.contains(activeSubId))
                        ? activeSubId
                        : subIds.first;
                    return _putOrFindCuratedController(resolvedId);
                  },
                  pageBuilder: () => BiliFeedGroupPage(
                    key: ValueKey('curated_group_$gid'),
                    groupId: gid,
                    channels: enabledSubs,
                  ),
                ),
              );
          }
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

  BiliFeedController _putOrFindCuratedController(String chId) =>
      Get.putOrFind<BiliFeedController>(
        () => BiliFeedController(
          channelId: chId,
          deferInitialLoadUntilActive: true,
        ),
        tag: 'curated_$chId',
      );

  /// 切换指定一级分组当前激活的二级子频道，并同步前台调度器优先级
  void setActiveSubChannel(String groupId, String channelId) {
    if (activeSubChannelByGroupId[groupId] != channelId) {
      activeSubChannelByGroupId[groupId] = channelId;
    }
    final activeIdx = activeTabIndex.value;
    if (activeIdx >= 0 &&
        activeIdx < tabEntries.length &&
        tabEntries[activeIdx].groupId == groupId) {
      BiliFeedRequestScheduler.instance.setForegroundChannel(channelId);
    }
  }

  String? _resolveForegroundChannelId(int index) {
    if (index < 0 || index >= tabEntries.length) return null;
    final entry = tabEntries[index];
    if (entry.type != HomeTabType.curated) return null;
    if (entry.isCuratedGroup) {
      final gid = entry.groupId!;
      final activeSub = activeSubChannelByGroupId[gid];
      if (activeSub != null && entry.subChannelIds.contains(activeSub)) {
        return activeSub;
      }
      return entry.subChannelIds.isNotEmpty ? entry.subChannelIds.first : null;
    }
    return entry.channelId;
  }

  void _syncForegroundCuratedChannel(int index) {
    BiliFeedRequestScheduler.instance.setForegroundChannel(
      _resolveForegroundChannelId(index),
    );
  }

  Set<String> _collectCuratedChannelIds(List<HomeTabEntry> entries) {
    final ids = <String>{};
    for (final e in entries) {
      if (e.type != HomeTabType.curated) continue;
      if (e.channelId != null) ids.add(e.channelId!);
      ids.addAll(e.subChannelIds);
    }
    return ids;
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

    final oldCuratedIds = _collectCuratedChannelIds(tabEntries);
    final newCuratedIds = _collectCuratedChannelIds(newEntries);
    final validGroupIds = <String>{
      for (final e in newEntries)
        if (e.groupId != null) e.groupId!,
    };
    activeSubChannelByGroupId.removeWhere((gid, _) => !validGroupIds.contains(gid));
    for (final id in oldCuratedIds) {
      if (!newCuratedIds.contains(id)) {
        BiliFeedRequestScheduler.instance.cancelChannel(id);
        _pendingRemovedChannelIds.add(id);
      }
    }
    // 兼顾此前在设置/频道管理页中被关闭或删除但尚未在 tabEntries 卸载前清理的频道
    for (final ch in BiliFeedStorage.getChannels()) {
      if (!newCuratedIds.contains(ch.id)) {
        BiliFeedRequestScheduler.instance.cancelChannel(ch.id);
        _pendingRemovedChannelIds.add(ch.id);
      }
    }
    _pendingRemovedChannelIds.removeAll(newCuratedIds);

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
    _scheduleCleanupRemovedCuratedControllers();
  }

  /// 帧末清理已从首页 Tab 栏移除的选推频道控制器（等待 HomePage 卸载旧 Tab 后再删除，
  /// 避免在子页面覆盖期间提前 Get.delete 导致复启同一频道时复用已 dispose 的 ScrollController）。
  void _scheduleCleanupRemovedCuratedControllers() {
    if (_pendingRemovedChannelIds.isEmpty) return;
    final candidateIds = Set<String>.from(_pendingRemovedChannelIds);
    _pendingRemovedChannelIds.clear();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (isClosed) return;
      final activeCuratedIds = _collectCuratedChannelIds(tabEntries);
      for (final id in candidateIds) {
        if (activeCuratedIds.contains(id)) continue;
        BiliFeedRequestScheduler.instance.cancelChannel(id);
        final tag = 'curated_$id';
        if (Get.isRegistered<BiliFeedController>(tag: tag)) {
          Get.delete<BiliFeedController>(tag: tag, force: true);
        }
      }
    });
  }

  /// 仅在 `HomePage.build()` 已将新 `tabController` 交给 `TabBar`/`TabBarView` 后，
  /// 同步拍下已脱离树节点的旧 `TabController` 快照并于帧末安全释放，
  /// 杜绝同帧二次 reloadTabs 时误把尚未从 Widget 树摘除的中间 TabController 提前 dispose。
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

    final channel = BiliFeedStorage.getChannel(channelId);
    if (channel == null || !channel.enabled) {
      return CuratedChannelJumpResult.channelDisabled;
    }
    final group = channel.groupId != null
        ? BiliFeedStorage.getGroup(channel.groupId!)
        : null;
    if (group != null && !group.enabled) {
      return CuratedChannelJumpResult.channelDisabled;
    }
    if (group != null) {
      activeSubChannelByGroupId[group.id] = channelId;
    }
    final targetKey = group != null
        ? 'curated_group_${group.id}'
        : 'curated_$channelId';

    if (BiliRouteHistoryObserver.instance.isCoveredByPageRoute) {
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
      (e) => e.type == HomeTabType.curated && e.containsChannel(channelId),
    );
    if (targetIdx < 0) {
      reloadTabs(targetEntryKey: targetKey);
      targetIdx = tabEntries.indexWhere(
        (e) => e.type == HomeTabType.curated && e.containsChannel(channelId),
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
    } else {
      if (activeTabIndex.value != targetIdx) {
        activeTabIndex.value = targetIdx;
      }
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
  void onClose() {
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
    _pendingRemovedChannelIds.clear();
    tabController.removeListener(_onTabChanged);
    tabController.dispose();
    _emptyScrollController.dispose();
    super.onClose();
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
