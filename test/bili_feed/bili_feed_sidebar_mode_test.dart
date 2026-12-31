import 'dart:io';

import 'package:PiliPlus/bili_feed/core/bili_feed_cache_store.dart';
import 'package:PiliPlus/bili_feed/core/bili_feed_request_scheduler.dart';
import 'package:PiliPlus/bili_feed/core/bili_history_progress_service.dart';
import 'package:PiliPlus/bili_feed/core/bili_route_history_observer.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_channel.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_rule.dart';
import 'package:PiliPlus/bili_feed/page/bili_feed_channels_view.dart';
import 'package:PiliPlus/bili_feed/page/bili_feed_hub_view.dart';
import 'package:PiliPlus/bili_feed/page/bili_feed_view.dart';
import 'package:PiliPlus/models/common/home_tab_type.dart';
import 'package:PiliPlus/pages/home/controller.dart';
import 'package:PiliPlus/services/account_service.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('piliplus-feed-sidebar-');
    Hive.init(tempDir.path);
    GStorage.regAdapter();
    GStorage.setting = await Hive.openBox('setting');
    GStorage.localCache = await Hive.openBox('localCache');
    GStorage.userInfo = await Hive.openBox('userInfo');
    BiliHistoryProgressService.instance.debugMidProvider = () => null;
    BiliFeedCacheStore.instance.debugDirectoryProvider = () async => tempDir;
  });

  setUp(() async {
    BiliFeedRequestScheduler.instance.cancelAll();
    BiliRouteHistoryObserver.instance.clearForTest();
    BiliFeedHubController.pendingInitialChannelId = null;
    Get.reset();
    await GStorage.setting.clear().timeout(const Duration(seconds: 2));
    await GStorage.localCache.clear().timeout(const Duration(seconds: 2));
    await GStorage.userInfo.clear().timeout(const Duration(seconds: 2));
    await GStorage.setting.put(SettingBoxKey.enableSearchWord, false);
    await GStorage.setting.put(SettingBoxKey.hideTopBar, false);
    BiliFeedLayoutPrefs.syncFromStorage();
  });

  tearDownAll(() async {
    BiliFeedCacheStore.instance.resetForTest();
    BiliHistoryProgressService.instance.resetForTest();
    try {
      await Hive.close().timeout(const Duration(seconds: 2));
    } catch (_) {}
    try {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    } catch (_) {}
  });

  group('formatSidebarChannelLabel', () {
    test('2 字直出，4 字全宽中文自动 2x2 折行，ASCII/混合保持原样', () {
      expect(formatSidebarChannelLabel('科普'), '科普');
      expect(formatSidebarChannelLabel('硬核科普'), '硬核\n科普');
      expect(formatSidebarChannelLabel(' 编程开发 '), '编程\n开发');
      expect(formatSidebarChannelLabel('AI前沿'), 'AI前沿');
      expect(formatSidebarChannelLabel('纪录片'), '纪录片');
    });
  });

  group('HomeController 选推左侧分栏聚合模式', () {
    test('开启侧栏聚合后多个启用频道合并为单个「选推」Tab，且全关闭时不展示', () async {
      await GStorage.setting.put(SettingBoxKey.curatedFeedSidebarMode, true);
      await BiliFeedStorage.saveChannels([
        BiliFeedChannel(id: 'ch_a', name: '科普', enabled: true, order: 0),
        BiliFeedChannel(id: 'ch_b', name: '硬核科普', enabled: true, order: 1),
        BiliFeedChannel(id: 'ch_c', name: '关闭项', enabled: false, order: 2),
      ]);
      Get.put(AccountService());
      final homeCtr = Get.put(HomeController());

      final curatedEntries = homeCtr.tabEntries
          .where((e) => e.type == HomeTabType.curated)
          .toList();
      expect(curatedEntries.length, 1);
      expect(curatedEntries.first.label, '选推');
      expect(curatedEntries.first.channelId, isNull);

      // 关闭全部频道并重载后，不应残留「选推」Tab
      await BiliFeedStorage.saveChannels([
        BiliFeedChannel(id: 'ch_a', name: '科普', enabled: false, order: 0),
      ]);
      homeCtr.reloadTabs();
      expect(
        homeCtr.tabEntries.where((e) => e.type == HomeTabType.curated),
        isEmpty,
      );
    });

    test('侧栏聚合模式下 jumpToCuratedChannel 精准切到首页选推 Tab 并定位子频道', () async {
      await GStorage.setting.put(SettingBoxKey.curatedFeedSidebarMode, true);
      await BiliFeedStorage.saveChannels([
        BiliFeedChannel(id: 'ch_a', name: '科普', enabled: true, order: 0),
        BiliFeedChannel(id: 'ch_b', name: '历史人文', enabled: true, order: 1),
      ]);
      Get.put(AccountService());
      final homeCtr = Get.put(HomeController());

      final result = homeCtr.jumpToCuratedChannel('ch_b');
      expect(result, CuratedChannelJumpResult.success);
      expect(
        homeCtr.tabEntries[homeCtr.activeTabIndex.value].type,
        HomeTabType.curated,
      );

      // BiliFeedHubController 尚未注册时，应通过 pendingInitialChannelId 延迟命中
      final hubCtr = Get.put(BiliFeedHubController());
      expect(hubCtr.activeChannelId, 'ch_b');

      // 已注册后再次跳转应直接切换
      final result2 = homeCtr.jumpToCuratedChannel('ch_a');
      expect(result2, CuratedChannelJumpResult.success);
      expect(hubCtr.activeChannelId, 'ch_a');
    });

    test('从顶部平铺模式热切换至侧栏聚合模式时保留当前选推频道', () async {
      await GStorage.setting.put(SettingBoxKey.curatedFeedSidebarMode, false);
      await BiliFeedStorage.saveChannels([
        BiliFeedChannel(id: 'ch_a', name: '科普', enabled: true, order: 0),
        BiliFeedChannel(id: 'ch_b', name: '数码评测', enabled: true, order: 1),
      ]);
      Get.put(AccountService());
      final homeCtr = Get.put(HomeController())
        ..jumpToCuratedChannel('ch_b');
      expect(
        homeCtr.tabEntries[homeCtr.activeTabIndex.value].channelId,
        'ch_b',
      );

      // 切换至侧栏聚合模式并重载 Tab
      await GStorage.setting.put(SettingBoxKey.curatedFeedSidebarMode, true);
      homeCtr.reloadTabs();

      expect(
        homeCtr.tabEntries[homeCtr.activeTabIndex.value].type,
        HomeTabType.curated,
      );
      expect(
        homeCtr.tabEntries[homeCtr.activeTabIndex.value].channelId,
        isNull,
      );
      final hubCtr = Get.put(BiliFeedHubController());
      expect(hubCtr.activeChannelId, 'ch_b');
    });
  });

  group('选推频道管理页侧栏模式菜单 Widget 测试', () {
    testWidgets('点击右上角「返回首页」按钮直接弹回根首页且不改变当前首页 Tab', (tester) async {
      await tester.runAsync(() async {
        await BiliFeedStorage.saveChannels([
          BiliFeedChannel(id: 'ch_a', name: '科普', enabled: true, order: 0),
        ]);
      });
      Get.put(AccountService());
      final homeCtr = Get.put(HomeController());
      final initialTabIndex = homeCtr.activeTabIndex.value;
      final observer = BiliRouteHistoryObserver.instance;

      await tester.pumpWidget(
        GetMaterialApp(
          navigatorObservers: [observer],
          builder: FlutterSmartDialog.init(),
          home: Builder(
            builder: (ctx) => Scaffold(
              body: ElevatedButton(
                onPressed: () {
                  Navigator.of(ctx).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const BiliFeedChannelsPage(),
                    ),
                  );
                },
                child: const Text('首页根节点'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('首页根节点'));
      await tester.pumpAndSettle();
      expect(find.byType(BiliFeedChannelsPage), findsOneWidget);
      expect(find.byTooltip('返回首页'), findsOneWidget);

      await tester.tap(find.byTooltip('返回首页'));
      await tester.pumpAndSettle();

      expect(find.text('首页根节点'), findsOneWidget);
      expect(find.byType(BiliFeedChannelsPage), findsNothing);
      expect(homeCtr.activeTabIndex.value, initialTabIndex);
    });

    testWidgets('点击右上角更多菜单切换侧栏展示立即持久化并更新说明文案', (tester) async {
      await tester.runAsync(() async {
        await BiliFeedStorage.saveChannels([
          BiliFeedChannel(id: 'ch_a', name: '科普', enabled: true, order: 0),
        ]);
      });
      await tester.pumpWidget(
        GetMaterialApp(
          builder: FlutterSmartDialog.init(),
          home: const BiliFeedChannelsPage(),
        ),
      );
      await tester.pumpAndSettle();

      expect(Pref.curatedFeedSidebarMode, isFalse);
      expect(find.textContaining('显示在首页顶部'), findsOneWidget);
      expect(find.text('顶部展示'), findsOneWidget);
      expect(find.text('双列卡片'), findsOneWidget);

      await tester.tap(find.byTooltip('更多'));
      await tester.pumpAndSettle();
      expect(find.text('切换为侧栏展示'), findsOneWidget);
      expect(find.text('切换为横置卡片'), findsOneWidget);
      expect(find.text('导入/导出频道文件'), findsOneWidget);

      await tester.tap(find.text('切换为侧栏展示'));
      for (int i = 0; i < 4; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }
      await tester.pumpAndSettle();

      expect(Pref.curatedFeedSidebarMode, isTrue);
      expect(Pref.curatedFeedHorizontalCard, isFalse);
      expect(BiliFeedLayoutPrefs.horizontalCard.value, isFalse);
      expect(find.textContaining('聚合在首页「选推」左侧分栏'), findsOneWidget);
      expect(find.text('侧栏展示'), findsOneWidget);
      expect(find.text('双列卡片'), findsOneWidget);

      // 顶部与侧栏模式均可通过更多菜单切换双列/横置卡片并即时生效
      await tester.tap(find.byTooltip('更多'));
      await tester.pumpAndSettle();
      expect(find.text('切换为顶部展示'), findsOneWidget);
      expect(find.text('切换为横置卡片'), findsOneWidget);

      await tester.tap(find.text('切换为横置卡片'));
      for (int i = 0; i < 4; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }
      await tester.pumpAndSettle();

      expect(Pref.curatedFeedHorizontalCard, isTrue);
      expect(BiliFeedLayoutPrefs.horizontalCard.value, isTrue);
      expect(find.text('侧栏展示'), findsOneWidget);
      expect(find.text('横置卡片'), findsOneWidget);

      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
    });
  });
}
