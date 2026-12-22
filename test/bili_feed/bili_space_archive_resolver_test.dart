import 'dart:io';

import 'package:PiliPlus/bili_feed/core/bili_filter_engine.dart';
import 'package:PiliPlus/bili_feed/core/bili_quality_scoring.dart';
import 'package:PiliPlus/bili_feed/core/bili_space_archive_resolver.dart';
import 'package:PiliPlus/grpc/bilibili/app/archive/v1.pb.dart'
    as pb_archive;
import 'package:PiliPlus/grpc/bilibili/app/interfaces/v1.pb.dart'
    show Arc, SearchArchiveReply;
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/models/search/result.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:fixnum/fixnum.dart' show Int64;
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

SearchVideoItemModel _makeVideo({
  required int aid,
  required String bvid,
  required String title,
  required int mid,
  required String author,
  int pubdate = 1700000000,
}) {
  return SearchVideoItemModel.fromJson({
    'id': aid,
    'aid': aid,
    'bvid': bvid,
    'title': title,
    'description': '',
    'pic': '',
    'pubdate': pubdate,
    'senddate': pubdate,
    'duration': '5:00',
    'mid': mid,
    'author': author,
    'play': 10000,
    'danmaku': 100,
    'favorites': 300,
    'review': 50,
    'like': 600,
  });
}

