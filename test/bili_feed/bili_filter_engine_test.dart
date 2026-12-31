import 'dart:io';

import 'package:PiliPlus/bili_feed/core/bili_filter_engine.dart';
import 'package:PiliPlus/models/search/result.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

SearchVideoItemModel _makeVideo({
  required String bvid,
  required String title,
  String author = '测试UP',
  String tag = '',
  int mid = 1001,
}) {
  return SearchVideoItemModel.fromJson({
    'bvid': bvid,
    'aid': bvid.hashCode.abs(),
    'title': title,
    'author': author,
    'mid': mid,
    'tag': tag,
    'duration': '5:00',
    'play': 1000,
    'video_review': 10,
    'pubdate': 1700000000,
  });
}

void main() {
  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('piliplus-filter-engine-');
    Hive.init(tempDir.path);
    GStorage.regAdapter();
    GStorage.setting = await Hive.openBox('setting');
    GStorage.localCache = await Hive.openBox('localCache');
    GStorage.userInfo = await Hive.openBox('userInfo');
  });

  tearDownAll(() async {
    try {
      await Hive.close().timeout(const Duration(seconds: 2));
    } catch (_) {}
    try {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    } catch (_) {}
  });

  group('BiliFilterEngine.splitByTopLevelPipe', () {
    test('常规顶层管道符切分多个 OR 分支', () {
      expect(
        BiliFilterEngine.splitByTopLevelPipe('A B | C | D'),
        ['A B', 'C', 'D'],
      );
    });

    test('双引号与单引号内部的管道符不被误切', () {
      expect(
        BiliFilterEngine.splitByTopLevelPipe('"a|b" | c'),
        ['"a|b"', 'c'],
      );
      expect(
        BiliFilterEngine.splitByTopLevelPipe("'x|y|z' | foo bar"),
        ["'x|y|z'", 'foo bar'],
      );
      expect(
        BiliFilterEngine.splitByTopLevelPipe('前缀 "a|b" | "c|d" 后缀'),
        ['前缀 "a|b"', '"c|d" 后缀'],
      );
    });

    test('英文单词内部撇号不劫持顶层管道符切分', () {
      expect(
        BiliFilterEngine.splitByTopLevelPipe("Assassin's Creed | Elden Ring"),
        ["Assassin's Creed", 'Elden Ring'],
      );
      expect(
        BiliFilterEngine.splitByTopLevelPipe("Let's Play | Don't Starve"),
        ["Let's Play", "Don't Starve"],
      );
    });
  });

  group('BiliFilterEngine 引号、撇号与多词标签解析', () {
    test('已闭合引号内包含 - / # / @ 时不被未闭合容错误拆', () {
      final qHash = BiliFilterEngine.parseSearchQuery('"Minecraft #1"');
      expect(qHash.exclusions, isEmpty);
      expect(qHash.branches.length, 1);
      expect(qHash.branches.first.length, 1);
      expect(qHash.branches.first.first.target, FilterTarget.title);
      expect(qHash.branches.first.first.isExact, isTrue);
      expect(qHash.branches.first.first.val, 'minecraft #1');

      final qDash = BiliFilterEngine.parseSearchQuery('"2025 -2026"');
      expect(qDash.exclusions, isEmpty);
      expect(qDash.branches.length, 1);
      expect(qDash.branches.first.length, 1);
      expect(qDash.branches.first.first.val, '2025 -2026');

      final qAuthor = BiliFilterEngine.parseSearchQuery('@"小王 @工作室"');
      expect(qAuthor.exclusions, isEmpty);
      expect(qAuthor.branches.single.single.target, FilterTarget.author);
      expect(qAuthor.branches.single.single.isExact, isTrue);
      expect(qAuthor.branches.single.single.val, '小王 @工作室');

      // 真正未闭合的引号仍触发容错截断
      final qUnclosed = BiliFilterEngine.parseSearchQuery('-"ai 绘图 #tag');
      expect(qUnclosed.exclusions.length, 1);
      expect(qUnclosed.exclusions.first.val, 'ai 绘图');
      expect(qUnclosed.branches.single.single.target, FilterTarget.tag);
      expect(qUnclosed.branches.single.single.val, 'tag');
    });

    test('英文撇号在裸词与双引号内均可正常解析与匹配', () {
      expect(
        BiliFilterEngine.cleanKeyword("Assassin's Creed | Elden Ring"),
        "assassin's creed elden ring",
      );

      final videos = [
        _makeVideo(bvid: 'BV1', title: "Assassin's Creed Mirage 评测"),
        _makeVideo(bvid: 'BV2', title: 'Elden Ring DLC 全流程'),
        _makeVideo(bvid: 'BV3', title: "Minecraft Let's Play Episode 1"),
        _makeVideo(
          bvid: 'BV4',
          title: "Don't Starve Together 联机攻略",
          author: "O'Reilly Official",
        ),
      ];

      final resOr = BiliFilterEngine.filterSearchVideos(
        videos,
        keyword: "Assassin's Creed | Elden Ring",
      );
      expect(resOr.map((e) => e.bvid).toList(), ['BV1', 'BV2']);

      final resLets = BiliFilterEngine.filterSearchVideos(
        videos,
        keyword: "Let's Play Minecraft",
      );
      expect(resLets.map((e) => e.bvid).toList(), ['BV3']);

      final resQuoted = BiliFilterEngine.filterSearchVideos(
        videos,
        keyword: '"Don\'t Starve" @"O\'Reilly Official"',
      );
      expect(resQuoted.map((e) => e.bvid).toList(), ['BV4']);
    });

    test('多词精确 #标签 包含与排除不被空格拆碎', () {
      final videos = [
        _makeVideo(
          bvid: 'BV_SD',
          title: 'AI 绘图进阶',
          tag: 'Stable Diffusion,AI绘画,教程',
        ),
        _makeVideo(
          bvid: 'BV_UE',
          title: '3D 渲染演示',
          tag: 'Unreal Engine,游戏开发',
        ),
        _makeVideo(
          bvid: 'BV_OTHER',
          title: '普通视频',
          tag: 'Stable,Diffusion',
        ),
      ];

      final matched = BiliFilterEngine.filterSearchVideos(
        videos,
        keyword: '#"Stable Diffusion"',
      );
      expect(matched.map((e) => e.bvid).toList(), ['BV_SD']);

      final excluded = BiliFilterEngine.filterSearchVideos(
        videos,
        keyword: '-#"Unreal Engine"',
      );
      expect(excluded.map((e) => e.bvid).toList(), ['BV_SD', 'BV_OTHER']);
    });
  });
}
