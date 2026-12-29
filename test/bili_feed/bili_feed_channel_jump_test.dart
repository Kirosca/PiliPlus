import 'dart:io';

import 'package:PiliPlus/bili_feed/core/bili_feed_cache_store.dart';
import 'package:PiliPlus/bili_feed/core/bili_feed_request_scheduler.dart';
import 'package:PiliPlus/bili_feed/core/bili_history_progress_service.dart';
import 'package:PiliPlus/bili_feed/core/bili_route_history_observer.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_channel.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_rule.dart';
import 'package:PiliPlus/bili_feed/page/bili_feed_channels_view.dart';
import 'package:PiliPlus/bili_feed/page/bili_feed_setting_view.dart';
import 'package:PiliPlus/models/common/home_tab_type.dart';
import 'package:PiliPlus/pages/home/controller.dart';
import 'package:PiliPlus/services/account_service.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('piliplus-feed-jump-');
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
    Get.reset();
    await GStorage.setting.clear();
    await GStorage.localCache.clear();
    await GStorage.userInfo.clear();
    await GStorage.setting.put(SettingBoxKey.enableSearchWord, false);
    await GStorage.setting.put(SettingBoxKey.hideTopBar, false);
  });

  tearDownAll(() async {
    BiliFeedCacheStore.instance.resetForTest();
    BiliHistoryProgressService.instance.resetForTest();
    await Hive.close();
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  Future<HomeController> registerHomeController(
    List<BiliFeedChannel> channels, {
    List<int>? tabBarSort,
  }) async {
    await BiliFeedStorage.saveChannels(channels);
    if (tabBarSort != null) {
      await GStorage.setting.put(SettingBoxKey.tabBarSort, tabBarSort);
    }
    Get.put(AccountService());
    return Get.put(HomeController());
  }

  group('HomeController 选推频道直达跳转', () {
    test('已启用频道直接切换至对应选推 Tab', () async {
      final homeCtr = await registerHomeController([
        BiliFeedChannel(id: 'ch_study', name: '学习', enabled: true, order: 0),
        BiliFeedChannel(id: 'ch_science', name: '理科', enabled: true, order: 1),
      ]);

      final result = homeCtr.jumpToCuratedChannel('ch_science');
      expect(result, CuratedChannelJumpResult.success);

      final expectedIdx = homeCtr.tabEntries.indexWhere(
        (e) => e.type == HomeTabType.curated && e.channelId == 'ch_science',
      );
      expect(expectedIdx, greaterThanOrEqualTo(0));
      expect(homeCtr.tabController.index, expectedIdx);
      expect(homeCtr.activeTabIndex.value, expectedIdx);
    });

    test('新增或新启用频道未同步时，自动热重载 Tab 并直达目标频道', () async {
      final homeCtr = await registerHomeController([
        BiliFeedChannel(id: 'ch_study', name: '学习', enabled: true, order: 0),
      ]);

      // 模拟写入了新启用的频道但尚未手动调用 reloadTabs
      await BiliFeedStorage.saveChannels([
        BiliFeedChannel(id: 'ch_study', name: '学习', enabled: true, order: 0),
        BiliFeedChannel(id: 'ch_new', name: '新频', enabled: true, order: 1),
      ]);

      final result = homeCtr.jumpToCuratedChannel('ch_new');
      expect(result, CuratedChannelJumpResult.success);

      final expectedIdx = homeCtr.tabEntries.indexWhere(
        (e) => e.type == HomeTabType.curated && e.channelId == 'ch_new',
      );
      expect(expectedIdx, greaterThanOrEqualTo(0));
      expect(homeCtr.tabController.index, expectedIdx);
      expect(homeCtr.activeTabIndex.value, expectedIdx);
    });

    test('未启用或不存在的频道返回 channelDisabled', () async {
      final homeCtr = await registerHomeController([
        BiliFeedChannel(id: 'ch_study', name: '学习', enabled: true, order: 0),
        BiliFeedChannel(id: 'ch_off', name: '关闭', enabled: false, order: 1),
      ]);

      expect(
        homeCtr.jumpToCuratedChannel('ch_off'),
        CuratedChannelJumpResult.channelDisabled,
      );
      expect(
        homeCtr.jumpToCuratedChannel('ch_missing'),
        CuratedChannelJumpResult.channelDisabled,
      );
    });

    test('首页标签页关闭「选推」时返回 curatedTabHidden', () async {
      final homeCtr = await registerHomeController(
        [
          BiliFeedChannel(id: 'ch_study', name: '学习', enabled: true, order: 0),
        ],
        tabBarSort: [HomeTabType.rcmd.index, HomeTabType.hot.index],
      );

      expect(
        homeCtr.jumpToCuratedChannel('ch_study'),
        CuratedChannelJumpResult.curatedTabHidden,
      );
    });

    test('首页控制器未注册时 jumpToCuratedChannelFromAnywhere 返回 homeUnavailable', () {
      expect(
        HomeController.jumpToCuratedChannelFromAnywhere('ch_study'),
        CuratedChannelJumpResult.homeUnavailable,
      );
    });
  });

  group('BiliFeedSettingPage 顶栏双向跳转按钮', () {
    testWidgets('从选推 Tab 进入时，导入导出左侧显示「选推频道管理」，压栈进入管理页且返回回到规则页', (
      tester,
    ) async {
      await tester.runAsync(() async {
        await BiliFeedStorage.saveChannels([
          BiliFeedChannel(id: 'ch_study', name: '学习', enabled: true, order: 0),
        ]);
      });
      Get
        ..put(AccountService())
        ..put(HomeController());

      await tester.pumpWidget(
        MaterialApp(
          navigatorObservers: [BiliRouteHistoryObserver.instance],
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => const BiliFeedSettingPage(
                          channelId: 'ch_study',
                          channelName: '学习',
                          entrySource: BiliFeedSettingEntrySource.curatedTab,
                        ),
                      ),
                    );
                  },
                  child: const Text('打开规则页'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('打开规则页'));
      await tester.pumpAndSettle();

      final channelsBtn = find.byIcon(Icons.auto_awesome_motion_outlined);
      final importExportBtn = find.byIcon(Icons.import_export_outlined);
      expect(channelsBtn, findsOneWidget);
      expect(importExportBtn, findsOneWidget);
      expect(find.byIcon(Icons.home_outlined), findsNothing);
      expect(
        tester.getCenter(channelsBtn).dx,
        lessThan(tester.getCenter(importExportBtn).dx),
      );

      await tester.tap(channelsBtn);
      await tester.pumpAndSettle();

      expect(find.byType(BiliFeedChannelsPage), findsOneWidget);

      // 从管理页点返回，回到上一页（规则管理页）
      await tester.pageBack();
      await tester.pumpAndSettle();

      expect(find.byType(BiliFeedSettingPage), findsOneWidget);
      expect(find.byType(BiliFeedChannelsPage), findsNothing);
    });

    testWidgets('完整闭环：选推 Tab → 规则页 → 选推管理 → 另一频道规则页 → 直达目标选推 Tab', (
      tester,
    ) async {
      await tester.runAsync(() async {
        await BiliFeedStorage.saveChannels([
          BiliFeedChannel(id: 'ch_study', name: '学习', enabled: true, order: 0),
          BiliFeedChannel(id: 'ch_science', name: '理科', enabled: true, order: 1),
        ]);
      });
      Get.put(AccountService());
      final homeCtr = Get.put(HomeController());
      expect(Get.isRegistered<HomeController>(), isTrue);

      await tester.pumpWidget(
        MaterialApp(
          navigatorObservers: [BiliRouteHistoryObserver.instance],
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => const BiliFeedSettingPage(
                          channelId: 'ch_study',
                          channelName: '学习',
                          entrySource: BiliFeedSettingEntrySource.curatedTab,
                        ),
                      ),
                    );
                  },
                  child: const Text('首页根节点'),
                ),
              ),
            ),
          ),
        ),
      );

      // 1. 从「学习」选推 Tab 进入规则页
      await tester.tap(find.text('首页根节点'));
      await tester.pumpAndSettle();
      expect(find.byType(BiliFeedSettingPage), findsOneWidget);

      // 2. 点导入导出左侧的「选推频道管理」图标进入管理页
      await tester.tap(find.byIcon(Icons.auto_awesome_motion_outlined));
      await tester.pumpAndSettle();
      expect(find.byType(BiliFeedChannelsPage), findsOneWidget);

      // 3. 从管理页点「理科」进入规则页，确认导入导出左侧切换为「前往选推 Tab」
      await tester.tap(find.text('理科'));
      await tester.pumpAndSettle();
      expect(find.byType(BiliFeedSettingPage), findsOneWidget);

      final jumpTabBtn = find.byIcon(Icons.home_outlined);
      final importExportBtn = find.byIcon(Icons.import_export_outlined);
      expect(jumpTabBtn, findsOneWidget);
      expect(importExportBtn, findsOneWidget);
      expect(find.byIcon(Icons.auto_awesome_motion_outlined), findsNothing);
      expect(
        tester.getCenter(jumpTabBtn).dx,
        lessThan(tester.getCenter(importExportBtn).dx),
      );

      // 4. 点「前往选推 Tab」：中间的选推频道管理页被静默抽走，退场第 1 帧即不再出现管理页
      await tester.tap(jumpTabBtn);
      await tester.pump();
      expect(find.byType(BiliFeedChannelsPage), findsNothing);

      await tester.pumpAndSettle();

      expect(find.text('首页根节点'), findsOneWidget);
      expect(find.byType(BiliFeedSettingPage), findsNothing);
      expect(find.byType(BiliFeedChannelsPage), findsNothing);

      final expectedIdx = homeCtr.tabEntries.indexWhere(
        (e) => e.type == HomeTabType.curated && e.channelId == 'ch_science',
      );
      expect(homeCtr.tabController.index, expectedIdx);
      expect(homeCtr.activeTabIndex.value, expectedIdx);
    });

    testWidgets('未启用频道从管理页进入规则页时，前往选推 Tab 图标置灰提示', (
      tester,
    ) async {
      await tester.runAsync(() async {
        await BiliFeedStorage.saveChannels([
          BiliFeedChannel(id: 'ch_off', name: '停用', enabled: false, order: 0),
        ]);
      });

      await tester.pumpWidget(
        const MaterialApp(
          home: BiliFeedSettingPage(
            channelId: 'ch_off',
            channelName: '停用',
            entrySource: BiliFeedSettingEntrySource.channelsPage,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final iconWidget = tester.widget<Icon>(find.byIcon(Icons.home_outlined));
      final colorScheme = Theme.of(
        tester.element(find.byType(BiliFeedSettingPage)),
      ).colorScheme;
      expect(iconWidget.color, colorScheme.outline);
    });
  });
}
