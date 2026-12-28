import 'dart:async';
import 'dart:math';

import 'package:PiliPlus/bili_feed/bili_feed_hook.dart';
import 'package:PiliPlus/http/api.dart';
import 'package:PiliPlus/http/init.dart';
import 'package:PiliPlus/models/common/home_tab_type.dart';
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

  /// 热更新首页 Tab 栏（在选推频道增删、改名、排序或启停后调用，无需重启 App）
  void reloadTabs() {
    final currentKey =
        (tabEntries.isNotEmpty && tabController.index < tabEntries.length)
            ? tabEntries[tabController.index].entryKey
            : null;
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

  @override
  void dispose() {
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
