import 'dart:async';
import 'dart:io';

import 'package:PiliPlus/bili_feed/core/bili_feed_cache_store.dart';
import 'package:PiliPlus/bili_feed/core/bili_feed_request_scheduler.dart';
import 'package:PiliPlus/bili_feed/core/bili_filter_engine.dart';
import 'package:PiliPlus/bili_feed/core/bili_up_space_service.dart';
import 'package:PiliPlus/bili_feed/core/bili_video_blacklist_service.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_channel.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_rule.dart';
import 'package:PiliPlus/bili_feed/page/bili_feed_channels_view.dart';
import 'package:PiliPlus/bili_feed/page/bili_feed_controller.dart';
import 'package:PiliPlus/bili_feed/page/bili_feed_setting_view.dart';
import 'package:PiliPlus/grpc/bilibili/app/archive/v1.pb.dart'
    as archive_pb
    show Arc, Author, Rights, Stat;
import 'package:PiliPlus/grpc/bilibili/app/interfaces/v1.pb.dart'
    show Arc, SearchArchiveReply;
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/models/common/search/video_search_type.dart';
import 'package:PiliPlus/models/search/result.dart';
import 'package:PiliPlus/pages/search_panel/video/widgets/video_search_filter_sheet.dart';
import 'package:PiliPlus/utils/id_utils.dart';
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
  int ugcPay = 0,
  int firstCid = 0,
  String tag = '',
  List<String> tags = const [],
  String redirectUrl = '',
  String uri = '',
  List<String> badges = const [],
}) {
  return Arc(
    isPugv: isPugv,
    uri: uri,
    badges: badges,
    archive: archive_pb.Arc(
      aid: Int64(aid),
      title: title,
      desc: 'desc_$aid',
      pic: '',
      pubdate: Int64(pubdate),
      ctime: Int64(pubdate),
      duration: Int64(duration),
      typeName: typeName,
      firstCid: Int64(firstCid),
      tag: tag,
      tags: tags,
      redirectUrl: redirectUrl,
      author: archive_pb.Author(mid: Int64(mid), name: authorName, face: ''),
      stat: archive_pb.Stat(
        aid: Int64(aid),
        view: view,
        danmaku: danmaku,
        reply: reply,
        fav: fav,
        like: like,
      ),
      rights: archive_pb.Rights(arcPay: arcPay, ugcPay: ugcPay),
    ),
  );
}

class _ThrowingMap extends Fake implements Map<String, dynamic> {
  @override
  dynamic operator [](Object? key) => throw StateError('simulated corrupt entry');
}

