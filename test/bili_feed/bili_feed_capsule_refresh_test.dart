import 'dart:async';
import 'dart:io';

import 'package:PiliPlus/bili_feed/core/bili_feed_request_scheduler.dart';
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
  });

  tearDownAll(() async {
    await Hive.close();
    await tempDir.delete(recursive: true);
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
    return controller;
  }

  group('SpinningRefreshIcon Widget', () {
    testWidgets('随 RxBool 启停旋转，且不触发父树重建', (tester) async {
      final isSpinning = false.obs;
      int parentBuildCount = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) {
                parentBuildCount++;
                return SpinningRefreshIcon(isSpinning: isSpinning);
              },
            ),
          ),
        ),
      );

      RotationTransition getTransition() => tester.widget<RotationTransition>(
        find.descendant(
          of: find.byType(SpinningRefreshIcon),
          matching: find.byType(RotationTransition),
        ),
      );

      expect(parentBuildCount, 1);
      expect(getTransition().turns.value, 0.0);

      // 未旋转态推进时间不应产生角度变化
      await tester.pump(const Duration(milliseconds: 450));
      expect(getTransition().turns.value, 0.0);

      // 开启旋转：应持续顺时针旋转，且父级不重建
      isSpinning.value = true;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));
      expect(parentBuildCount, 1);
      expect(getTransition().turns.value, greaterThan(0.4));
      expect(getTransition().turns.value, lessThan(0.6));

      // 超过一圈继续循环旋转
      await tester.pump(const Duration(milliseconds: 600));
      expect(getTransition().turns.value, greaterThan(0.0));

      // 关闭旋转：立即停止并归零
      isSpinning.value = false;
      await tester.pump();
      expect(getTransition().turns.value, 0.0);
      await tester.pump(const Duration(milliseconds: 450));
      expect(getTransition().turns.value, 0.0);
      expect(parentBuildCount, 1);
    });

    testWidgets('didUpdateWidget 切换 RxBool 后正确解绑旧监听并响应新状态', (tester) async {
      final firstRx = false.obs;
      final secondRx = false.obs;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: SpinningRefreshIcon(isSpinning: firstRx)),
        ),
      );

      RotationTransition getTransition() => tester.widget<RotationTransition>(
        find.descendant(
          of: find.byType(SpinningRefreshIcon),
          matching: find.byType(RotationTransition),
        ),
      );

      // 切换为监听 secondRx
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: SpinningRefreshIcon(isSpinning: secondRx)),
        ),
      );

      // 修改旧 RxBool 不应触发旋转
      firstRx.value = true;
      await tester.pump(const Duration(milliseconds: 450));
      expect(getTransition().turns.value, 0.0);

      // 修改新 RxBool 应立即启动旋转
      secondRx.value = true;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));
      expect(getTransition().turns.value, greaterThan(0.4));

      secondRx.value = false;
      await tester.pump();
      expect(getTransition().turns.value, 0.0);
    });
  });

  group('BiliFeedPage 左下角悬浮胶囊 UI', () {
    testWidgets('已移除「仅精选」按钮且保留设置与旋转刷新按钮并动态切换 Tooltip', (tester) async {
      const channelId = 'ch_ui';
      late BiliFeedController controller;
      await tester.runAsync(() async {
        BiliFeedRequestScheduler.instance.cancelAll();
        Get.reset();
        await GStorage.setting.clear();
        await GStorage.localCache.clear();
        await GStorage.setting.put(SettingBoxKey.qualityBadgeEnabled, true);
        controller = await createSeededController(
          channelId: channelId,
          cachedItems: [buildVideo('BV_UI_1')],
        );
        controller.hasMore.value = false;
        controller.debugFetchBatch =
            ({
              required requestType,
              required epoch,
              required isCancelled,
            }) async => const [];
        Get.put<BiliFeedController>(controller, tag: 'curated_$channelId');
      });

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: BiliFeedPage(channelId: channelId),
          ),
        ),
      );
      await tester.pump();

      // 胶囊中包含规则设置与旋转刷新图标，不包含「仅精选」图标
      expect(find.byIcon(Icons.tune_rounded), findsOneWidget);
      expect(find.byType(SpinningRefreshIcon), findsOneWidget);
      expect(find.byIcon(Icons.verified_rounded), findsNothing);
      expect(find.byIcon(Icons.verified_outlined), findsNothing);

      // 空闲态 Tooltip 文案
      expect(find.byTooltip('刷新（长按重拉）'), findsOneWidget);

      // 旋转态 Tooltip 文案切换
      controller.isCapsuleRefreshing.value = true;
      await tester.pump();
      expect(find.byTooltip('点击取消刷新'), findsOneWidget);

      controller.isCapsuleRefreshing.value = false;
      await tester.pump();
      expect(find.byTooltip('刷新（长按重拉）'), findsOneWidget);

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

      // 初始为默认不限/全部时长/全部
      expect(controller.debugWorkerFilterParams, hasLength(1));
      final initParams = controller.debugWorkerFilterParams.single;
      expect(initParams.durationType, VideoDurationType.all);
      expect(initParams.zoneType, VideoZoneType.all);
      expect(initParams.pubBegin, isNull);
      expect(initParams.pubEnd, isNull);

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
