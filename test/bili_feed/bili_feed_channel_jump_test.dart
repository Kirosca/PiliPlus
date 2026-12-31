import 'dart:io';

import 'package:PiliPlus/bili_feed/core/bili_feed_cache_store.dart';
import 'package:PiliPlus/bili_feed/core/bili_feed_request_scheduler.dart';
import 'package:PiliPlus/bili_feed/core/bili_history_progress_service.dart';
import 'package:PiliPlus/bili_feed/core/bili_route_history_observer.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_channel.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_rule.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_video_item.dart';
import 'package:PiliPlus/bili_feed/page/bili_feed_channels_view.dart';
import 'package:PiliPlus/bili_feed/page/bili_feed_controller.dart';
import 'package:PiliPlus/bili_feed/page/bili_feed_setting_view.dart';
import 'package:PiliPlus/models/common/home_tab_type.dart';
import 'package:PiliPlus/pages/home/controller.dart';
import 'package:PiliPlus/services/account_service.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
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
    await GStorage.setting.clear().timeout(const Duration(seconds: 2));
    await GStorage.localCache.clear().timeout(const Duration(seconds: 2));
    await GStorage.userInfo.clear().timeout(const Duration(seconds: 2));
    await GStorage.setting.put(SettingBoxKey.enableSearchWord, false);
    await GStorage.setting.put(SettingBoxKey.hideTopBar, false);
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

  group('BiliFeedSettingPage 顶栏固定导航按钮与更多菜单', () {
    testWidgets('从选推 Tab 进入时，顶栏固定依次显示「前往选推 Tab」「选推频道管理」「更多」，且压栈进管理页可返回规则页', (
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
      final jumpTabBtn = find.byIcon(Icons.home_outlined);
      final moreBtn = find.byIcon(Icons.more_vert_rounded);
      expect(channelsBtn, findsOneWidget);
      expect(jumpTabBtn, findsOneWidget);
      expect(moreBtn, findsOneWidget);
      expect(
        tester.getCenter(jumpTabBtn).dx,
        lessThan(tester.getCenter(channelsBtn).dx),
      );
      expect(
        tester.getCenter(channelsBtn).dx,
        lessThan(tester.getCenter(moreBtn).dx),
      );

      // 展开「更多操作」菜单应包含「导入/导出规则」与「重置默认规则」
      await tester.tap(moreBtn);
      await tester.pumpAndSettle();
      expect(find.text('导入/导出规则'), findsOneWidget);
      expect(find.text('重置默认规则'), findsOneWidget);
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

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

      // 2. 点顶栏「选推频道管理」图标进入管理页
      await tester.tap(find.byIcon(Icons.auto_awesome_motion_outlined));
      await tester.pumpAndSettle();
      expect(find.byType(BiliFeedChannelsPage), findsOneWidget);

      // 3. 从管理页点「理科」进入规则页，确认顶栏仍按固定顺序显示「前往选推 Tab」「选推频道管理」「更多」
      await tester.tap(find.text('理科'));
      await tester.pumpAndSettle();
      expect(find.byType(BiliFeedSettingPage), findsOneWidget);

      final channelsBtn = find.byIcon(Icons.auto_awesome_motion_outlined);
      final jumpTabBtn = find.byIcon(Icons.home_outlined);
      final moreBtn = find.byIcon(Icons.more_vert_rounded);
      expect(channelsBtn, findsOneWidget);
      expect(jumpTabBtn, findsOneWidget);
      expect(moreBtn, findsOneWidget);
      expect(
        tester.getCenter(jumpTabBtn).dx,
        lessThan(tester.getCenter(channelsBtn).dx),
      );
      expect(
        tester.getCenter(channelsBtn).dx,
        lessThan(tester.getCenter(moreBtn).dx),
      );

      // 从管理页进入规则页后再点「选推频道管理」应直接回到管理页（不重复压栈），再点「理科」继续验证直达首页
      await tester.tap(channelsBtn);
      await tester.pumpAndSettle();
      expect(find.byType(BiliFeedChannelsPage), findsOneWidget);
      expect(find.byType(BiliFeedSettingPage), findsNothing);

      await tester.tap(find.text('理科'));
      await tester.pumpAndSettle();
      expect(find.byType(BiliFeedSettingPage), findsOneWidget);

      // 4. 点「前往选推 Tab」：中间的规则页A与选推频道管理页都被静默抽走，退场第 1 帧即不再出现管理页且仅剩当前退场规则页
      await tester.tap(find.byIcon(Icons.home_outlined));
      await tester.pump();
      expect(find.byType(BiliFeedChannelsPage), findsNothing);
      expect(find.byType(BiliFeedSettingPage), findsOneWidget);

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

    testWidgets('热重载缺失根路由记录时，4 层栈点「前往选推 Tab」仍直达首页而非停在上一层规则页', (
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

      // 模拟热重载后 observer 漏记首页根路由
      BiliRouteHistoryObserver.instance.clearForTest();

      await tester.tap(find.text('首页根节点'));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.auto_awesome_motion_outlined));
      await tester.pumpAndSettle();
      await tester.tap(find.text('理科'));
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.home_outlined));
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

    testWidgets('子页面覆盖首页时 reloadTabs 自动挂起，退回首页根路由后再同步执行', (
      tester,
    ) async {
      await tester.runAsync(() async {
        await BiliFeedStorage.saveChannels([
          BiliFeedChannel(id: 'ch_1', name: '频道一', enabled: true, order: 0),
        ]);
      });

      final observer = BiliRouteHistoryObserver.instance;
      Get.put(AccountService());
      final homeCtr = Get.put(HomeController());
      final initialRev = homeCtr.tabsRevision.value;

      late BuildContext rootCtx;
      await tester.pumpWidget(
        MaterialApp(
          navigatorObservers: [observer],
          home: Builder(
            builder: (ctx) {
              rootCtx = ctx;
              return const Scaffold(body: Text('首页'));
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(observer.isCoveredByPageRoute, isFalse);

      // 压入一个子页面覆盖首页
      late BuildContext childCtx;
      Navigator.of(rootCtx).push(
        MaterialPageRoute<void>(
          builder: (ctx) {
            childCtx = ctx;
            return const Scaffold(body: Text('子页面'));
          },
        ),
      );
      await tester.pumpAndSettle();
      expect(observer.isCoveredByPageRoute, isTrue);

      // 在子页面修改频道并调用 reloadTabs：应挂起而不立即离屏重建首页 Tab
      await tester.runAsync(() async {
        await BiliFeedStorage.saveChannels([
          BiliFeedChannel(id: 'ch_1', name: '频道一', enabled: true, order: 0),
          BiliFeedChannel(id: 'ch_2', name: '频道二', enabled: true, order: 1),
        ]);
      });
      homeCtr.reloadTabs(targetEntryKey: 'curated_ch_2');
      expect(homeCtr.tabsRevision.value, initialRev);
      expect(
        homeCtr.tabEntries.any((e) => e.entryKey == 'curated_ch_2'),
        isFalse,
      );

      // 退回首页根路由时自动冲刷挂起的重载并切到目标 Tab
      Navigator.of(childCtx).pop();
      await tester.pumpAndSettle();
      expect(observer.isCoveredByPageRoute, isFalse);
      expect(homeCtr.tabsRevision.value, initialRev + 1);
      final targetIdx = homeCtr.tabEntries.indexWhere(
        (e) => e.entryKey == 'curated_ch_2',
      );
      expect(targetIdx, greaterThanOrEqualTo(0));
      expect(homeCtr.tabController.index, targetIdx);
    });

    testWidgets('GetMaterialApp 路径：从频道管理添加美食模板 -> 进规则页 -> 点前往该频道正常回到首页不黑屏', (
      tester,
    ) async {
      await tester.runAsync(() async {
        await BiliFeedStorage.saveChannels([
          BiliFeedChannel(id: 'default', name: '选推', enabled: true, order: 0),
        ]);
      });

      final observer = BiliRouteHistoryObserver.instance;
      Get.put(AccountService());
      final homeCtr = Get.put(HomeController());

      await tester.pumpWidget(
        GetMaterialApp(
          initialRoute: '/',
          defaultTransition: Transition.native,
          builder: FlutterSmartDialog.init(),
          navigatorObservers: [observer, FlutterSmartDialog.observer],
          getPages: [
            GetPage(
              name: '/',
              page: () => Scaffold(
                body: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text('首页根节点'),
                      ElevatedButton(
                        onPressed: () => Get.toNamed('/setting'),
                        child: const Text('去设置'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            GetPage(
              name: '/setting',
              page: () => Scaffold(
                body: Center(
                  child: ElevatedButton(
                    onPressed: () => Get.toNamed('/curatedFeedSetting'),
                    child: const Text('去频道管理'),
                  ),
                ),
              ),
            ),
            GetPage(
              name: '/curatedFeedSetting',
              page: () => const BiliFeedChannelsPage(),
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('去设置'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('去频道管理'));
      await tester.pumpAndSettle();

      // 打开预设模板库，切到生活治愈并添加「美食」
      await tester.tap(find.byTooltip('预设频道模板库'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('生活治愈'));
      await tester.pumpAndSettle();

      final addFoodBtn = find.descendant(
        of: find.ancestor(
          of: find.text('美食'),
          matching: find.byType(Row),
        ),
        matching: find.text('添加'),
      );
      await tester.tap(addFoodBtn.first);
      for (int i = 0; i < 6; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();

      // 关闭模板库底窗
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      // 进入「美食」规则管理页
      expect(find.text('美食'), findsOneWidget);
      await tester.tap(find.text('美食'));
      await tester.pumpAndSettle();
      expect(find.byType(BiliFeedSettingPage), findsOneWidget);

      // 点击右上角「前往该频道」图标
      await tester.tap(find.byIcon(Icons.home_outlined));
      await tester.pumpAndSettle();

      expect(find.text('首页根节点'), findsOneWidget);
      expect(find.byType(BiliFeedSettingPage), findsNothing);
      expect(find.byType(BiliFeedChannelsPage), findsNothing);
      expect(observer.isCoveredByPageRoute, isFalse);

      final foodChannel = BiliFeedStorage.getChannels().firstWhere(
        (c) => c.name == '美食',
      );
      final expectedIdx = homeCtr.tabEntries.indexWhere(
        (e) => e.channelId == foodChannel.id,
      );
      expect(expectedIdx, greaterThanOrEqualTo(0));
      expect(homeCtr.tabController.index, expectedIdx);

      // 等待 SmartDialog Toast 计时器在挂载态正常结束，并在当前 testWidgets 区域内冲刷 Hive 写锁
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      for (int i = 0; i < 4; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }
      await tester.runAsync(() async {
        await GStorage.setting.flush();
        await GStorage.localCache.flush();
      });
    });

    testWidgets(
      '复现回归：从旧「美食」规则页进频道管理 -> 删除旧「美食」 -> 模板重加「美食」 -> 进新规则页点回首页不得误弹根路由导致黑屏',
      (tester) async {
        await tester.runAsync(() async {
          await BiliFeedStorage.saveChannels([
            BiliFeedChannel(id: 'default', name: '选推', enabled: true, order: 0),
            BiliFeedChannel(
              id: 'old_food_id',
              name: '美食',
              enabled: true,
              order: 1,
            ),
          ]);
        });

        final observer = BiliRouteHistoryObserver.instance;
        Get.put(AccountService());
        final homeCtr = Get.put(HomeController());

        await tester.pumpWidget(
          GetMaterialApp(
            initialRoute: '/',
            defaultTransition: Transition.native,
            builder: FlutterSmartDialog.init(),
            navigatorObservers: [observer, FlutterSmartDialog.observer],
            getPages: [
              GetPage(
                name: '/',
                page: () => Builder(
                  builder: (ctx) => Scaffold(
                    body: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Text('首页根节点'),
                          ElevatedButton(
                            onPressed: () {
                              Navigator.of(ctx).push(
                                MaterialPageRoute(
                                  builder: (_) => const BiliFeedSettingPage(
                                    channelId: 'old_food_id',
                                    channelName: '美食',
                                    entrySource:
                                        BiliFeedSettingEntrySource.curatedTab,
                                  ),
                                ),
                              );
                            },
                            child: const Text('进旧美食规则页'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
        await tester.pumpAndSettle();

        // 1. 首页 -> 旧「美食」规则页 -> 选推频道管理页
        await tester.tap(find.text('进旧美食规则页'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('选推频道管理'));
        await tester.pumpAndSettle();
        expect(find.byType(BiliFeedChannelsPage), findsOneWidget);

        // 2. 在频道管理页删除旧「美食」（old_food_id）
        await tester.tap(find.byTooltip('更多操作').last);
        await tester.pumpAndSettle();
        await tester.tap(find.text('删除频道'));
        await tester.pumpAndSettle();
        await tester.tap(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.text('删除'),
          ),
        );
        for (int i = 0; i < 6; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump();
        }
        await tester.pumpAndSettle();
        expect(BiliFeedStorage.getChannel('old_food_id'), isNull);

        // 3. 从预设模板库重新添加「美食」
        await tester.tap(find.byTooltip('预设频道模板库'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('生活治愈'));
        await tester.pumpAndSettle();
        final addFoodBtn = find.descendant(
          of: find.ancestor(
            of: find.text('美食'),
            matching: find.byType(Row),
          ),
          matching: find.text('添加'),
        );
        await tester.tap(addFoodBtn.first);
        for (int i = 0; i < 6; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump();
        }
        await tester.pumpAndSettle();

        // 关闭模板库并进入新「美食」规则页
        await tester.tapAt(const Offset(10, 10));
        await tester.pumpAndSettle();
        await tester.tap(find.text('美食'));
        await tester.pumpAndSettle();

        // 4. 点右上角「回首页 Tab」：旧规则页 .then 回调不得误弹首页根路由
        await tester.tap(find.byIcon(Icons.home_outlined));
        await tester.pumpAndSettle();

        expect(find.text('首页根节点'), findsOneWidget);
        expect(find.byType(BiliFeedSettingPage), findsNothing);
        expect(find.byType(BiliFeedChannelsPage), findsNothing);
        expect(observer.isCoveredByPageRoute, isFalse);

        final newFood = BiliFeedStorage.getChannels().firstWhere(
          (c) => c.name == '美食',
        );
        expect(newFood.id, isNot('old_food_id'));
        final expectedIdx = homeCtr.tabEntries.indexWhere(
          (e) => e.channelId == newFood.id,
        );
        expect(expectedIdx, greaterThanOrEqualTo(0));
        expect(homeCtr.tabController.index, expectedIdx);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 3));
        for (int i = 0; i < 4; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump();
        }
        await tester.runAsync(() async {
          await GStorage.setting.flush();
          await GStorage.localCache.flush();
        });
      },
    );

    testWidgets('频道管理页覆盖首页时关闭再重开频道，不提前销毁已挂载控制器', (tester) async {
      await tester.runAsync(() async {
        await BiliFeedStorage.saveChannels([
          BiliFeedChannel(id: 'ch_keep', name: '保活', enabled: true, order: 0),
        ]);
      });

      final observer = BiliRouteHistoryObserver.instance;
      Get
        ..put(AccountService())
        ..put(HomeController());
      final feedCtr = Get.put(
        BiliFeedController(
          channelId: 'ch_keep',
          deferInitialLoadUntilActive: true,
        ),
        tag: 'curated_ch_keep',
      );

      late BuildContext rootCtx;
      await tester.pumpWidget(
        MaterialApp(
          navigatorObservers: [observer],
          home: Builder(
            builder: (ctx) {
              rootCtx = ctx;
              return const Scaffold(body: Text('首页'));
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      Navigator.of(rootCtx).push(
        MaterialPageRoute<void>(
          builder: (_) => const BiliFeedChannelsPage(),
        ),
      );
      await tester.pumpAndSettle();
      expect(observer.isCoveredByPageRoute, isTrue);

      // 关闭频道开关：覆盖首页期间不得同步 Get.delete 正在挂载的控制器
      await tester.tap(find.byType(Switch).first);
      for (int i = 0; i < 4; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }
      await tester.pumpAndSettle();
      expect(Get.isRegistered<BiliFeedController>(tag: 'curated_ch_keep'), isTrue);
      expect(feedCtr.isClosed, isFalse);

      // 再次打开开关：仍是同一存活控制器实例
      await tester.tap(find.byType(Switch).first);
      for (int i = 0; i < 4; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }
      await tester.pumpAndSettle();
      expect(
        identical(
          Get.find<BiliFeedController>(tag: 'curated_ch_keep'),
          feedCtr,
        ),
        isTrue,
      );
      expect(feedCtr.isClosed, isFalse);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      for (int i = 0; i < 4; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }
      await tester.runAsync(() async {
        await GStorage.setting.flush();
        await GStorage.localCache.flush();
      });
    });

    testWidgets('被回收频道修改单条规则退出设置页时清理旧缓存，且语法预览准确展示多UP或关系与短语语义', (
      tester,
    ) async {
      const chId = 'ch_evicted_cache';
      await tester.runAsync(() async {
        await BiliFeedStorage.saveChannels([
          BiliFeedChannel(id: chId, name: '回收', enabled: true, order: 0),
        ]);
        await BiliFeedStorage.saveRules([
          BiliFeedRule(id: 'r1', keyword: 'Python', enabled: true, order: 0),
        ], channelId: chId);
        await BiliFeedStorage.saveLastFeedItems(
          [BiliFeedVideoItemModel(title: '旧Python视频', bvid: 'BV1OLD001')],
          channelId: chId,
        );
      });
      expect(
        BiliFeedStorage.getLastFeedItems(channelId: chId),
        isNotEmpty,
      );

      late BuildContext rootCtx;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (ctx) {
              rootCtx = ctx;
              return const Scaffold(body: Text('根'));
            },
          ),
        ),
      );
      Navigator.of(rootCtx).push(
        MaterialPageRoute<void>(
          builder: (_) => const BiliFeedSettingPage(
            channelId: chId,
            channelName: '回收',
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 点开规则编辑框并输入多 @UP主 与双引号标题短语，核对解析文案
      await tester.tap(find.text('Python'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.enterText(
        find.byType(TextField),
        '"AI 绘图" @UP1 @UP2',
      );
      await tester.pump();
      expect(find.textContaining('包含短语「ai 绘图」'), findsOneWidget);
      expect(find.textContaining('包含「up1」 或 包含「up2」'), findsOneWidget);

      await tester.tap(find.text('确定'));
      await tester.pump(const Duration(milliseconds: 400));
      for (int i = 0; i < 4; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }

      // 退出设置页（此时无注册控制器）：旧缓存应被清理，避免切回后脏读旧规则视频
      await tester.pageBack();
      await tester.pumpAndSettle();
      for (int i = 0; i < 8; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(BiliFeedStorage.getLastFeedItems(channelId: chId), isEmpty);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
      for (int i = 0; i < 4; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }
    });
  });
}
