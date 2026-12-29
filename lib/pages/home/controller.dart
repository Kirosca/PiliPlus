import 'dart:async';
import 'dart:math';

import 'package:PiliPlus/bili_feed/bili_feed_hook.dart';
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
  Timer? _pendingTabJumpTimer;

  static const Duration _curatedJumpAnimDuration = Duration(milliseconds: 420);
  static const Curve _curatedJumpAnimCurve = Curves.easeOutCubic;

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
                () => BiliFeedController(channelId: chId),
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

  void _onTabChanged() {
    if (activeTabIndex.value != tabController.index) {
      activeTabIndex.value = tabController.index;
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
  }

  bool _isCuratedTabEnabledInHome() {
    final rawSort = GStorage.setting.get(SettingBoxKey.tabBarSort) as List?;
    if (rawSort == null) return true;
    return rawSort.contains(HomeTabType.curated.index);
  }

  /// 热更新首页 Tab 栏（在选推频道增删、改名、排序或启停后调用，无需重启 App）
  void reloadTabs({String? targetEntryKey}) {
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

    final oldController = tabController;
    oldController.removeListener(_onTabChanged);
    tabEntries = newEntries;
    tabController = TabController(
      initialIndex: newIndex,
      length: tabEntries.length,
      vsync: this,
    )..addListener(_onTabChanged);
    activeTabIndex.value = newIndex;
    tabsRevision.value++;
    WidgetsBinding.instance.addPostFrameCallback((_) => oldController.dispose());
  }

  /// 切换到首页对应的选推频道 Tab（必要时先热同步 Tab 列表并切回首页主导航）
  /// 默认使用柔和的 `easeOutCubic` 滑屏动效模拟人手切换；可通过 [animationDelay]
  /// 与页面退场动画衔接，让用户在退回首页时清晰看到顺滑切过去的动态过程。
  CuratedChannelJumpResult jumpToCuratedChannel(
    String channelId, {
    bool animate = true,
    Duration animationDelay = Duration.zero,
  }) {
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

    int targetIdx = tabEntries.indexWhere(
      (e) => e.type == HomeTabType.curated && e.channelId == channelId,
    );
    if (targetIdx < 0) {
      // 若需开启动效，则热重载时保留原选中 Tab 作为滑动起点
      reloadTabs(targetEntryKey: animate ? null : 'curated_$channelId');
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

    _pendingTabJumpTimer?.cancel();
    _pendingTabJumpTimer = null;

    if (tabController.index == targetIdx) {
      if (activeTabIndex.value != targetIdx) {
        activeTabIndex.value = targetIdx;
      }
      return CuratedChannelJumpResult.success;
    }

    if (!animate) {
      tabController.index = targetIdx;
      if (activeTabIndex.value != targetIdx) {
        activeTabIndex.value = targetIdx;
      }
      return CuratedChannelJumpResult.success;
    }

    void runAnimatedSwitch() {
      if (isClosed) return;
      final idx = tabEntries.indexWhere(
        (e) => e.type == HomeTabType.curated && e.channelId == channelId,
      );
      if (idx < 0 || idx >= tabController.length) return;
      if (tabController.index == idx) return;
      tabController.animateTo(
        idx,
        duration: _curatedJumpAnimDuration,
        curve: _curatedJumpAnimCurve,
      );
    }

    if (animationDelay > Duration.zero) {
      _pendingTabJumpTimer = Timer(animationDelay, () {
        _pendingTabJumpTimer = null;
        runAnimatedSwitch();
      });
    } else {
      runAnimatedSwitch();
    }
    return CuratedChannelJumpResult.success;
  }

  /// 从任意页面直达首页对应选推 Tab（兼容默认页非首页导致 HomeController 尚未初始化的场景）
  static CuratedChannelJumpResult jumpToCuratedChannelFromAnywhere(
    String channelId, {
    bool animate = true,
    Duration animationDelay = Duration.zero,
  }) {
    if (Get.isRegistered<MainController>()) {
      final mainCtr = Get.find<MainController>();
      if (!mainCtr.navigationBars.contains(NavigationBarType.home)) {
        return CuratedChannelJumpResult.homeNavHidden;
      }
      return mainCtr.homeController.jumpToCuratedChannel(
        channelId,
        animate: animate,
        animationDelay: animationDelay,
      );
    }
    if (Get.isRegistered<HomeController>()) {
      return Get.find<HomeController>().jumpToCuratedChannel(
        channelId,
        animate: animate,
        animationDelay: animationDelay,
      );
    }
    return CuratedChannelJumpResult.homeUnavailable;
  }

  @override
  void dispose() {
    _pendingTabJumpTimer?.cancel();
    _pendingTabJumpTimer = null;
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