Arc _makeGrpcArc({
  required int aid,
  required String title,
  required int mid,
  required String author,
  required int pubdate,
  int duration = 600,
  int view = 50000,
  int like = 5000,
  int fav = 3000,
  int danmaku = 400,
  int reply = 200,
}) {
  return Arc(
    archive: pb_archive.Arc(
      aid: Int64(aid),
      title: title,
      pic: 'https://example.com/cover.jpg',
      pubdate: Int64(pubdate),
      ctime: Int64(pubdate),
      duration: Int64(duration),
      typeName: '科学科普',
      author: pb_archive.Author(mid: Int64(mid), name: author),
      stat: pb_archive.Stat(
        view: view,
        like: like,
        fav: fav,
        danmaku: danmaku,
        reply: reply,
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('bili_space_archive_test_');
    Hive.init(tempDir.path);
    GStorage.setting = await Hive.openBox('setting');
    GStorage.localCache = await Hive.openBox('localCache');
  });

  setUp(() async {
    await GStorage.setting.clear();
    await GStorage.localCache.clear();
    BiliSpaceArchiveResolver.resetForTest();
  });

  tearDownAll(() async {
    await Hive.close();
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('BiliSpaceArchiveResolver.parseTarget 语法触发条件', () {
    test('支持 @"UP名"、@“UP名”、@纯数字UID 以及附带关键词与排除词', () {
      final t1 = BiliSpaceArchiveResolver.parseTarget('@"影视飓风"');
      expect(t1, isNotNull);
      expect(t1!.mid, isNull);
      expect(t1.exactAuthorName, '影视飓风');
      expect(t1.spaceKeyword, '');

      final t2 = BiliSpaceArchiveResolver.parseTarget('@“影视飓风” 相机 -广告');
      expect(t2, isNotNull);
      expect(t2!.exactAuthorName, '影视飓风');
      expect(t2.spaceKeyword, '相机');

      final t3 = BiliSpaceArchiveResolver.parseTarget('@946974');
      expect(t3, isNotNull);
      expect(t3!.mid, 946974);
      expect(t3.isUidTarget, isTrue);
      expect(t3.spaceKeyword, '');

      final t4 = BiliSpaceArchiveResolver.parseTarget('@"946974" 评测 -开箱');
      expect(t4, isNotNull);
      expect(t4!.mid, 946974);
      expect(t4.spaceKeyword, '评测');
    });

    test('模糊 @UP名、多 UP OR、同分支双 UP、仅排除条件不触发空间直连', () {
      expect(BiliSpaceArchiveResolver.parseTarget('@影视飓风'), isNull);
      expect(BiliSpaceArchiveResolver.parseTarget('@"A" | @"B"'), isNull);
      expect(BiliSpaceArchiveResolver.parseTarget('@"A" @"B"'), isNull);
      expect(BiliSpaceArchiveResolver.parseTarget('-@"广告号"'), isNull);
      expect(BiliSpaceArchiveResolver.parseTarget('TED 演讲'), isNull);
    });
  });

  group('BiliSpaceArchiveResolver.resolveMid 严格完全匹配与缓存', () {
    test('仅接受完全同名账号，重名取粉丝最高并缓存至 localCache', () async {
      int fetchCount = 0;
      BiliSpaceArchiveResolver.debugSearchUserFetcher = (kw) async {
        fetchCount++;
        return Success(
          SearchUserData(
            list: [
              SearchUserItemModel(mid: 111, uname: '影视飓风搬运号', fans: 9999999),
              SearchUserItemModel(mid: 222, uname: '影视飓风', fans: 1000),
              SearchUserItemModel(mid: 946974, uname: '影视飓风', fans: 8000000),
            ],
          ),
        );
      };

      final target = BiliSpaceArchiveResolver.parseTarget('@"影视飓风"')!;
      final mid1 = await BiliSpaceArchiveResolver.resolveMid(target);
      expect(mid1, 946974);
      expect(fetchCount, 1);

      // 二次查询命中内存缓存，0 次网络请求
      final mid2 = await BiliSpaceArchiveResolver.resolveMid(target);
      expect(mid2, 946974);
      expect(fetchCount, 1);
    });

    test('仅存在前缀相似高仿号时拒绝匹配并返回 null 触发降级', () async {
      int fetchCount = 0;
      BiliSpaceArchiveResolver.debugSearchUserFetcher = (kw) async {
        fetchCount++;
        return Success(
          SearchUserData(
            list: [
              SearchUserItemModel(mid: 333, uname: '某UP官方号', fans: 50000),
            ],
          ),
        );
      };

      final target = BiliSpaceArchiveResolver.parseTarget('@"某UP"')!;
      expect(await BiliSpaceArchiveResolver.resolveMid(target), isNull);
      // 负缓存生效，同会话不再重复打用户搜索接口
      expect(await BiliSpaceArchiveResolver.resolveMid(target), isNull);
      expect(fetchCount, 1);
    });
  });

  group('BiliFilterEngine @纯数字UID 过滤与 Arc 转换/时间截断', () {
    test('@纯数字UID 与 -@纯数字UID 按 owner.mid 精确过滤', () {
      final list = [
        _makeVideo(aid: 1, bvid: 'BV1AAA', title: '视频A', mid: 946974, author: '影视飓风'),
        _makeVideo(aid: 2, bvid: 'BV1BBB', title: '视频B', mid: 12345, author: '其他UP'),
      ];

      final kept = BiliFilterEngine.filterSearchVideos(list, keyword: '@946974');
      expect(kept.map((e) => e.bvid).toList(), ['BV1AAA']);

      final excluded = BiliFilterEngine.filterSearchVideos(
        list,
        keyword: '-@946974',
      );
      expect(excluded.map((e) => e.bvid).toList(), ['BV1BBB']);
    });

    test('fetchPage 完整转换 Arc stat 以支持品质评分，并在越过 pubBegin 时提前截断', () async {
      BiliSpaceArchiveResolver.debugSpaceArchiveFetcher = ({
        required int mid,
        required String keyword,
        required int pn,
        required int ps,
      }) async {
        return Success(
          SearchArchiveReply(
            total: Int64(100),
            archives: [
              _makeGrpcArc(
                aid: 10001,
                title: '最新视频',
                mid: mid,
                author: '测试UP',
                pubdate: 1700005000,
              ),
              _makeGrpcArc(
                aid: 10002,
                title: '区间内视频',
                mid: mid,
                author: '测试UP',
                pubdate: 1700002000,
              ),
              _makeGrpcArc(
                aid: 10003,
                title: '过旧视频',
                mid: mid,
                author: '测试UP',
                pubdate: 1699990000,
              ),
            ],
          ),
        );
      };

      final res = await BiliSpaceArchiveResolver.fetchPage(
        mid: 946974,
        keyword: '',
        pn: 1,
        pubBegin: 1700000000,
        pubEnd: 1700003000,
      );
      expect(res, isA<Success<SpaceArchivePageResult>>());
      final page = (res as Success<SpaceArchivePageResult>).response;
      expect(page.items.map((e) => e.title).toList(), ['区间内视频']);
      expect(page.reachedPubBeginBoundary, isTrue);

      // 验证转换后的 SearchVideoItemModel 具备完整 stat，品质评分引擎可正常打分
      final quality = evaluateVideoQuality(
        QualityVideoData.fromSearchItem(page.items.first),
      );
      expect(quality, isNotNull);
      expect(quality!.scoreDetail.score, greaterThan(0));
    });
  });
}
