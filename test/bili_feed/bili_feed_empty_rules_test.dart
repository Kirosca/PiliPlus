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
import 'package:PiliPlus/common/skeleton/video_card_v.dart';
import 'package:PiliPlus/common/widgets/loading_widget/http_error.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/utils/storage.dart';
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
}
