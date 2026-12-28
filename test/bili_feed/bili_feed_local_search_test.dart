import 'dart:io';

import 'package:PiliPlus/bili_feed/core/bili_feed_request_scheduler.dart';
import 'package:PiliPlus/bili_feed/core/bili_filter_engine.dart';
import 'package:PiliPlus/bili_feed/core/bili_history_progress_service.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_channel.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_rule.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_video_item.dart';
import 'package:PiliPlus/bili_feed/page/bili_feed_controller.dart';
import 'package:PiliPlus/bili_feed/page/bili_feed_view.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  late Directory tempDir;

  BiliFeedVideoItemModel makeVideo({
    required String bvid,
    required String title,
    String author = '普通UP',
    String tag = '科技',
  }) => BiliFeedVideoItemModel(
    bvid: bvid,
    title: title,
    owner: BiliFeedOwner(mid: 1001, name: author),
    tag: tag,
  );

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('piliplus-local-search-');
    Hive.init(tempDir.path);
    GStorage.regAdapter();
    GStorage.setting = await Hive.openBox('setting');
    GStorage.localCache = await Hive.openBox('localCache');
    BiliHistoryProgressService.instance.debugMidProvider = () => null;
  });

  tearDownAll(() async {
    BiliHistoryProgressService.instance.resetForTest();
    await Hive.close();
    try {
      await tempDir.delete(recursive: true);
    } on FileSystemException {
      // Windows 偶发文件句柄尚未释放时跳过临时目录清理
    }
  });

  group('BiliFilterEngine.filterLocalFeedItems 本地存量检索', () {
    final sample = [
      makeVideo(
        bvid: 'BV1gemini',
        title: 'Gemini 2.5 實戰教學',
        author: '影视飓风',
        tag: 'AI,大模型,教程',
      ),
      makeVideo(
        bvid: 'BV1claude',
        title: 'Claude Code 深度评测',
        author: '极客湾',
        tag: '编程,AI',
      ),
      makeVideo(
        bvid: 'BV1ad',
        title: 'Gemini 推广广告合集',
        author: '营销号',
        tag: 'AI,广告',
      ),
      makeVideo(
        bvid: 'BV1photo',
        title: '全画幅微单对比',
        author: '影视飓风',
        tag: '摄影,器材',
      ),
    ];

    test('普通关键词跨标题/UP主/标签命中，且自动繁简归一化', () {
      // 繁体标题用简体查
      expect(
        BiliFilterEngine.filterLocalFeedItems(
          sample,
          keyword: '实战教学',
        ).map((e) => e.bvid).toList(),
        ['BV1gemini'],
      );
      // 直接搜 UP 主名（无需写 @）
      expect(
        BiliFilterEngine.filterLocalFeedItems(
          sample,
          keyword: '影视飓风',
        ).map((e) => e.bvid).toList(),
        ['BV1gemini', 'BV1photo'],
      );
      // 直接搜标签词（无需写 #）
      expect(
        BiliFilterEngine.filterLocalFeedItems(
          sample,
          keyword: '摄影',
        ).map((e) => e.bvid).toList(),
        ['BV1photo'],
      );
    });

    test('支持多词 AND、| 分支、-排除、#标签、@UP主 组合语法', () {
      expect(
        BiliFilterEngine.filterLocalFeedItems(
          sample,
          keyword: 'gemini -广告',
        ).map((e) => e.bvid).toList(),
        ['BV1gemini'],
      );
      expect(
        BiliFilterEngine.filterLocalFeedItems(
          sample,
          keyword: 'claude | 摄影',
        ).map((e) => e.bvid).toList(),
        ['BV1claude', 'BV1photo'],
      );
      expect(
        BiliFilterEngine.filterLocalFeedItems(
          sample,
          keyword: '@影视飓风 #教程',
        ).map((e) => e.bvid).toList(),
        ['BV1gemini'],
      );
    });
  });

  group('BiliFeedPage 方案 A 内嵌存量搜索栏', () {
    Future<BiliFeedController> seedChannel({
      required String channelId,
      required List<BiliFeedVideoItemModel> displayed,
      List<BiliFeedVideoItemModel> buffered = const [],
    }) async {
      BiliFeedRequestScheduler.instance.cancelAll();
      Get.reset();
      await GStorage.setting.clear();
      await GStorage.localCache.clear();
      await BiliFeedStorage.saveChannels([
        BiliFeedChannel(id: channelId, name: 'AI选推', enabled: true, order: 0),
      ]);
      await BiliFeedStorage.saveRules([
        BiliFeedRule(
          id: 'rule_1',
          keyword: 'AI',
          enabled: true,
          order: 0,
          currentPage: 2,
        ),
      ], channelId: channelId);
      await BiliFeedStorage.saveLastFeedItems(displayed, channelId: channelId);
      final ctr = Get.put(
        BiliFeedController(channelId: channelId),
        tag: 'curated_$channelId',
      );
      if (buffered.isNotEmpty) {
        ctr.debugInjectWorkerBuffer('rule_1', buffered);
      }
      return ctr;
    }

    testWidgets('悬浮胶囊展开顶部搜索栏，实时检索已展示+buffer存量且不触发网络请求', (
      tester,
    ) async {
      const channelId = 'ch_search_a';
      late BiliFeedController controller;
      int fetchCallCount = 0;

      await tester.runAsync(() async {
        controller = await seedChannel(
          channelId: channelId,
          displayed: [
            makeVideo(
              bvid: 'BV1disp1',
              title: 'Flutter 动画技巧',
              author: '开发者A',
              tag: '编程',
            ),
            makeVideo(
              bvid: 'BV1disp2',
              title: 'Rust 内存模型详解',
              author: '开发者B',
              tag: '系统',
            ),
          ],
          buffered: [
            makeVideo(
              bvid: 'BV1buf1',
              title: 'Flutter 性能调优实战',
              author: '开发者C',
              tag: '编程,性能',
            ),
          ],
        );
        controller
          ..lastRefreshAt = 1
          ..debugFetchBatch =
              ({
                required requestType,
                required epoch,
                required isCancelled,
              }) async {
                fetchCallCount++;
                return const [];
              };
      });

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: BiliFeedPage(channelId: channelId)),
        ),
      );
      await tester.pumpAndSettle();

      // 初始未展开搜索栏，胶囊带搜索按钮
      expect(find.byKey(const ValueKey('feed_local_search_bar')), findsNothing);
      expect(
        find.byKey(const ValueKey('capsule_local_search_btn')),
        findsOneWidget,
      );

      // 点击搜索按钮展开顶部搜索栏，存量应计入 2 条已展示 + 1 条 buffer = 3
      await tester.tap(find.byKey(const ValueKey('capsule_local_search_btn')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('feed_local_search_bar')),
        findsOneWidget,
      );
      expect(find.text('存量 3'), findsOneWidget);

      // 记录进入搜索前已完成的初始预加载次数，验证存量搜索本身 0 网络请求
      final fetchCountBeforeSearch = fetchCallCount;

      // 输入关键词，应同时命中 displayed 与 buffer 中的 Flutter 视频，且 0 网络请求
      await tester.enterText(
        find.byKey(const ValueKey('feed_local_search_field')),
        'flutter',
      );
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('feed_grid')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('feed_local_search_footer')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('feed_refresh_divider')),
        findsNothing,
      );
      expect(find.text('2/3'), findsOneWidget);
      expect(find.text('已检索 3 条本地存量，命中 2 条'), findsOneWidget);
      expect(find.text('Flutter 动画技巧'), findsOneWidget);
      expect(find.text('Flutter 性能调优实战'), findsOneWidget);
      expect(find.text('Rust 内存模型详解'), findsNothing);
      expect(fetchCallCount, fetchCountBeforeSearch);

      // 在搜索态下移除一条来自 buffer 的视频，命中数实时更新
      expect(controller.removeItemByModel(makeVideo(bvid: 'BV1buf1', title: '')), isTrue);
      await tester.pumpAndSettle();
      expect(find.text('1/2'), findsOneWidget);
      expect(find.text('Flutter 性能调优实战'), findsNothing);

      // 输入无命中词展示空态，点击「清空搜索」恢复原列表
      await tester.enterText(
        find.byKey(const ValueKey('feed_local_search_field')),
        '不存在的视频关键词xyz',
      );
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('feed_empty_local_search')),
        findsOneWidget,
      );

      await tester.tap(
        find.byKey(const ValueKey('feed_empty_local_search_clear')),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('feed_grid')), findsOneWidget);

      // 点击收起按钮关闭搜索栏
      await tester.tap(find.byKey(const ValueKey('feed_local_search_close')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('feed_local_search_bar')), findsNothing);
    });
  });
}
