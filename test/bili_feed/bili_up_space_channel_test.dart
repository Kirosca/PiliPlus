import 'dart:io';

import 'package:PiliPlus/bili_feed/core/bili_feed_cache_store.dart';
import 'package:PiliPlus/bili_feed/core/bili_feed_request_scheduler.dart';
import 'package:PiliPlus/bili_feed/core/bili_up_space_service.dart';
import 'package:PiliPlus/bili_feed/core/bili_video_blacklist_service.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_channel.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_rule.dart';
import 'package:PiliPlus/bili_feed/page/bili_feed_channels_view.dart';
import 'package:PiliPlus/bili_feed/page/bili_feed_controller.dart';
import 'package:PiliPlus/grpc/bilibili/app/archive/v1.pb.dart'
    as archive_pb
    show Arc, Author, Rights, Stat;
import 'package:PiliPlus/grpc/bilibili/app/interfaces/v1.pb.dart'
    show Arc, SearchArchiveReply;
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/models/common/search/video_search_type.dart';
import 'package:PiliPlus/models/search/result.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:fixnum/fixnum.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';

Arc _makeArc({
  required int aid,
  required String title,
  required int pubdate,
  required int mid,
  required String authorName,
  int duration = 600,
  int view = 120000,
  int like = 9000,
  int fav = 4000,
  int reply = 300,
  int danmaku = 500,
  String typeName = '数码',
  bool isPugv = false,
  int arcPay = 0,
}) {
  return Arc(
    isPugv: isPugv,
    archive: archive_pb.Arc(
      aid: Int64(aid),
      title: title,
      desc: 'desc_$aid',
      pic: '',
      pubdate: Int64(pubdate),
      ctime: Int64(pubdate),
      duration: Int64(duration),
      typeName: typeName,
      author: archive_pb.Author(mid: Int64(mid), name: authorName, face: ''),
      stat: archive_pb.Stat(
        aid: Int64(aid),
        view: view,
        danmaku: danmaku,
        reply: reply,
        fav: fav,
        like: like,
      ),
      rights: archive_pb.Rights(arcPay: arcPay),
    ),
  );
}

