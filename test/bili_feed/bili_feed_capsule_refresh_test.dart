import 'dart:async';
import 'dart:io';

import 'package:PiliPlus/bili_feed/core/bili_feed_cache_store.dart';
import 'package:PiliPlus/bili_feed/core/bili_feed_request_scheduler.dart';
import 'package:PiliPlus/bili_feed/core/bili_history_progress_service.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_channel.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_rule.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_video_item.dart';
import 'package:PiliPlus/bili_feed/page/bili_feed_controller.dart';
import 'package:PiliPlus/bili_feed/page/bili_feed_view.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/models/common/search/video_search_type.dart';
import 'package:PiliPlus/pages/search_panel/video/widgets/video_search_filter_sheet.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  late Directory tempDir;

  BiliFeedVideoItemModel buildVideo(String bvid, {String? title}) =>
      BiliFeedVideoItemModel(
        bvid: bvid,
        title: title ?? '视频_$bvid',
        owner: BiliFeedOwner(mid: 1, name: 'UP'),
      );

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('piliplus-capsule-test-');
    Hive.init(tempDir.path);
    GStorage.regAdapter();
    GStorage.setting = await Hive.openBox('setting');
    GStorage.localCache = await Hive.openBox('localCache');
    BiliHistoryProgressService.instance.debugMidProvider = () => null;
    BiliFeedCacheStore.instance.debugDirectoryProvider = () async => tempDir;
  });

  tearDownAll(() async {
    BiliFeedCacheStore.instance.resetForTest();
    BiliHistoryProgressService.instance.resetForTest();
    await Hive.close();
    try {
      await tempDir.delete(recursive: true);
    } on FileSystemException {
      // Windows 下 Hive 关闭后文件句柄释放偶发延迟，忽略临时目录残留
    }
  });

  Future<BiliFeedController> createSeededController({
    String channelId = 'ch_test',
    List<BiliFeedVideoItemModel>? cachedItems,
    int initialRulePage = 3,
  }) async {
    await BiliFeedStorage.saveChannels([
      BiliFeedChannel(
        id: channelId,
        name: '测试',
        enabled: true,
        order: 0,
      ),
    ]);
    await BiliFeedStorage.saveRules(
      [
        BiliFeedRule(
          id: 'rule_1',
          keyword: '测试关键词',
          enabled: true,
          order: 0,
          currentPage: initialRulePage,
        ),
      ],
      channelId: channelId,
    );
    if (cachedItems != null && cachedItems.isNotEmpty) {
      await BiliFeedStorage.saveLastFeedItems(
        cachedItems,
        channelId: channelId,
      );
    }

    final controller = BiliFeedController(channelId: channelId)..onInit();
    await controller.debugDiskHydrationFuture;
    return controller;
  }

  group('BiliFeedPage 左下角悬浮胶囊与顶部圆盘 UI', () {
    testWidgets('已移除「仅精选」按钮、刷新图标静止不旋转，请求中展示顶部圆盘转圈并动态切换 Tooltip', (tester) async {
      const channelId = 'ch_ui';
      late BiliFeedController controller;
      await tester.runAsync(() async {
        BiliFeedRequestScheduler.instance.cancelAll();
        Get.reset();
        await GStorage.setting.clear();
        await GStorage.localCache.clear();
        await GStorage.setting.put(SettingBoxKey.qualityBadgeEnabled, true);
        controller =
            (await createSeededController(
                channelId: channelId,
                cachedItems: [buildVideo('BV_UI_1')],
              ))
              ..debugFetchBatch =
                  ({
                    required requestType,
                    required epoch,
                    required isCancelled,
                  }) async => const [];
        Get.put<BiliFeedController>(controller, tag: 'curated_$channelId');
        controller.hasMore.value = false;
      });

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: BiliFeedPage(channelId: channelId),
          ),
        ),
      );
      await tester.pump();

      final refreshingDiscFinder = find.byKey(
        const ValueKey('capsule_refreshing_indicator'),
      );

      // 胶囊中包含规则设置与静止刷新图标，不包含「仅精选」图标与旋转过渡
      expect(find.byIcon(Icons.tune_rounded), findsOneWidget);
      expect(find.byIcon(Icons.refresh_rounded), findsOneWidget);
      expect(find.byIcon(Icons.verified_rounded), findsNothing);
      expect(find.byIcon(Icons.verified_outlined), findsNothing);
      expect(refreshingDiscFinder, findsNothing);

      // 空闲态 Tooltip 文案
      expect(find.byTooltip('刷新（长按重拉）'), findsOneWidget);

      // 单击刷新请求态：顶部圆盘转圈出现，Tooltip 切为「点击取消刷新」
      controller.isCapsuleRefreshing.value = true;
      await tester.pump();
      expect(find.byTooltip('点击取消刷新'), findsOneWidget);
      expect(refreshingDiscFinder, findsOneWidget);
      final disc = tester.widget<RefreshProgressIndicator>(
        refreshingDiscFinder,
      );
      expect(disc.value, isNull);

      // 请求结束：顶部圆盘收起
      controller.isCapsuleRefreshing.value = false;
      await tester.pump();
      expect(find.byTooltip('刷新（长按重拉）'), findsOneWidget);
      expect(refreshingDiscFinder, findsNothing);

      await tester.pump(const Duration(seconds: 1));
      await tester.runAsync(() async {
        BiliFeedRequestScheduler.instance.cancelAll();
        Get.reset();
      });
    });

    testWidgets('长按刷新按钮展示顶部环形进度条：中途松手回缩不误触，满 1 秒弹重拉确认框', (tester) async {
      const channelId = 'ch_hold_ring';
      late BiliFeedController controller;
      int fetchCallCount = 0;

      await tester.runAsync(() async {
        BiliFeedRequestScheduler.instance.cancelAll();
        Get.reset();
        await GStorage.setting.clear();
        await GStorage.localCache.clear();
        controller =
            (await createSeededController(
                channelId: channelId,
                cachedItems: [buildVideo('BV_HOLD_1')],
              ))
              ..debugShowToast = (_) {}
              ..debugFetchBatch =
                  ({
                    required requestType,
                    required epoch,
                    required isCancelled,
                  }) async {
                    fetchCallCount++;
                    return const [];
                  };
        Get.put<BiliFeedController>(controller, tag: 'curated_$channelId');
        controller.hasMore.value = false;
      });

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: BiliFeedPage(channelId: channelId),
          ),
        ),
      );
      await tester.pump();

      final refreshCenter = tester.getCenter(find.byIcon(Icons.refresh_rounded));
      final indicatorFinder = find.byKey(
        const ValueKey('capsule_reload_hold_indicator'),
      );

      // 1. 初始状态不显示顶部蓄力圆环
      expect(indicatorFinder, findsNothing);

      // 2. 按住 100ms（未超过 150ms 起动延迟）不闪现圆环；越过 150ms 起动后推进 350ms 出现确定进度环形条；中途松手后回缩隐藏且不误触单击刷新
      final gesture1 = await tester.startGesture(refreshCenter);
      await tester.pump(const Duration(milliseconds: 100));
      expect(indicatorFinder, findsNothing);

      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 350));
      expect(indicatorFinder, findsOneWidget);
      final midIndicator = tester.widget<CircularProgressIndicator>(
        indicatorFinder,
      );
      expect(midIndicator.value, isNotNull);
      expect(midIndicator.value!, greaterThan(0.3));
      expect(midIndicator.value!, lessThan(0.6));

      await gesture1.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(indicatorFinder, findsNothing);
      expect(find.text('清空并重新加载'), findsNothing);
      expect(fetchCallCount, 0);

      // 3. 请求加载期间按住不触发顶部蓄力环形进度条
      controller.isCapsuleRefreshing.value = true;
      await tester.pump();
      final gestureSpin = await tester.startGesture(refreshCenter);
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pump(const Duration(milliseconds: 350));
      expect(indicatorFinder, findsNothing);
      await gestureSpin.up();
      await tester.pump();
      controller.isCapsuleRefreshing.value = false;
      await tester.pump();

      // 4. 持续按满 1 秒（150ms 延迟 + 850ms 蓄力）弹出「清空并重新加载」确认框
      final gestureFull = await tester.startGesture(refreshCenter);
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pump(const Duration(milliseconds: 850));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('清空并重新加载'), findsOneWidget);
      expect(indicatorFinder, findsNothing);

      await gestureFull.up();
      await tester.pump();

      // 关闭弹窗并确认未触发额外单击刷新
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(find.text('清空并重新加载'), findsNothing);
      expect(fetchCallCount, 0);

      await tester.pump(const Duration(seconds: 1));
      await tester.runAsync(() async {
        BiliFeedRequestScheduler.instance.cancelAll();
        Get.reset();
      });
    });

    testWidgets('系统关闭动画/开启减少动态效果时，长按刷新仍需严格按满 1 秒而非提前触发', (tester) async {
      const channelId = 'ch_hold_disable_anim';
      late BiliFeedController controller;
      int fetchCallCount = 0;

      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );

      await tester.runAsync(() async {
        BiliFeedRequestScheduler.instance.cancelAll();
        Get.reset();
        await GStorage.setting.clear();
        await GStorage.localCache.clear();
        controller =
            (await createSeededController(
                channelId: channelId,
                cachedItems: [buildVideo('BV_ANIM_1')],
              ))
              ..debugShowToast = (_) {}
              ..debugFetchBatch =
                  ({
                    required requestType,
                    required epoch,
                    required isCancelled,
                  }) async {
                    fetchCallCount++;
                    return const [];
                  };
        Get.put<BiliFeedController>(controller, tag: 'curated_$channelId');
        controller.hasMore.value = false;
      });

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: BiliFeedPage(channelId: channelId),
          ),
        ),
      );
      await tester.pump();

      final refreshCenter = tester.getCenter(find.byIcon(Icons.refresh_rounded));
      final indicatorFinder = find.byKey(
        const ValueKey('capsule_reload_hold_indicator'),
      );

      final gesture = await tester.startGesture(refreshCenter);
      // 按住 150ms + 300ms：蓄力中但绝不能提前触发重拉弹窗或请求
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pump(const Duration(milliseconds: 300));
      expect(indicatorFinder, findsOneWidget);
      expect(find.text('清空并重新加载'), findsNothing);
      expect(fetchCallCount, 0);

      // 补足剩余 550ms（合计满 1000ms）后才弹出确认框
      await tester.pump(const Duration(milliseconds: 550));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('清空并重新加载'), findsOneWidget);

      await gesture.up();
      await tester.pump();
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();

      await tester.pump(const Duration(seconds: 1));
      await tester.runAsync(() async {
        BiliFeedRequestScheduler.instance.cancelAll();
        Get.reset();
      });
    });
  });

  group('BiliFeedController 胶囊刷新与取消状态机', () {
    setUp(() async {
      BiliFeedRequestScheduler.instance.cancelAll();
      Get.reset();
      await GStorage.setting.clear();
      await GStorage.localCache.clear();
    });

    tearDown(() {
      BiliFeedRequestScheduler.instance.cancelAll();
      Get.reset();
    });
    test('普通 onRefresh 与 onLoadMore 不会触发 isCapsuleRefreshing', () async {
      final controller = await createSeededController(
        cachedItems: [buildVideo('BV_INIT')],
      );
      final toasts = <String>[];
      controller.debugShowToast = toasts.add;

      final refreshCompleter = Completer<List<BiliFeedVideoItemModel>>();
      controller.debugFetchBatch =
          ({
            required requestType,
            required epoch,
            required isCancelled,
          }) => refreshCompleter.future;

      final refreshFuture = controller.onRefresh();
      await Future<void>.delayed(Duration.zero);
      expect(controller.loadingRx.value, isTrue);
      expect(controller.isCapsuleRefreshing.value, isFalse);

      refreshCompleter.complete([buildVideo('BV_NEW_1')]);
      await refreshFuture;
      expect(controller.loadingRx.value, isFalse);
      expect(controller.isCapsuleRefreshing.value, isFalse);
      expect(controller.items.first.bvid, 'BV_NEW_1');

      final loadMoreCompleter = Completer<List<BiliFeedVideoItemModel>>();
      controller.debugFetchBatch =
          ({
            required requestType,
            required epoch,
            required isCancelled,
          }) => loadMoreCompleter.future;

      final loadMoreFuture = controller.onLoadMore();
      await Future<void>.delayed(Duration.zero);
      expect(controller.loadingRx.value, isTrue);
      expect(controller.isCapsuleRefreshing.value, isFalse);

      loadMoreCompleter.complete([buildVideo('BV_MORE_1')]);
      await loadMoreFuture;
      expect(controller.loadingRx.value, isFalse);
      expect(controller.isCapsuleRefreshing.value, isFalse);
      expect(controller.items.last.bvid, 'BV_MORE_1');

      controller.onClose();
    });

    test('胶囊单击刷新中途再次点击：立即停转、取消请求、回滚快照且丢弃过期结果', () async {
      final controller = await createSeededController(
        channelId: 'ch_cancel_tap',
        cachedItems: [buildVideo('BV_KEEP_1'), buildVideo('BV_KEEP_2')],
        initialRulePage: 5,
      );
      final toasts = <String>[];
      controller.debugShowToast = toasts.add;

      final pending = Completer<List<BiliFeedVideoItemModel>>();
      bool Function()? capturedIsCancelled;
      controller.debugFetchBatch =
          ({
            required requestType,
            required epoch,
            required isCancelled,
          }) {
            capturedIsCancelled = isCancelled;
            // 模拟 _executeFetchBatch 第 4 阶段提前写入 _globalSeenIds 后，在第 5b 阶段挂起等待
            controller.debugGlobalSeenIds.add('BV_UNSHOWN_MIDFLIGHT');
            return pending.future;
          };

      final firstTapFuture = controller.onCapsuleRefreshTap();
      await Future<void>.delayed(Duration.zero);

      expect(controller.isCapsuleRefreshing.value, isTrue);
      expect(controller.loadingRx.value, isTrue);
      expect(capturedIsCancelled?.call(), isFalse);
      expect(
        controller.debugGlobalSeenIds.contains('BV_UNSHOWN_MIDFLIGHT'),
        isTrue,
      );

      // 再次点击刷新按钮触发取消
      await controller.onCapsuleRefreshTap();

      expect(controller.isCapsuleRefreshing.value, isFalse);
      expect(controller.loadingRx.value, isFalse);
      expect(controller.isLoading, isFalse);
      expect(capturedIsCancelled?.call(), isTrue);
      expect(toasts, ['已取消刷新请求']);
      expect(
        controller.items.map((e) => e.bvid).toList(),
        ['BV_KEEP_1', 'BV_KEEP_2'],
      );
      // 单击取消必须无条件回滚 _globalSeenIds，未展示视频 ID 不得永久脏写
      expect(
        controller.debugGlobalSeenIds.contains('BV_UNSHOWN_MIDFLIGHT'),
        isFalse,
      );
      expect(
        controller.debugGlobalSeenIds,
        containsAll(['BV_KEEP_1', 'BV_KEEP_2']),
      );
      expect(
        BiliFeedStorage.getRules(channelId: 'ch_cancel_tap').single.currentPage,
        5,
      );

      // 过期响应稍后返回，不得写入列表也不得再弹 Toast
      pending.complete([buildVideo('BV_STALE')]);
      await firstTapFuture;
      expect(
        controller.items.map((e) => e.bvid).toList(),
        ['BV_KEEP_1', 'BV_KEEP_2'],
      );
      expect(toasts, ['已取消刷新请求']);

      controller.onClose();
    });

    test('胶囊长按重拉中途取消：退出骨架屏、完整恢复原列表且不覆写 Hive 页码、丢弃过期结果', () async {
      final controller = await createSeededController(
        channelId: 'ch_cancel_reload',
        cachedItems: [buildVideo('BV_OLD_1'), buildVideo('BV_OLD_2')],
        initialRulePage: 4,
      );
      controller.lastRefreshAt = 1;
      final toasts = <String>[];
      controller.debugShowToast = toasts.add;

      final pending = Completer<List<BiliFeedVideoItemModel>>();
      controller.debugFetchBatch =
          ({
            required requestType,
            required epoch,
            required isCancelled,
          }) => pending.future;

      final reloadFuture = controller.onCapsuleReload();
      await Future<void>.delayed(Duration.zero);

      expect(controller.isCapsuleRefreshing.value, isTrue);
      expect(controller.loadingState.value, isA<Loading>());
      expect(controller.items, isEmpty);
      // 未在请求完成前覆写 Hive 页码
      expect(
        BiliFeedStorage.getRules(
          channelId: 'ch_cancel_reload',
        ).single.currentPage,
        4,
      );

      // 单击刷新按钮取消长按重拉
      await controller.onCapsuleRefreshTap();

      expect(controller.isCapsuleRefreshing.value, isFalse);
      expect(controller.loadingRx.value, isFalse);
      expect(controller.loadingState.value, isA<Success>());
      expect(
        controller.items.map((e) => e.bvid).toList(),
        ['BV_OLD_1', 'BV_OLD_2'],
      );
      expect(controller.lastRefreshAt, 1);
      expect(toasts, ['已取消刷新请求']);

      // 过期响应返回后不得覆写已恢复的列表
      pending.complete([buildVideo('BV_STALE_RELOAD')]);
      await reloadFuture;
      expect(
        controller.items.map((e) => e.bvid).toList(),
        ['BV_OLD_1', 'BV_OLD_2'],
      );

      controller.onClose();
    });

    test('极端场景：骨架屏初始态触发长按重拉后取消，兜底为空 Success 不卡骨架屏', () async {
      final controller = await createSeededController(
        channelId: 'ch_skeleton_fallback',
        cachedItems: [buildVideo('BV_TMP')],
      );
      final toasts = <String>[];
      controller.debugShowToast = toasts.add;

      // 模拟首屏仍处于 Loading 骨架屏
      controller.items.clear();
      controller.loadingState.value = LoadingState.loading();

      final pending = Completer<List<BiliFeedVideoItemModel>>();
      controller.debugFetchBatch =
          ({
            required requestType,
            required epoch,
            required isCancelled,
          }) => pending.future;

      final reloadFuture = controller.onCapsuleReload();
      await Future<void>.delayed(Duration.zero);
      expect(controller.isCapsuleRefreshing.value, isTrue);

      await controller.onCapsuleRefreshTap();

      expect(controller.isCapsuleRefreshing.value, isFalse);
      expect(controller.loadingState.value, isA<Success>());
      expect(
        (controller.loadingState.value as Success).response,
        isEmpty,
      );

      pending.complete([buildVideo('BV_LATE')]);
      await reloadFuture;
      expect(controller.items, isEmpty);

      controller.onClose();
    });

    test('非胶囊 onLoadMore 进行中点击胶囊刷新：安全抢占且旧任务结束不误清旋转态', () async {
      final controller = await createSeededController(
        channelId: 'ch_preempt',
        cachedItems: [buildVideo('BV_BASE')],
      );
      final toasts = <String>[];
      controller.debugShowToast = toasts.add;

      final loadMoreCompleter = Completer<List<BiliFeedVideoItemModel>>();
      final capsuleCompleter = Completer<List<BiliFeedVideoItemModel>>();
      int callIndex = 0;

      controller.debugFetchBatch =
          ({
            required requestType,
            required epoch,
            required isCancelled,
          }) {
            callIndex++;
            return callIndex == 1
                ? loadMoreCompleter.future
                : capsuleCompleter.future;
          };

      final loadMoreFuture = controller.onLoadMore();
      await Future<void>.delayed(Duration.zero);
      expect(controller.loadingRx.value, isTrue);
      expect(controller.isCapsuleRefreshing.value, isFalse);

      // 在 onLoadMore 进行中点击胶囊刷新：抢占旧请求并启动旋转
      final capsuleFuture = controller.onCapsuleRefreshTap();
      await Future<void>.delayed(Duration.zero);
      expect(controller.isCapsuleRefreshing.value, isTrue);

      // 旧的 onLoadMore 响应晚返回：不得写入结果，也不得把新请求的旋转/加载态清零
      loadMoreCompleter.complete([buildVideo('BV_OLD_MORE')]);
      await loadMoreFuture;
      await Future<void>.delayed(Duration.zero);
      expect(controller.isCapsuleRefreshing.value, isTrue);
      expect(controller.loadingRx.value, isTrue);
      expect(controller.items.any((e) => e.bvid == 'BV_OLD_MORE'), isFalse);

      // 新的胶囊刷新完成：正常头插并停转
      capsuleCompleter.complete([buildVideo('BV_FRESH_1')]);
      await capsuleFuture;
      expect(controller.isCapsuleRefreshing.value, isFalse);
      expect(controller.loadingRx.value, isFalse);
      expect(controller.items.first.bvid, 'BV_FRESH_1');

      controller.onClose();
    });

    test('频道三项筛选变更触发全量重载、清缓存并将参数同步至 Worker', () async {
      const channelId = 'ch_filter_sync';
      final controller = await createSeededController(
        channelId: channelId,
        cachedItems: [buildVideo('BV_OLD_FILTER')],
      );

      // 初始为默认不限/全部时长/全部（选推内置全时段发布时间兜底去算法推荐）
      expect(controller.debugWorkerFilterParams, hasLength(1));
      final initParams = controller.debugWorkerFilterParams.single;
      expect(initParams.durationType, VideoDurationType.all);
      expect(initParams.zoneType, VideoZoneType.all);
      expect(
        initParams.pubBegin,
        VideoSearchFilterHelper.bilibiliLaunchPubBeginSec,
      );
      expect(initParams.pubEnd, isNotNull);
      expect(initParams.pubEnd!, greaterThanOrEqualTo(initParams.pubBegin!));

      // 修改频道筛选为：最近一周 + 10-30分钟 + 科技
      await BiliFeedStorage.updateChannelSearchFilter(
        channelId,
        const VideoSearchFilterSelection(
          pubTimeType: VideoPubTimeType.week,
          durationType: VideoDurationType.halfHour,
          zoneType: VideoZoneType.tech,
        ),
      );

      int fetchCalls = 0;
      controller.debugFetchBatch =
          ({
            required requestType,
            required epoch,
            required isCancelled,
          }) async {
            fetchCalls++;
            return [buildVideo('BV_TECH_WEEK')];
          };

      // 即使未显式传 fullReload，检测到频道筛选指纹变更也会自动清缓存并全量重载
      await controller.onRulesChanged();

      expect(fetchCalls, 1);
      expect(controller.items.map((e) => e.bvid).toList(), ['BV_TECH_WEEK']);

      final updatedParams = controller.debugWorkerFilterParams.single;
      expect(updatedParams.durationType, VideoDurationType.halfHour);
      expect(updatedParams.zoneType, VideoZoneType.tech);
      expect(updatedParams.pubBegin, isNotNull);
      expect(updatedParams.pubEnd, isNotNull);
      expect(updatedParams.pubEnd!, greaterThan(updatedParams.pubBegin!));

      controller.onClose();
    });
  });
}