Future<void> _waitForControllerIdle(
  BiliFeedController ctr, {
  int maxSteps = 120,
}) async {
  for (
    int i = 0;
    i < maxSteps && (ctr.loadingRx.value || ctr.loadingState.value is Loading);
    i++
  ) {
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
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
      // UP 主频道无原生 5 档，旧版 halfHour 自动折算为本地最低时长 10 分钟
      expect(upChannel.resolvedDurationType, VideoDurationType.all);
      expect(upChannel.resolvedMinDurationMinutes, 10);
      expect(upChannel.configFingerprint, startsWith('type:upSpace|filter:'));

      final roundTrip = BiliFeedChannel.fromJson(upChannel.toJson());
      expect(roundTrip.isUpSpaceChannel, isTrue);
      expect(roundTrip.resolvedDurationType, VideoDurationType.all);
      expect(roundTrip.resolvedMinDurationMinutes, 10);
      expect(roundTrip.toJson().containsKey('durationTypeName'), isFalse);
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

      // 导入到 UP 主频道自动按 mid 去重、清理非法分区并将旧版 5 档折算为本地最低时长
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
      expect(imported.filter?.durationType, VideoDurationType.all);
      expect(imported.filter?.normalizedMinDurationMinutes, 10);
    });

    test('importAllChannelsData 具备写入原子性、防循环 ID 冲突并强校验 UP 主频道不变式', () async {
      final origCh = BiliFeedChannel(id: 'orig_ch', name: '原频道', order: 0);
      await BiliFeedStorage.saveChannels([origCh]);
      await BiliFeedStorage.saveRules([
        BiliFeedRule(id: 'orig_r1', keyword: '原始规则', order: 0),
      ], channelId: origCh.id);

      // 中途遇到损坏条目抛出异常时，不应对 Hive 产生任何部分脏写
      await expectLater(
        () => BiliFeedStorage.importAllChannelsData([
          {
            'channel': {'id': 'orig_ch', 'name': '篡改名'},
            'rules': [
              {'id': 'new_r1', 'keyword': '新规则'},
            ],
          },
          _ThrowingMap(),
        ]),
        throwsA(isA<StateError>()),
      );
      expect(BiliFeedStorage.getChannels().single.name, '原频道');
      expect(
        BiliFeedStorage.getRules(channelId: 'orig_ch').single.keyword,
        '原始规则',
      );

      // 紧密循环缺省/重复 ID 分配唯一 ID；UP 主频道自动去重 upMid、剔除非 UP 规则、清理非法分区与排序、补齐空白昵称
      final imported = await BiliFeedStorage.importAllChannelsData([
        {
          'channel': {
            'name': '追更A',
            'channelTypeName': 'upSpace',
            'zoneTypeName': 'tech',
            'sortOrderName': 'click',
            'order': 1.0,
          },
          'rules': [
            {'id': 'dup_r', 'keyword': '', 'upMid': '946974'},
            {'id': 'dup_r', 'keyword': '重复UP', 'upMid': 946974},
            {'id': 'dup_r', 'keyword': '非法无mid规则'},
            '裸字符串规则',
            {'keyword': '一数', 'upMid': 20165629, 'upFace': 'https://a.jpg'},
          ],
        },
        {
          'channel': {
            'name': '关键词B',
            'sortOrderName': 999,
          },
          'rules': [
            {'keyword': '规则1'},
            {'keyword': '规则2'},
          ],
        },
      ]);

      expect(imported.length, 2);
      expect(imported[0].id, isNot(imported[1].id));
      expect(imported[0].isUpSpaceChannel, isTrue);
      expect(imported[0].zoneTypeName, isNull);
      expect(imported[0].sortOrderName, isNull);
      expect(imported[0].toJson().containsKey('zoneTypeName'), isFalse);
      expect(imported[0].toJson().containsKey('sortOrderName'), isFalse);
      expect(imported[1].sortOrderName, isNull);

      final upRules = BiliFeedStorage.getRules(channelId: imported[0].id);
      expect(upRules.length, 2);
      expect(upRules[0].upMid, 946974);
      expect(upRules[0].keyword, 'UID:946974');
      expect(upRules[1].upMid, 20165629);
      expect(upRules[0].id, isNot(upRules[1].id));

      final kwRules = BiliFeedStorage.getRules(channelId: imported[1].id);
      expect(kwRules.length, 2);
      expect(kwRules[0].id, isNot(kwRules[1].id));
    });

    test('fromJson 紧密循环回退 ID 唯一且单频道 UP 导入兜底空白昵称与去重规则 ID', () async {
      final ids = {
        for (int i = 0; i < 10; i++)
          BiliFeedChannel.fromJson({'name': '频道$i'}).id,
      };
      expect(ids.length, 10);

      final upCh = BiliFeedChannel(
        id: 'up_blank_test',
        name: '追更',
        channelTypeName: BiliFeedChannelType.upSpace.name,
      );
      await BiliFeedStorage.saveChannels([upCh]);
      final res = await BiliFeedStorage.importSingleChannelData({
        'channelTypeName': 'upSpace',
        'rules': [
          {'id': 'same', 'keyword': '   ', 'upMid': 1001},
          {'id': 'same', 'keyword': '正常UP', 'upMid': 1002},
        ],
      }, channelId: upCh.id);
      expect(res.rules.length, 2);
      expect(res.rules[0].keyword, 'UID:1001');
      expect(res.rules[0].id, isNot(res.rules[1].id));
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

      // 单条置顶旧视频不应误判为越界（避免提前停止翻页）
      final singlePinned = BiliUpSpaceService.filterByPubTime(
        [pinned],
        pubBegin: 1700000000,
      );
      expect(singlePinned.filtered, isEmpty);
      expect(singlePinned.reachedPubBeginBoundary, isFalse);

      // pubEnd 上界与 pubdate <= 0 边界校验
      final zeroDate = BiliUpSpaceService.arcToSearchVideoItem(
        _makeArc(
          aid: 4,
          title: '无发布时间',
          pubdate: 0,
          mid: 946974,
          authorName: '影视飓风',
        ),
      );
      final withEnd = BiliUpSpaceService.filterByPubTime(
        [newer, old, zeroDate],
        pubBegin: 1620000000,
        pubEnd: 1700000000,
      );
      expect(withEnd.filtered.map((e) => e.aid), [3, 4]);
      expect(withEnd.reachedPubBeginBoundary, isFalse);

      // 末条 pubdate == 0 但前一条非置顶视频已早于 pubBegin：应正确识别越界
      final trailingZeroBeyond = BiliUpSpaceService.filterByPubTime(
        [newer, old, zeroDate],
        pubBegin: 1700000000,
      );
      expect(trailingZeroBeyond.reachedPubBeginBoundary, isTrue);

      // 第 2 页起不存在置顶视频，即使本页仅 1 条旧视频也应正确识别越界
      final singleOldPage2 = BiliUpSpaceService.filterByPubTime(
        [old],
        pubBegin: 1700000000,
        isFirstPage: false,
      );
      expect(singleOldPage2.reachedPubBeginBoundary, isTrue);

      expect(
        BiliUpSpaceService.filterByPubTime(
          const [],
          pubBegin: 1700000000,
        ).reachedPubBeginBoundary,
        isFalse,
      );
    });

    test('formatErrorMessage / fetchSpacePage / searchUsers 保留错误码、解码 HTML 实体并兜底空文案', () async {
      expect(
        BiliUpSpaceService.formatErrorMessage(
          null,
          code: -352,
          fallback: '空间投稿请求失败',
        ),
        '空间投稿请求失败 (-352)',
      );
      expect(
        BiliUpSpaceService.formatErrorMessage(
          '   ',
          code: -412,
          fallback: '空间投稿请求失败',
        ),
        '空间投稿请求失败 (-412)',
      );
      expect(
        BiliUpSpaceService.formatErrorMessage(
          '触发限流',
          code: -509,
          fallback: '空间投稿请求失败',
        ),
        '触发限流 (-509)',
      );

      BiliUpSpaceService.debugSpaceArchiveFetcher = ({
        required int mid,
        required int pn,
        required int ps,
      }) async => const Error(null, code: -352);
      final spaceErr = await BiliUpSpaceService.fetchSpacePage(mid: 1, pn: 1);
      expect(spaceErr, isA<Error>());
      final errObj = spaceErr as Error;
      expect(errObj.code, -352);
      expect(errObj.errMsg, contains('-352'));

      BiliUpSpaceService.debugSearchUserFetcher = (kw) async => Success(
        SearchUserData(
          list: [
            SearchUserItemModel(
              mid: 42,
              uname: '<em>Tom &amp; Jerry&#39;s &#x27;Lab&#x27;</em>',
              upic: 'http://i0.hdslb.com/a.jpg',
              fans: 500,
              videos: 12,
              usign: '<b>Code &amp; Design&#39;s &#x27;Art&#x27;</b>',
            ),
          ],
        ),
      );
      final userRes = await BiliUpSpaceService.searchUsers('Tom');
      final candidate =
          (userRes as Success<List<BiliUpSearchCandidate>>).response.single;
      expect(candidate.name, "Tom & Jerry's 'Lab'");
      expect(candidate.sign, "Code & Design's 'Art'");
      expect(candidate.face, 'https://i0.hdslb.com/a.jpg');

      BiliUpSpaceService.debugSearchUserFetcher = (kw) async =>
          const Error('', code: -412);
      final searchErr = await BiliUpSpaceService.searchUsers('Tom');
      expect(searchErr, isA<Error>());
      expect((searchErr as Error).code, -412);
      expect(searchErr.errMsg, contains('-412'));
    });

    test('arcToSearchVideoItem 完整映射 aid<=0、firstCid、tag/tags、uri/redirectUrl 与充电识别', () {
      final zeroAid = BiliUpSpaceService.arcToSearchVideoItem(
        _makeArc(
          aid: 0,
          title: '无效AID',
          pubdate: 1750000000,
          mid: 1,
          authorName: 'UP',
        ),
      );
      expect(zeroAid.bvid, '');

      final rich = BiliUpSpaceService.arcToSearchVideoItem(
        _makeArc(
          aid: 123456,
          title: '完整字段视频',
          pubdate: 1750000000,
          mid: 100,
          authorName: 'UP甲',
          firstCid: 998877,
          tag: '',
          tags: const ['科技', '评测'],
          uri: 'bilibili://video/123456',
          redirectUrl: 'https://www.bilibili.com/bangumi/play/ep1',
          ugcPay: 1,
        ),
      );
      expect(rich.bvid, IdUtils.av2bv(123456));
      expect(rich.cid, 998877);
      expect(rich.tag, '科技,评测');
      expect(rich.arcurl, 'bilibili://video/123456');
      expect(rich.redirectUrl, 'https://www.bilibili.com/bangumi/play/ep1');
      expect(rich.isCharging, isTrue);
      expect(BiliFilterEngine.isChargingVideo(rich), isTrue);

      final badgeCharging = BiliUpSpaceService.arcToSearchVideoItem(
        _makeArc(
          aid: 123457,
          title: '徽标充电视频',
          pubdate: 1750000000,
          mid: 100,
          authorName: 'UP甲',
          tag: '数码',
          redirectUrl: 'https://www.bilibili.com/bangumi/play/ep2',
          badges: const ['充电专属'],
        ),
      );
      expect(badgeCharging.tag, '数码');
      expect(
        badgeCharging.arcurl,
        'https://www.bilibili.com/bangumi/play/ep2',
      );
      expect(badgeCharging.isCharging, isTrue);
      expect(BiliFilterEngine.isChargingVideo(badgeCharging), isTrue);

      // gRPC 纯文本标题包含尖括号或 HTML 实体字符串时应原样保留，不被 Em.regTitle 误改
      final plainTitleItem = BiliUpSpaceService.arcToSearchVideoItem(
        _makeArc(
          aid: 123458,
          title: 'C++ <vector>A &amp; B</vector> 教程',
          pubdate: 1750000000,
          mid: 100,
          authorName: 'UP甲',
        ),
      );
      expect(plainTitleItem.title, 'C++ <vector>A &amp; B</vector> 教程');
      expect(
        plainTitleItem.titleList?.map((e) => e.text).join(),
        'C++ <vector>A &amp; B</vector> 教程',
      );
    });
  });

  group('BiliFeedController UP 主频道端到端拉取与混排', () {
    test('多 UP 均分配额且批内按发布时间倒序排列，并支持突破 50 页上限且保留全量供本地时长即时过滤', () async {
      final upChannel = BiliFeedChannel(
        id: 'up_ch',
        name: '追更',
        channelTypeName: BiliFeedChannelType.upSpace.name,
        minDurationMinutes: 10,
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
      // 全量 4 条按 pubdate 严格倒序入库，供展示层按 minDurationMinutes=10 零请求即时过滤
      expect(ctr.items.map((e) => e.aid), [2001, 1002, 1001, 2002]);
      expect(ctr.minDurationMinutes.value, 10);
      expect(ctr.items.first.stat.like, 9000);
      ctr.onClose();
    });

    test('首屏 gRPC 报错暴露 Error(errMsg) 而非吞成空 Success，且保留风控码', () async {
      final upChannel = BiliFeedChannel(
        id: 'up_err',
        name: '报错测试',
        channelTypeName: BiliFeedChannelType.upSpace.name,
      );
      await BiliFeedStorage.saveChannels([upChannel]);
      await BiliFeedStorage.saveRules([
        BiliFeedRule(id: 'r_err', keyword: 'UP甲', upMid: 100, order: 0),
      ], channelId: upChannel.id);

      BiliUpSpaceService.debugSpaceArchiveFetcher = ({
        required int mid,
        required int pn,
        required int ps,
      }) async => const Error(null, code: -352);

      final ctr = BiliFeedController(channelId: upChannel.id)
        ..debugShowToast = (_) {}
        ..onInit();
      await ctr.debugDiskHydrationFuture;
      await _waitForControllerIdle(ctr);

      expect(ctr.loadingState.value, isA<Error>());
      expect((ctr.loadingState.value as Error).errMsg, contains('-352'));
      ctr.onClose();
    });

    test('客户端发布时间筛选支持首屏跨多轮深扫，且 rawCount==0 不递增 currentPage', () async {
      final cutoffDay = DateTime(2025, 6, 10);
      final cutoffEndSec =
          DateTime(2025, 6, 10, 23, 59, 59).millisecondsSinceEpoch ~/ 1000;
      final upChannel = BiliFeedChannel(
        id: 'up_deep_scan',
        name: '深扫',
        channelTypeName: BiliFeedChannelType.upSpace.name,
        customPubEndMs: cutoffDay.millisecondsSinceEpoch,
      );
      await BiliFeedStorage.saveChannels([upChannel]);
      await BiliFeedStorage.saveRules([
        BiliFeedRule(id: 'r_scan', keyword: 'UP长片', upMid: 300, order: 0),
      ], channelId: upChannel.id);

      final seenPages = <int>[];
      BiliUpSpaceService.debugSpaceArchiveFetcher = ({
        required int mid,
        required int pn,
        required int ps,
      }) async {
        seenPages.add(pn);
        if (pn <= 4) {
          return Success(
            SearchArchiveReply(
              total: Int64(200),
              archives: [
                _makeArc(
                  aid: 3000 + pn,
                  title: '晚于截止日$pn',
                  pubdate: cutoffEndSec + 10000 - pn * 100,
                  mid: 300,
                  authorName: 'UP长片',
                  duration: 300,
                ),
              ],
            ),
          );
        }
        if (pn == 5) {
          return Success(
            SearchArchiveReply(
              total: Int64(200),
              archives: [
                _makeArc(
                  aid: 3999,
                  title: '命中截止日内精品课',
                  pubdate: cutoffEndSec - 3600,
                  mid: 300,
                  authorName: 'UP长片',
                  duration: 4200,
                ),
              ],
            ),
          );
        }
        return Success(SearchArchiveReply(total: Int64(200), archives: []));
      };

      final ctr = BiliFeedController(channelId: upChannel.id)
        ..debugShowToast = (_) {}
        ..onInit();
      await ctr.debugDiskHydrationFuture;
      await _waitForControllerIdle(ctr);

      expect(seenPages, containsAll(<int>[1, 2, 3, 4, 5]));
      expect(ctr.items.map((e) => e.aid), [3999]);

      // 继续触底遇到 rawCount == 0 时，应结束翻页且不再递增 currentPage
      final pageBeforeEmpty =
          BiliFeedStorage.getRules(channelId: upChannel.id).single.currentPage;
      await ctr.onLoadMore();
      expect(ctr.hasMore.value, isFalse);
      final pageAfterEmpty =
          BiliFeedStorage.getRules(channelId: upChannel.id).single.currentPage;
      expect(pageAfterEmpty, pageBeforeEmpty);
      ctr.onClose();
    });

    test('Step 5b 多 UP 补位 Round-Robin 均摊，同时过滤黑名单、充电与课堂视频', () async {
      final upChannel = BiliFeedChannel(
        id: 'up_fair',
        name: '均摊',
        channelTypeName: BiliFeedChannelType.upSpace.name,
      );
      await BiliFeedStorage.saveChannels([upChannel]);
      await BiliFeedStorage.saveRules([
        BiliFeedRule(id: 'r1', keyword: 'UP空', upMid: 101, order: 0),
        BiliFeedRule(id: 'r2', keyword: 'UP二', upMid: 102, order: 1),
        BiliFeedRule(id: 'r3', keyword: 'UP三', upMid: 103, order: 2),
      ], channelId: upChannel.id);

      // 将 UP二 第 1 条视频加入单视频黑名单
      await BiliVideoBlacklistService.add(IdUtils.av2bv(20001));

      BiliUpSpaceService.debugSpaceArchiveFetcher = ({
        required int mid,
        required int pn,
        required int ps,
      }) async {
        if (mid == 101) {
          return Success(SearchArchiveReply(total: Int64(0), archives: []));
        }
        final baseAid = mid == 102 ? 20000 : 30000;
        final author = mid == 102 ? 'UP二' : 'UP三';
        if (pn == 1) {
          return Success(
            SearchArchiveReply(
              total: Int64(40),
              archives: [
                if (mid == 102) ...[
                  // 黑名单视频
                  _makeArc(
                    aid: 20001,
                    title: '被拉黑视频',
                    pubdate: 1750009999,
                    mid: 102,
                    authorName: author,
                  ),
                  // 充电视频（ugcPay）
                  _makeArc(
                    aid: 20002,
                    title: '付费充电视频',
                    pubdate: 1750009998,
                    mid: 102,
                    authorName: author,
                    ugcPay: 1,
                  ),
                  // 充电视频（badges）
                  _makeArc(
                    aid: 20003,
                    title: '徽标充电视频',
                    pubdate: 1750009997,
                    mid: 102,
                    authorName: author,
                    badges: const ['充电专属'],
                  ),
                  // 课堂视频
                  _makeArc(
                    aid: 20004,
                    title: '付费课堂',
                    pubdate: 1750009996,
                    mid: 102,
                    authorName: author,
                    isPugv: true,
                  ),
                ],
                for (int i = 0; i < 6; i++)
                  _makeArc(
                    aid: baseAid + 10 + i,
                    title: '${author}_p1_$i',
                    pubdate: 1750005000 - i * 10 - (mid == 103 ? 5 : 0),
                    mid: mid,
                    authorName: author,
                  ),
              ],
            ),
          );
        }
        return Success(
          SearchArchiveReply(
            total: Int64(40),
            archives: [
              for (int i = 0; i < 6; i++)
                _makeArc(
                  aid: baseAid + 100 + i,
                  title: '${author}_p2_$i',
                  pubdate: 1750001000 - i * 10 - (mid == 103 ? 5 : 0),
                  mid: mid,
                  authorName: author,
                ),
            ],
          ),
        );
      };

      final ctr = BiliFeedController(channelId: upChannel.id)
        ..debugShowToast = (_) {}
        ..onInit();
      await ctr.debugDiskHydrationFuture;
      await _waitForControllerIdle(ctr);

      // 总计 15 条，且剔除了黑名单/充电/课堂视频
      expect(ctr.items.length, 15);
      final aids = ctr.items.map((e) => e.aid).toSet();
      expect(aids, isNot(contains(20001)));
      expect(aids, isNot(contains(20002)));
      expect(aids, isNot(contains(20003)));
      expect(aids, isNot(contains(20004)));

      // Step 5b 轮转均摊：UP二 与 UP三 均获得 7~8 条，不存在单个 UP 垄断剩余名额
      final up2Count = ctr.items.where((e) => e.owner.mid == 102).length;
      final up3Count = ctr.items.where((e) => e.owner.mid == 103).length;
      expect(up2Count, inInclusiveRange(7, 8));
      expect(up3Count, inInclusiveRange(7, 8));
      expect(up2Count + up3Count, 15);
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

      // 2. 自动进入「追更 - UP主管理」，确认隐藏筛选语法与排序方式
      expect(find.text('追更 - UP主管理'), findsOneWidget);
      expect(find.text('🗝️ 筛选语法过滤'), findsNothing);
      expect(find.text('排序方式'), findsNothing);
      expect(find.text('内容筛选'), findsOneWidget);
      expect(find.text('添加UP主'), findsOneWidget);

      // 3. 打开内容筛选弹窗，确认无「内容分区」
      await tester.tap(find.text('内容筛选'));
      await tester.pumpAndSettle();
      expect(find.text('发布时间'), findsOneWidget);
      expect(find.text('内容时长'), findsOneWidget);
      expect(find.text('内容分区'), findsNothing);
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();

      // 4. 点击「添加UP主」，搜索并点选添加「影视飓风」
      await tester.tap(find.text('添加UP主'));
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

    testWidgets('UP 主设置页筛选副标题省略分区、增量开关不置位 needReload，且窄屏键盘弹窗无溢出并支持空提交取消在途搜索', (
      tester,
    ) async {
      final upCh = BiliFeedChannel(
        id: 'up_ui_reg',
        name: '追更',
        channelTypeName: BiliFeedChannelType.upSpace.name,
      );
      await tester.runAsync(() async {
        await BiliFeedStorage.saveChannels([upCh]);
        await BiliFeedStorage.saveRules([
          BiliFeedRule(
            id: 'up_r1',
            keyword: '已有UP',
            upMid: 946974,
            enabled: true,
            order: 0,
          ),
        ], channelId: upCh.id);
      });

      // 在 runAsync 中注册并完成控制器异步水合，避免真实磁盘 I/O 卡住 fakeAsync
      late BiliFeedController ctr;
      await tester.runAsync(() async {
        ctr = BiliFeedController(channelId: upCh.id)
          ..debugShowToast = (_) {}
          ..debugFetchBatch =
              ({
                required requestType,
                required epoch,
                required isCancelled,
              }) async => const [];
        Get.put<BiliFeedController>(ctr, tag: 'curated_${upCh.id}');
        await ctr.debugDiskHydrationFuture;
        await _waitForControllerIdle(ctr);
      });
      expect(ctr.needReload, isFalse);

      // 校验纯函数副标题同样省略分区
      expect(
        VideoSearchFilterSelection.empty.summaryText(includeZone: false),
        '不限 · 全部时长',
      );
      expect(
        VideoSearchFilterSelection.empty.summaryText(includeZone: true),
        '不限 · 全部时长 · 全部',
      );

      final pendingSearch = Completer<LoadingState<SearchUserData>>();
      BiliUpSpaceService.debugSearchUserFetcher = (kw) => pendingSearch.future;

      final overflowErrors = <FlutterErrorDetails>[];
      final oldOnError = FlutterError.onError;
      FlutterError.onError = overflowErrors.add;
      addTearDown(() {
        FlutterError.onError = oldOnError;
      });

      await tester.binding.setSurfaceSize(const Size(360, 600));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) {
            final smart = FlutterSmartDialog.init()(context, child);
            return MediaQuery(
              data: MediaQuery.of(context).copyWith(
                viewInsets: const EdgeInsets.only(bottom: 320),
              ),
              child: smart,
            );
          },
          home: BiliFeedSettingPage(
            channelId: upCh.id,
            channelName: upCh.name,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. UP 主频道「内容筛选」副标题省略分区段
      expect(find.text('不限 · 全部时长'), findsOneWidget);
      expect(find.text('不限 · 全部时长 · 全部'), findsNothing);

      // 2. 增量开关 UP 主不提前置位 controller.needReload
      await tester.tap(find.byType(Switch).last);
      await flushHiveAndPump(tester);
      expect(ctr.needReload, isFalse);

      // 3. 360x600 + 320dp 键盘下打开「添加UP主」弹窗不发生 RenderFlex overflow
      await tester.tap(find.text('添加UP主'));
      await tester.pumpAndSettle();
      expect(find.text('添加UP主'), findsWidgets);

      // 4. 发起在途搜索后，空提交（TextInputAction.search）应递增 seq 取消在途响应
      await tester.enterText(find.byType(TextField), '影视飓风');
      await tester.tap(find.text('搜索'));
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      await tester.enterText(find.byType(TextField), '   ');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsNothing);

      // 在途请求迟到返回时，不应渲染过期的搜索结果
      pendingSearch.complete(
        Success(
          SearchUserData(
            list: [
              SearchUserItemModel(
                mid: 777,
                uname: '迟到结果UP',
                upic: '',
                fans: 100,
                videos: 5,
              ),
            ],
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('迟到结果UP'), findsNothing);
      expect(overflowErrors, isEmpty);

      // 关闭弹窗并移除已注册控制器，再释放页面，避免 dispose 触发 fakeAsync 下的真实磁盘写盘
      await tester.tap(find.byTooltip('关闭'));
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        Get.delete<BiliFeedController>(
          tag: 'curated_${upCh.id}',
          force: true,
        );
      });
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 3));
      await flushHiveAndPump(tester);
      await tester.runAsync(() async {
        await GStorage.setting.flush();
        await GStorage.localCache.flush();
      });
    });

    testWidgets('点击外部遮罩可关闭选推内容筛选弹窗并返回 null，不保存草稿更改', (
      tester,
    ) async {
      VideoSearchFilterSelection? sheetResult = const VideoSearchFilterSelection(
        durationType: VideoDurationType.hour,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () async {
                    sheetResult = await showBiliFeedSearchFilterSheet(
                      context,
                      initialSelection: VideoSearchFilterSelection.empty,
                      showZoneFilter: false,
                    );
                  },
                  child: const Text('打开筛选'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('打开筛选'));
      await tester.pumpAndSettle();
      expect(find.text('内容筛选'), findsOneWidget);
      expect(find.text('内容分区'), findsNothing);

      // 修改草稿选项后点击顶部外部遮罩，应直接关闭且返回 null
      await tester.tap(find.text('0-10分钟'));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      expect(find.text('内容筛选'), findsNothing);
      expect(sheetResult, isNull);
    });

    test('单频道打包导出与追加导入（兼容关键词/UP主/规则页格式，不覆盖现有频道并拦截多频道数组）', () async {
      final baseCh = BiliFeedChannel(
        id: 'default',
        name: '原有',
        order: 0,
      );
      final upCh = BiliFeedChannel(
        id: 'up_src',
        name: '科技UP',
        order: 1,
        onlyCuratedQuality: true,
        minDurationMinutes: 15,
        channelTypeName: BiliFeedChannelType.upSpace.name,
      );
      await BiliFeedStorage.saveChannels([baseCh, upCh]);
      await BiliFeedStorage.saveRules([
        BiliFeedRule(
          id: 'up_r1',
          keyword: '影视飓风',
          upMid: 946974,
          upFace: 'https://i0.hdslb.com/a.jpg',
          currentPage: 5,
        ),
      ], channelId: upCh.id);

      // 1. 导出单个 UP 主频道包并追加导入为新频道
      final exportedPkg = BiliFeedStorage.exportSingleChannelPackage(upCh.id);
      final importedUp = await BiliFeedStorage.importSingleChannelAsNew(
        exportedPkg,
      );
      expect(importedUp.id, isNot(upCh.id));
      expect(importedUp.name, '科技UP');
      expect(importedUp.isUpSpaceChannel, isTrue);
      expect(importedUp.curatedOnlyEnabled, isTrue);
      expect(importedUp.resolvedDurationType, VideoDurationType.all);
      expect(importedUp.resolvedMinDurationMinutes, 15);
      final importedUpRules = BiliFeedStorage.getRules(channelId: importedUp.id);
      expect(importedUpRules.length, 1);
      expect(importedUpRules.first.upMid, 946974);
      expect(importedUpRules.first.currentPage, 1);

      // 原有频道完好无损，列表总数从 2 变为 3
      expect(BiliFeedStorage.getChannels().length, 3);

      // 2. 兼容规则管理页 exportSingleChannelData 导出的关键词规则包
      final kwCh = BiliFeedChannel(
        id: 'kw_src',
        name: '深度',
        useFilterSyntax: false,
        onlyCuratedQuality: true,
        sortOrderName: ArchiveFilterType.click.name,
        zoneTypeName: VideoZoneType.knowledge.name,
      );
      final ruleExport = BiliFeedStorage.exportSingleChannelData(
        channelId: kwCh.id,
        channel: kwCh,
        rules: [
          BiliFeedRule(id: 'kr1', keyword: '科普 原理'),
        ],
      );
      final importedKw = await BiliFeedStorage.importSingleChannelAsNew(
        ruleExport,
      );
      expect(importedKw.name, '深度');
      expect(importedKw.isUpSpaceChannel, isFalse);
      expect(importedKw.filterSyntaxEnabled, isFalse);
      expect(importedKw.curatedOnlyEnabled, isTrue);
      expect(importedKw.resolvedSortOrder, ArchiveFilterType.click);
      expect(importedKw.resolvedZoneType, VideoZoneType.knowledge);
      expect(
        BiliFeedStorage.getRules(channelId: importedKw.id).first.keyword,
        '科普 原理',
      );
      expect(BiliFeedStorage.getChannels().length, 4);

      // 3. 多频道数组应被拦截并提示改用「导入全部频道」
      final allExport = BiliFeedStorage.exportAllChannelsData();
      expect(
        () => BiliFeedStorage.importSingleChannelAsNew(allExport),
        throwsA(contains('导入全部频道')),
      );
    });

    testWidgets('选推频道管理：更多操作中「导出频道」位于「重命名」上方，且导入导出弹窗包含「导入单个频道」', (
      tester,
    ) async {
      await tester.runAsync(() async {
        await BiliFeedStorage.saveChannels([
          BiliFeedChannel(id: 'default', name: '选推', order: 0),
        ]);
      });

      await tester.pumpWidget(
        MaterialApp(
          builder: FlutterSmartDialog.init(),
          home: const BiliFeedChannelsPage(),
        ),
      );
      await tester.pumpAndSettle();

      // 1. 打开频道卡片「更多操作」，校验「导出频道」存在且位于「重命名」上方
      await tester.tap(find.byTooltip('更多操作').first);
      await tester.pumpAndSettle();
      final exportFinder = find.text('导出频道');
      final renameFinder = find.text('重命名');
      expect(exportFinder, findsOneWidget);
      expect(renameFinder, findsOneWidget);
      expect(
        tester.getTopLeft(exportFinder).dy,
        lessThan(tester.getTopLeft(renameFinder).dy),
      );

      // 点击「导出频道」应弹出单频道导出选项弹窗
      await tester.tap(exportFinder);
      await tester.pumpAndSettle();
      expect(find.text('导出频道「选推」'), findsOneWidget);
      expect(find.text('导出至剪贴板'), findsOneWidget);
      expect(find.text('导出文件至本地'), findsOneWidget);

      // 关闭单频道导出弹窗
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      // 2. 打开右上角「更多」菜单中的「导入/导出频道文件」弹窗，校验包含「导入单个频道」选项且位于上方
      await tester.tap(find.byTooltip('更多'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('导入/导出频道文件'));
      await tester.pumpAndSettle();
      expect(find.text('导入/导出选推频道'), findsOneWidget);
      final importSingleClip = find.text('从剪贴板导入单个频道');
      final importAllClip = find.text('从剪贴板导入全部频道');
      expect(importSingleClip, findsOneWidget);
      expect(find.text('从本地文件导入单个频道'), findsOneWidget);
      expect(importAllClip, findsOneWidget);
      expect(find.text('从本地文件导入全部频道'), findsOneWidget);
      expect(
        tester.getTopLeft(importSingleClip).dy,
        lessThan(tester.getTopLeft(importAllClip).dy),
      );
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      // 3. 打开预设频道模板库，校验状态徽章「已添加」与动词按钮「再添加」及二次确认
      await tester.tap(find.byTooltip('预设频道模板库'));
      await tester.pumpAndSettle();
      expect(find.text('预设频道模板库'), findsOneWidget);
      expect(find.text('已添加'), findsNothing);
      await tester.tap(find.text('添加').first);
      await flushHiveAndPump(tester);

      expect(find.text('已添加'), findsOneWidget);
      expect(find.text('再添加'), findsOneWidget);
      expect(BiliFeedStorage.getChannels().length, 2);

      // 点「再添加」弹出确认框：点「取消」不新增，点「再添加」确认才新增
      await tester.tap(find.text('再添加'));
      await tester.pumpAndSettle();
      expect(find.text('重复添加模板'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(BiliFeedStorage.getChannels().length, 2);

      await tester.tap(find.text('再添加'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('再添加'),
        ),
      );
      await flushHiveAndPump(tester);
      expect(BiliFeedStorage.getChannels().length, 3);

      // 清理 toast 计时器与页面
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 3));
      await flushHiveAndPump(tester);
    });
  });
}