void main() {
  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('bili_up_space_channel_');
    Hive.init(tempDir.path);
    GStorage.setting = await Hive.openBox('setting');
    GStorage.localCache = await Hive.openBox('localCache');
    BiliFeedCacheStore.instance.debugDirectoryProvider = () async => tempDir;
  });

  setUp(() async {
    Get.testMode = true;
    await GStorage.setting.clear();
    await GStorage.localCache.clear();
    BiliUpSpaceService.resetForTest();
    BiliVideoBlacklistService.resetForTest();
    BiliFeedRequestScheduler.instance.cancelAll();
    BiliFeedCacheStore.instance.resetForTest();
    BiliFeedCacheStore.instance.debugDirectoryProvider = () async => tempDir;
  });

  tearDown(() {
    Get.reset();
    BiliUpSpaceService.resetForTest();
    BiliFeedRequestScheduler.instance.cancelAll();
  });

  tearDownAll(() async {
    BiliFeedCacheStore.instance.resetForTest();
    try {
      await Hive.close().timeout(const Duration(seconds: 2));
    } catch (_) {}
    try {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    } catch (_) {}
  });

  group('模型与导入导出兼容性', () {
    test('UP 主频道序列化/反序列化正确，强制忽略分区与额外排序，旧数据默认 keyword', () {
      final legacy = BiliFeedChannel.fromJson({
        'id': 'legacy_1',
        'name': '旧频道',
      });
      expect(legacy.isUpSpaceChannel, isFalse);
      expect(legacy.resolvedChannelType, BiliFeedChannelType.keyword);
      expect(legacy.toJson().containsKey('channelTypeName'), isFalse);

      final upChannel = BiliFeedChannel(
        id: 'up_1',
        name: '追更',
        channelTypeName: BiliFeedChannelType.upSpace.name,
        zoneTypeName: VideoZoneType.tech.name,
        sortOrderName: ArchiveFilterType.click.name,
        durationTypeName: VideoDurationType.halfHour.name,
      );
      expect(upChannel.isUpSpaceChannel, isTrue);
      expect(upChannel.resolvedZoneType, VideoZoneType.all);
      expect(upChannel.resolvedSortOrder, ArchiveFilterType.pubdate);
      expect(upChannel.hasCustomSortOrder, isFalse);
      expect(upChannel.configFingerprint, startsWith('type:upSpace|filter:'));

      final roundTrip = BiliFeedChannel.fromJson(upChannel.toJson());
      expect(roundTrip.isUpSpaceChannel, isTrue);
      expect(roundTrip.resolvedDurationType, VideoDurationType.halfHour);
    });

    test('单频道导出/导入保留 upMid 与 upFace，并拦截跨类型误导', () async {
      final kwCh = BiliFeedChannel(id: 'kw_1', name: '关键词', order: 0);
      final upCh = BiliFeedChannel(
        id: 'up_1',
        name: 'UP主',
        order: 1,
        channelTypeName: BiliFeedChannelType.upSpace.name,
      );
      await BiliFeedStorage.saveChannels([kwCh, upCh]);
      final upRules = [
        BiliFeedRule(
          id: 'u1',
          keyword: '影视飓风',
          upMid: 946974,
          upFace: 'https://i0.hdslb.com/1.jpg',
          order: 0,
        ),
        BiliFeedRule(
          id: 'u2',
          keyword: '重复影视飓风',
          upMid: 946974,
          order: 1,
        ),
      ];
      await BiliFeedStorage.saveRules(upRules, channelId: upCh.id);

      final exportedUp = BiliFeedStorage.exportSingleChannelData(
        channelId: upCh.id,
      );
      expect(exportedUp['channelTypeName'], 'upSpace');
      expect(exportedUp.containsKey('sortOrderName'), isFalse);

      // 不能导入到关键词频道
      await expectLater(
        () => BiliFeedStorage.importSingleChannelData(
          exportedUp,
          channelId: kwCh.id,
        ),
        throwsA(isA<String>()),
      );

      // 导入到 UP 主频道自动按 mid 去重并清理非法分区
      exportedUp['filter'] = {
        'durationTypeName': 'halfHour',
        'zoneTypeName': 'tech',
      };
      final imported = await BiliFeedStorage.importSingleChannelData(
        exportedUp,
        channelId: upCh.id,
      );
      expect(imported.rules.length, 1);
      expect(imported.rules.first.upMid, 946974);
      expect(imported.rules.first.upFace, 'https://i0.hdslb.com/1.jpg');
      expect(imported.filter?.zoneType, VideoZoneType.all);
      expect(imported.filter?.durationType, VideoDurationType.halfHour);
    });
  });

  group('BiliUpSpaceService 单元测试', () {
    test('searchUsers 剥离 HTML 标签、补齐 https 头像并按 mid 去重', () async {
      BiliUpSpaceService.debugSearchUserFetcher = (kw) async => Success(
        SearchUserData(
          list: [
            SearchUserItemModel(
              mid: 946974,
              uname: '<em>影视飓风</em>',
              upic: '//i0.hdslb.com/face.jpg',
              fans: 10000000,
              videos: 954,
              usign: '无限进步',
            ),
            SearchUserItemModel(
              mid: 946974,
              uname: '影视飓风重复',
              upic: '',
              fans: 10,
            ),
          ],
        ),
      );

      final res = await BiliUpSpaceService.searchUsers('影视飓风');
      expect(res, isA<Success<List<BiliUpSearchCandidate>>>());
      final list = (res as Success<List<BiliUpSearchCandidate>>).response;
      expect(list.length, 1);
      expect(list.first.mid, 946974);
      expect(list.first.name, '影视飓风');
      expect(list.first.face, 'https://i0.hdslb.com/face.jpg');
      expect(list.first.fans, 10000000);
    });

    test('filterByPubTime 兼容置顶旧视频并在末条越界时置 boundary', () {
      final pinned = BiliUpSpaceService.arcToSearchVideoItem(
        _makeArc(
          aid: 1,
          title: '置顶旧视频',
          pubdate: 1600000000,
          mid: 946974,
          authorName: '影视飓风',
        ),
      );
      final newer = BiliUpSpaceService.arcToSearchVideoItem(
        _makeArc(
          aid: 2,
          title: '新视频',
          pubdate: 1750000000,
          mid: 946974,
          authorName: '影视飓风',
        ),
      );
      final old = BiliUpSpaceService.arcToSearchVideoItem(
        _makeArc(
          aid: 3,
          title: '旧视频',
          pubdate: 1650000000,
          mid: 946974,
          authorName: '影视飓风',
        ),
      );

      final p1 = BiliUpSpaceService.filterByPubTime(
        [pinned, newer],
        pubBegin: 1700000000,
      );
      expect(p1.filtered.map((e) => e.aid), [2]);
      expect(p1.reachedPubBeginBoundary, isFalse);

      final p2 = BiliUpSpaceService.filterByPubTime(
        [newer, old],
        pubBegin: 1700000000,
      );
      expect(p2.filtered.map((e) => e.aid), [2]);
      expect(p2.reachedPubBeginBoundary, isTrue);
    });
  });

  group('BiliFeedController UP 主频道端到端拉取与混排', () {
    test('多 UP 均分配额且批内按发布时间倒序排列，并支持突破 50 页上限与时长/黑名单过滤', () async {
      final upChannel = BiliFeedChannel(
        id: 'up_ch',
        name: '追更',
        channelTypeName: BiliFeedChannelType.upSpace.name,
        durationTypeName: VideoDurationType.tenMins.name,
      );
      await BiliFeedStorage.saveChannels([upChannel]);
      await BiliFeedStorage.saveRules([
        BiliFeedRule(
          id: 'r_up1',
          keyword: 'UP甲',
          upMid: 100,
          currentPage: 55,
          order: 0,
        ),
        BiliFeedRule(
          id: 'r_up2',
          keyword: 'UP乙',
          upMid: 200,
          currentPage: 1,
          order: 1,
        ),
      ], channelId: upChannel.id);

      final requestedPages = <(int, int)>[];
      BiliUpSpaceService.debugSpaceArchiveFetcher = ({
        required int mid,
        required int pn,
        required int ps,
      }) async {
        requestedPages.add((mid, pn));
        if (mid == 100) {
          return Success(
            SearchArchiveReply(
              total: Int64(1100),
              archives: [
                _makeArc(
                  aid: 1001,
                  title: 'UP甲短片',
                  pubdate: 1750000300,
                  mid: 100,
                  authorName: 'UP甲',
                  duration: 300,
                ),
                _makeArc(
                  aid: 1002,
                  title: 'UP甲超长片被时长过滤',
                  pubdate: 1750000500,
                  mid: 100,
                  authorName: 'UP甲',
                  duration: 1200,
                ),
              ],
            ),
          );
        }
        return Success(
          SearchArchiveReply(
            total: Int64(2),
            archives: [
              _makeArc(
                aid: 2001,
                title: 'UP乙最新短片',
                pubdate: 1750000600,
                mid: 200,
                authorName: 'UP乙',
                duration: 240,
              ),
              _makeArc(
                aid: 2002,
                title: 'UP乙较早短片',
                pubdate: 1750000100,
                mid: 200,
                authorName: 'UP乙',
                duration: 400,
              ),
            ],
          ),
        );
      };

      final ctr = BiliFeedController(channelId: upChannel.id)
        ..debugShowToast = (_) {}
        ..onInit();
      await ctr.debugDiskHydrationFuture;
      // onInit 在缓存为空时已自动触发首屏 onLoadMore；等待调度器与节流间隔完成拉取
      for (int i = 0; i < 80 && (ctr.items.isEmpty || ctr.loadingRx.value); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }

      // UP甲从第 55 页续翻（不触发通用搜索 50 页归 1 限制）
      expect(requestedPages, contains((100, 55)));
      expect(requestedPages, contains((200, 1)));
      // 超长片(1002)被 0-10分钟 时长过滤；剩余 3 条按 pubdate 严格倒序排列
      expect(ctr.items.map((e) => e.aid), [2001, 1001, 2002]);
      expect(ctr.items.first.stat.like, 9000);
      ctr.onClose();
    });
  });

  group('UI 交互测试：新建 UP 主频道与搜索添加 UP 主', () {
    Future<void> flushHiveAndPump(WidgetTester tester) async {
      for (int i = 0; i < 5; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }
      await tester.pumpAndSettle();
    }

    testWidgets('频道管理页新建 UP 主频道自动进入 UP 主设置页，隐藏语法/排序/分区并支持搜索点选添加', (
      tester,
    ) async {
      await tester.runAsync(() async {
        await BiliFeedStorage.saveChannels([
          BiliFeedChannel(id: 'default', name: '选推', order: 0),
        ]);
      });

      BiliUpSpaceService.debugSearchUserFetcher = (kw) async => Success(
        SearchUserData(
          list: [
            SearchUserItemModel(
              mid: 946974,
              uname: '影视飓风',
              upic: '',
              fans: 10000000,
              videos: 954,
              usign: '无限进步',
            ),
          ],
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          builder: FlutterSmartDialog.init(),
          home: const BiliFeedChannelsPage(),
        ),
      );
      await tester.pumpAndSettle();

      // 1. 点击「新建选推」并切换到「UP主」分段创建频道
      await tester.tap(find.text('新建选推'));
      await tester.pumpAndSettle();
      expect(find.text('关键词'), findsOneWidget);
      expect(find.text('UP主'), findsOneWidget);

      await tester.tap(find.text('UP主'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '追更');
      await tester.tap(find.text('创建'));
      await flushHiveAndPump(tester);

      // 2. 自动进入「追更 - UP 主管理」，确认隐藏筛选语法与排序方式
      expect(find.text('追更 - UP 主管理'), findsOneWidget);
      expect(find.text('🗝️ 筛选语法过滤'), findsNothing);
      expect(find.text('排序方式'), findsNothing);
      expect(find.text('内容筛选'), findsOneWidget);
      expect(find.text('添加 UP 主'), findsOneWidget);

      // 3. 打开内容筛选弹窗，确认无「内容分区」
      await tester.tap(find.text('内容筛选'));
      await tester.pumpAndSettle();
      expect(find.text('发布时间'), findsOneWidget);
      expect(find.text('内容时长'), findsOneWidget);
      expect(find.text('内容分区'), findsNothing);
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();

      // 4. 点击「添加 UP 主」，搜索并点选添加「影视飓风」
      await tester.tap(find.text('添加 UP 主'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '影视飓风');
      await tester.tap(find.text('搜索'));
      await flushHiveAndPump(tester);

      expect(
        find.descendant(
          of: find.byType(ListTile),
          matching: find.text('影视飓风'),
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('添加'));
      await flushHiveAndPump(tester);
      expect(find.text('已添加'), findsOneWidget);

      // 关闭弹窗后列表展示已添加 UP 主并持久化 mid
      await tester.tap(find.byTooltip('关闭'));
      await tester.pumpAndSettle();
      expect(find.text('影视飓风'), findsOneWidget);
      expect(find.text('UID: 946974'), findsOneWidget);

      final channels = BiliFeedStorage.getChannels();
      final created = channels.firstWhere((c) => c.name == '追更');
      expect(created.isUpSpaceChannel, isTrue);
      final savedRules = BiliFeedStorage.getRules(channelId: created.id);
      expect(savedRules.length, 1);
      expect(savedRules.first.upMid, 946974);

      // 释放页面并推进动画/toast 计时器，让异步落盘与清理完整结束
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 3));
      await flushHiveAndPump(tester);
      await tester.runAsync(() async {
        await GStorage.setting.flush();
        await GStorage.localCache.flush();
      });
    });
  });
}
