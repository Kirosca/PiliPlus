import 'dart:io';

import 'package:PiliPlus/bili_feed/core/bili_filter_engine.dart';
import 'package:PiliPlus/bili_feed/core/bili_video_blacklist_service.dart';
import 'package:PiliPlus/models/search/result.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

SearchVideoItemModel _buildSearchItem({
  required String bvid,
  required String title,
  String author = '测试UP',
  int mid = 1001,
}) {
  return SearchVideoItemModel.fromJson({
    'bvid': bvid,
    'aid': bvid.hashCode.abs(),
    'title': title,
    'author': author,
    'mid': mid,
    'play': 10000,
    'like': 500,
    'favorites': 200,
    'video_review': 50,
    'review': 30,
    'duration': '5:00',
    'pubdate': 1700000000,
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('pili_video_blacklist_');
    Hive.init(tempDir.path);
    GStorage.setting = await Hive.openBox('setting');
    GStorage.localCache = await Hive.openBox('localCache');
  });

  tearDownAll(() async {
    await Hive.close();
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  setUp(() async {
    await GStorage.setting.clear();
    BiliVideoBlacklistService.resetForTest();
  });

  group('BiliVideoBlacklistService 持久化与增删查清', () {
    test('拉黑、大小写无关查询、重启恢复与解除拉黑', () async {
      expect(BiliVideoBlacklistService.count, 0);
      expect(BiliVideoBlacklistService.isBlacklisted('BV1xx411c7mD'), isFalse);

      final added = await BiliVideoBlacklistService.add(
        'BV1xx411c7mD',
        title: '低质标题党视频',
        author: '营销号',
      );
      expect(added, isTrue);
      expect(BiliVideoBlacklistService.count, 1);
      expect(BiliVideoBlacklistService.isBlacklisted('bv1xx411c7md'), isTrue);

      // 模拟重启重新从 Hive 加载
      BiliVideoBlacklistService.resetForTest();
      expect(BiliVideoBlacklistService.count, 1);
      expect(BiliVideoBlacklistService.isBlacklisted('BV1XX411C7MD'), isTrue);
      expect(BiliVideoBlacklistService.getAll().first.title, '低质标题党视频');

      // 解除拉黑
      final removed = await BiliVideoBlacklistService.remove('bv1xx411c7md');
      expect(removed, isTrue);
      expect(BiliVideoBlacklistService.count, 0);
      expect(BiliVideoBlacklistService.isBlacklisted('BV1xx411c7mD'), isFalse);
    });

    test('重复拉黑同一视频不重复计数并置顶，clear 清空全部', () async {
      await BiliVideoBlacklistService.add('BV1A', title: 'A');
      await BiliVideoBlacklistService.add('BV1B', title: 'B');
      final reAdded = await BiliVideoBlacklistService.add('bv1a', title: 'A新');
      expect(reAdded, isFalse);
      expect(BiliVideoBlacklistService.count, 2);
      expect(BiliVideoBlacklistService.getAll().first.title, 'A新');

      await BiliVideoBlacklistService.clear();
      expect(BiliVideoBlacklistService.count, 0);
    });
  });

  group('BiliFilterEngine 单视频黑名单一票否决', () {
    test('开启与关闭筛选语法时均能一票否决已拉黑视频', () async {
      await BiliVideoBlacklistService.add('BV1BLOCKED', title: '被拉黑');
      final items = [
        _buildSearchItem(bvid: 'BV1BLOCKED', title: 'Flutter 教程实战'),
        _buildSearchItem(bvid: 'BV1NORMAL', title: 'Flutter 教程入门'),
      ];

      final withSyntax = BiliFilterEngine.filterSearchVideos(
        items,
        keyword: 'Flutter',
        enableSyntax: true,
        titleMatchOnly: true,
      );
      expect(withSyntax.map((e) => e.bvid), ['BV1NORMAL']);

      final withoutSyntax = BiliFilterEngine.filterSearchVideos(
        items,
        keyword: 'Flutter',
        enableSyntax: false,
        titleMatchOnly: false,
      );
      expect(withoutSyntax.map((e) => e.bvid), ['BV1NORMAL']);
    });
  });
}
