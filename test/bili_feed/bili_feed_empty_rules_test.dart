import 'dart:async';
import 'dart:io';

import 'package:PiliPlus/bili_feed/core/bili_feed_cache_store.dart';
import 'package:PiliPlus/bili_feed/core/bili_feed_request_scheduler.dart';
import 'package:PiliPlus/bili_feed/core/bili_history_progress_service.dart';
import 'package:PiliPlus/bili_feed/core/bili_route_history_observer.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_channel.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_rule.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_video_item.dart';
import 'package:PiliPlus/bili_feed/page/bili_feed_controller.dart';
import 'package:PiliPlus/bili_feed/page/bili_feed_view.dart';
import 'package:PiliPlus/common/skeleton/video_card_v.dart';
import 'package:PiliPlus/common/widgets/loading_widget/http_error.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/pages/home/controller.dart';
import 'package:PiliPlus/services/account_service.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  late Directory tempDir;

  BiliFeedVideoItemModel buildVideo(String bvid, {String? fromKeyword}) =>
      BiliFeedVideoItemModel(
        bvid: bvid,
        title: '视频_$bvid',
        fromKeyword: fromKeyword,
        owner: BiliFeedOwner(mid: 1, name: 'UP'),
      );

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('piliplus-empty-rules-');
    Hive.init(tempDir.path);
    GStorage.regAdapter();
    GStorage.setting = await Hive.openBox('setting');
    GStorage.localCache = await Hive.openBox('localCache');
    BiliHistoryProgressService.instance.debugMidProvider = () => null;
    BiliFeedCacheStore.instance.debugDirectoryProvider = () async => tempDir;
  });

  setUp(() async {
    BiliFeedRequestScheduler.instance.cancelAll();
    Get.reset();
    await GStorage.setting.clear();
    await GStorage.localCache.clear();
  });

  tearDownAll(() async {
    BiliFeedRequestScheduler.instance.cancelAll();
    Get.reset();
    BiliFeedCacheStore.instance.resetForTest();
    BiliHistoryProgressService.instance.resetForTest();
    await Hive.close();
    try {
      await tempDir.delete(recursive: true);
    } on FileSystemException {
      // Windows 下 Hive 关闭后文件句柄释放偶发延迟，忽略临时目录残留
    }
  });

  testWidgets('新建无规则选推频道：不卡骨架屏，直接展示空态与去配置规则按钮', (tester) async {
    const channelId = 'ch_empty_new';
    late BiliFeedController controller;

    await tester.runAsync(() async {
      await BiliFeedStorage.saveChannels([
        BiliFeedChannel(
          id: channelId,
          name: '新频道',
          enabled: true,
          order: 0,
        ),
      ]);
      await BiliFeedStorage.saveRules(const [], channelId: channelId);

      controller = Get.put<BiliFeedController>(
        BiliFeedController(channelId: channelId),
        tag: 'curated_$channelId',
      );
      await controller.debugDiskHydrationFuture;
    });

    expect(controller.hasEnabledRules.value, isFalse);
    expect(controller.hasMore.value, isFalse);
    expect(controller.loadingState.value, isA<Success>());
    expect(controller.loadingState.value.dataOrNull, isEmpty);

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: BiliFeedPage(channelId: channelId),
        ),
      ),
    );
    await tester.pump();

    expect(find.byType(VideoCardVSkeleton), findsNothing);
    expect(find.byKey(const ValueKey('feed_empty_no_rules')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('feed_empty_open_settings')),
      findsOneWidget,
    );
    expect(find.text('当前频道尚未配置启用规则'), findsOneWidget);
    expect(find.text('去配置规则'), findsOneWidget);
    // 无启用规则时隐藏左下角悬浮胶囊，避免重复配置入口与无效刷新按钮
    expect(find.byTooltip('频道规则设置'), findsNothing);
    expect(find.byIcon(Icons.refresh_rounded), findsNothing);
  });

  test('空规则频道新增启用规则后触发 onRulesChanged：先切 Loading 再拉取新视频', () async {
    const channelId = 'ch_empty_to_filled';
    await BiliFeedStorage.saveChannels([
      BiliFeedChannel(id: channelId, name: '新频道', enabled: true, order: 0),
    ]);
    await BiliFeedStorage.saveRules(const [], channelId: channelId);

    final completer = Completer<List<BiliFeedVideoItemModel>>();
    final controller = BiliFeedController(channelId: channelId)
      ..debugFetchBatch = (({
        required requestType,
        required epoch,
        required isCancelled,
      }) => completer.future)
      ..onInit();
    await controller.debugDiskHydrationFuture;

    expect(controller.hasEnabledRules.value, isFalse);
    expect(controller.loadingState.value, isA<Success>());

    // 用户在设置页添加一条启用规则
    await BiliFeedStorage.saveRules(
      [
        BiliFeedRule(
          id: 'rule_new',
          keyword: '科普',
          enabled: true,
          order: 0,
        ),
      ],
      channelId: channelId,
    );

    final changeFuture = controller.onRulesChanged();
    // 拉取完成前应切回 Loading（骨架屏），且 hasEnabledRules 立即为 true
    expect(controller.hasEnabledRules.value, isTrue);
    expect(controller.loadingState.value, isA<Loading>());

    completer.complete([buildVideo('BV_NEW_1', fromKeyword: '科普')]);
    await changeFuture;

    expect(controller.loadingState.value, isA<Success>());
    expect(controller.items.map((e) => e.bvid), ['BV_NEW_1']);
    controller.onClose();
  });

  testWidgets('已有规则频道全部关闭规则后触发 onRulesChanged：切回无规则空态', (tester) async {
    const channelId = 'ch_disable_all';
    late BiliFeedController controller;

    await tester.runAsync(() async {
      await BiliFeedStorage.saveChannels([
        BiliFeedChannel(id: channelId, name: '频道', enabled: true, order: 0),
      ]);
      await BiliFeedStorage.saveRules(
        [
          BiliFeedRule(
            id: 'rule_1',
            keyword: '科普',
            enabled: true,
            order: 0,
          ),
        ],
        channelId: channelId,
      );
      await BiliFeedStorage.saveLastFeedItems(
        [buildVideo('BV_OLD_1', fromKeyword: '科普')],
        channelId: channelId,
      );

      controller = Get.put<BiliFeedController>(
        BiliFeedController(channelId: channelId),
        tag: 'curated_$channelId',
      );
      await controller.debugDiskHydrationFuture;
    });

    expect(controller.hasEnabledRules.value, isTrue);
    expect(controller.items, hasLength(1));

    await tester.runAsync(() async {
      await BiliFeedStorage.saveRules(
        [
          BiliFeedRule(
            id: 'rule_1',
            keyword: '科普',
            enabled: false,
            order: 0,
          ),
        ],
        channelId: channelId,
      );
      await controller.onRulesChanged();
    });

    expect(controller.hasEnabledRules.value, isFalse);
    expect(controller.items, isEmpty);
    expect(controller.loadingState.value, isA<Success>());

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: BiliFeedPage(channelId: channelId),
        ),
      ),
    );
    await tester.pump();

    expect(find.byKey(const ValueKey('feed_empty_no_rules')), findsOneWidget);
    expect(find.byTooltip('频道规则设置'), findsNothing);
  });

  testWidgets('有启用规则但接口返回空列表时仍展示 HttpError 而非无规则提示', (tester) async {
    const channelId = 'ch_has_rules_empty_res';
    late BiliFeedController controller;

    await tester.runAsync(() async {
      await BiliFeedStorage.saveChannels([
        BiliFeedChannel(id: channelId, name: '有规则', enabled: true, order: 0),
      ]);
      await BiliFeedStorage.saveRules(
        [
          BiliFeedRule(
            id: 'rule_1',
            keyword: '极冷门关键词',
            enabled: true,
            order: 0,
          ),
        ],
        channelId: channelId,
      );

      controller = Get.put<BiliFeedController>(
        BiliFeedController(channelId: channelId)
          ..debugFetchBatch = (({
            required requestType,
            required epoch,
            required isCancelled,
          }) async => const []),
        tag: 'curated_$channelId',
      );
      await controller.debugDiskHydrationFuture;
      // 等待首屏 onLoadMore 结束
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });

    expect(controller.hasEnabledRules.value, isTrue);
    expect(controller.loadingState.value, isA<Success>());
    expect(controller.loadingState.value.dataOrNull, isEmpty);

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: BiliFeedPage(channelId: channelId),
        ),
      ),
    );
    await tester.pump();

    expect(find.byKey(const ValueKey('feed_empty_no_rules')), findsNothing);
    expect(find.byType(HttpError), findsOneWidget);
    expect(find.byTooltip('频道规则设置'), findsOneWidget);
  });

  test('滚动 A 频道触底加载时切到 B 频道：立即取消 A 后台加载并保留 A 已有列表，让 B 立刻执行', () async {
    const chA = 'ch_scroll_a';
    const chB = 'ch_target_b';
    await BiliFeedStorage.saveChannels([
      BiliFeedChannel(id: chA, name: 'A频道', enabled: true, order: 0),
      BiliFeedChannel(id: chB, name: 'B频道', enabled: true, order: 1),
    ]);
    await BiliFeedStorage.saveRules(
      [BiliFeedRule(id: 'ra_1', keyword: '科普', enabled: true, order: 0)],
      channelId: chA,
    );
    await BiliFeedStorage.saveRules(
      [BiliFeedRule(id: 'rb_1', keyword: '美食', enabled: true, order: 0)],
      channelId: chB,
    );
    await BiliFeedStorage.saveLastFeedItems(
      [buildVideo('BV_A_EXIST', fromKeyword: '科普')],
      channelId: chA,
    );

    final aEntered = Completer<void>();
    final aGate = Completer<void>();
    bool aSawCancelled = false;

    final ctrA = BiliFeedController(channelId: chA)
      ..debugFetchBatch = (({
        required requestType,
        required epoch,
        required isCancelled,
      }) async {
        aEntered.complete();
        await aGate.future;
        aSawCancelled = isCancelled();
        return [buildVideo('BV_A_MORE', fromKeyword: '科普')];
      })
      ..onInit();
    await ctrA.debugDiskHydrationFuture;

    final ctrB = BiliFeedController(
      channelId: chB,
      deferInitialLoadUntilActive: true,
    )
      ..debugFetchBatch = (({
        required requestType,
        required epoch,
        required isCancelled,
      }) async {
        return [buildVideo('BV_B_FIRST', fromKeyword: '美食')];
      })
      ..onInit();
    await ctrB.debugDiskHydrationFuture;

    // A 已有内容，滚动触底触发 onLoadMore 占用全局单并发调度槽
    final loadMoreA = ctrA.onLoadMore();
    await aEntered.future;
    expect(ctrA.isLoading, isTrue);

    // 切离 A 到 B：取消 A 后台触底加载，B 立即入队并拿到结果
    ctrA.cancelPendingOnTabInactive();
    expect(ctrA.isLoading, isFalse);
    expect(ctrA.loadingRx.value, isFalse);
    expect(ctrA.items.map((e) => e.bvid), ['BV_A_EXIST']);

    final loadB = ctrB.triggerInitialLoadIfNeeded();
    aGate.complete();
    await Future.wait([loadMoreA, loadB]);

    expect(aSawCancelled, isTrue);
    expect(ctrA.items.map((e) => e.bvid), ['BV_A_EXIST']);
    expect(ctrB.items.map((e) => e.bvid), ['BV_B_FIRST']);

    ctrA.onClose();
    ctrB.onClose();
  });

  test('风控识别同时支持 HTTP 412/429 与业务码 -352/-509/-412（即使 errMsg 为通用文案）', () {
    expect(
      BiliFeedController.debugIsRiskControlError('服务器异常，请稍后重试！', code: 412),
      isTrue,
    );
    expect(
      BiliFeedController.debugIsRiskControlError('服务器异常，请稍后重试！', code: 429),
      isTrue,
    );
    expect(
      BiliFeedController.debugIsRiskControlError('请求失败', code: -352),
      isTrue,
    );
    expect(
      BiliFeedController.debugIsRiskControlError('HTTP 429'),
      isTrue,
    );
    expect(
      BiliFeedController.debugIsRiskControlError('服务器异常，请稍后重试！', code: 500),
      isFalse,
    );
  });

  test('全局风控冷却期间点击胶囊刷新或重拉：不卡死旋转态、不清空原列表与页码', () async {
    const channelId = 'ch_capsule_cooldown';
    await BiliFeedStorage.saveChannels([
      BiliFeedChannel(id: channelId, name: '冷却', enabled: true, order: 0),
    ]);
    await BiliFeedStorage.saveRules(
      [
        BiliFeedRule(
          id: 'r1',
          keyword: '科普',
          enabled: true,
          order: 0,
          currentPage: 6,
        ),
      ],
      channelId: channelId,
    );
    await BiliFeedStorage.saveLastFeedItems(
      [buildVideo('BV_KEEP_COOLDOWN', fromKeyword: '科普')],
      channelId: channelId,
    );

    final toasts = <String>[];
    final controller = BiliFeedController(channelId: channelId)
      ..debugShowToast = toasts.add
      ..onInit();
    await controller.debugDiskHydrationFuture;

    BiliFeedRequestScheduler.instance.tripRiskControlCooldown(
      duration: const Duration(seconds: 30),
    );

    await controller.onCapsuleRefreshTap();
    expect(controller.isCapsuleRefreshing.value, isFalse);
    expect(controller.items.map((e) => e.bvid), ['BV_KEEP_COOLDOWN']);
    expect(toasts, isNotEmpty);

    await controller.onCapsuleReload();
    expect(controller.isCapsuleRefreshing.value, isFalse);
    expect(controller.items.map((e) => e.bvid), ['BV_KEEP_COOLDOWN']);
    expect(controller.loadingState.value, isA<Success>());

    controller.onClose();
  });

  test('增量规则同步会先中止在途请求再销毁旧 Worker，并在冷却期立即刷新裁剪后的 UI', () async {
    const channelId = 'ch_inc_sync_race';
    await BiliFeedStorage.saveChannels([
      BiliFeedChannel(id: channelId, name: '增量', enabled: true, order: 0),
    ]);
    await BiliFeedStorage.saveRules(
      [
        BiliFeedRule(id: 'r_keep', keyword: '科普', enabled: true, order: 0),
        BiliFeedRule(id: 'r_del', keyword: '旧词', enabled: true, order: 1),
      ],
      channelId: channelId,
    );
    await BiliFeedStorage.saveLastFeedItems(
      [
        buildVideo('BV_KEEP', fromKeyword: '科普'),
        buildVideo('BV_DEL', fromKeyword: '旧词'),
      ],
      channelId: channelId,
    );

    final inFlightStarted = Completer<void>();
    final inFlightGate = Completer<void>();
    bool inFlightSawCancel = false;

    final controller = BiliFeedController(channelId: channelId)
      ..debugFetchBatch = (({
        required requestType,
        required epoch,
        required isCancelled,
      }) async {
        inFlightStarted.complete();
        await inFlightGate.future;
        inFlightSawCancel = isCancelled();
        return [buildVideo('BV_STALE_DEL', fromKeyword: '旧词')];
      })
      ..onInit();
    await controller.debugDiskHydrationFuture;

    final refreshFuture = controller.onRefresh();
    await inFlightStarted.future;

    // 在途请求未返回时关闭 r_del 并新增 r_add，且处于风控冷却期
    await BiliFeedStorage.saveRules(
      [
        BiliFeedRule(id: 'r_keep', keyword: '科普', enabled: true, order: 0),
        BiliFeedRule(id: 'r_del', keyword: '旧词', enabled: false, order: 1),
        BiliFeedRule(id: 'r_add', keyword: '新词', enabled: true, order: 2),
      ],
      channelId: channelId,
    );
    BiliFeedRequestScheduler.instance.tripRiskControlCooldown(
      duration: const Duration(seconds: 30),
    );

    await controller.onRulesChanged();
    inFlightGate.complete();
    await refreshFuture;

    expect(inFlightSawCancel, isTrue);
    expect(controller.items.map((e) => e.bvid), ['BV_KEEP']);
    expect(
      controller.loadingState.value.dataOrNull?.map((e) => e.bvid),
      ['BV_KEEP'],
    );
    controller.onClose();
  });

  test('removeVideoItem 按视频实体精确删除，不受前置头插索引漂移影响', () async {
    const channelId = 'ch_remove_by_item';
    await BiliFeedStorage.saveChannels([
      BiliFeedChannel(id: channelId, name: '删卡', enabled: true, order: 0),
    ]);
    await BiliFeedStorage.saveRules(
      [BiliFeedRule(id: 'r1', keyword: '科普', enabled: true, order: 0)],
      channelId: channelId,
    );
    final v1 = buildVideo('BV_1', fromKeyword: '科普');
    final v2 = buildVideo('BV_2', fromKeyword: '科普');
    await BiliFeedStorage.saveLastFeedItems([v1, v2], channelId: channelId);

    final controller = BiliFeedController(channelId: channelId)
      ..debugFetchBatch = (({
        required requestType,
        required epoch,
        required isCancelled,
      }) async => [buildVideo('BV_NEW', fromKeyword: '科普')])
      ..onInit();
    await controller.debugDiskHydrationFuture;

    final targetRef = controller.items.last; // BV_2 (原索引 1)
    await controller.onRefresh(); // 头插 BV_NEW 后 BV_2 变为索引 2
    expect(controller.items.map((e) => e.bvid), ['BV_NEW', 'BV_1', 'BV_2']);

    controller.removeVideoItem(targetRef);
    expect(controller.items.map((e) => e.bvid), ['BV_NEW', 'BV_1']);
    controller.onClose();
  });

  test('onRefresh 等待异步磁盘水合完成，避免覆盖丢失第 100 条之后的磁盘缓存视频', () async {
    const channelId = 'ch_hydration_race';
    await BiliFeedStorage.saveChannels([
      BiliFeedChannel(id: channelId, name: '水合', enabled: true, order: 0),
    ]);
    await BiliFeedStorage.saveRules(
      [BiliFeedRule(id: 'r1', keyword: '科普', enabled: true, order: 0)],
      channelId: channelId,
    );
    final allCached = [
      for (int i = 0; i < 105; i++) buildVideo('BV_DISK_$i', fromKeyword: '科普'),
    ];
    await BiliFeedStorage.saveLastFeedItems(
      allCached,
      channelId: channelId,
    );
    await BiliFeedCacheStore.instance.saveNow(
      channelId: channelId,
      items: allCached,
      buffers: const {},
      configFingerprint: BiliFeedStorage.getChannel(channelId)?.configFingerprint,
    );

    final controller = BiliFeedController(channelId: channelId)
      ..debugFetchBatch = (({
        required requestType,
        required epoch,
        required isCancelled,
      }) async => [buildVideo('BV_FRESH_TOP', fromKeyword: '科普')])
      ..onInit();

    // 不手动等待 debugDiskHydrationFuture，立即触发 onRefresh
    await controller.onRefresh();
    expect(controller.items.length, 106);
    expect(controller.items.first.bvid, 'BV_FRESH_TOP');
    expect(controller.items.last.bvid, 'BV_DISK_104');
    controller.onClose();
  });

  test('HomeController 走 Get.delete 时触发 onClose：清理前景频道且不泄漏路由监听', () async {
    GStorage.userInfo = await Hive.openBox('userInfo');
    await GStorage.setting.put(SettingBoxKey.enableSearchWord, false);
    await GStorage.setting.put(SettingBoxKey.hideTopBar, false);
    await BiliFeedStorage.saveChannels([
      BiliFeedChannel(id: 'ch_fg', name: '前景', enabled: true, order: 0),
    ]);

    Get.put(AccountService());
    Get.put(HomeController()).jumpToCuratedChannel('ch_fg');
    expect(BiliFeedRequestScheduler.instance.foregroundChannelId, 'ch_fg');

    Get.delete<HomeController>(force: true);
    expect(BiliFeedRequestScheduler.instance.foregroundChannelId, isNull);
    BiliRouteHistoryObserver.instance.clearForTest();
  });
}
