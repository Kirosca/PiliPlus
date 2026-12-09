import 'package:PiliPlus/bili_feed/core/bili_filter_engine.dart';
import 'package:PiliPlus/models/search/result.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('BiliFilterEngine 2.2 Syntax Unit Tests', () {
    test('Tokenize and Parse | Branches', () {
      final query = BiliFilterEngine.parseSearchQuery('黑神话 | 艾尔登法环');
      expect(query.hasRules, isTrue);
      expect(query.branches.length, 2);
      expect(query.exclusions.isEmpty, isTrue);
      expect(query.branches[0].first.val, '黑神话');
      expect(query.branches[1].first.val, '艾尔登法环');
    });

    test('cleanKeyword extracts positive terms across branches', () {
      final clean = BiliFilterEngine.cleanKeyword('黑神话 | 艾尔登法环 -#手游');
      expect(clean, '黑神话 艾尔登法环');
    });

    test('三维排除 (NOT): 标题、标签、作者一票否决', () {
      final query = BiliFilterEngine.parseSearchQuery('猫 -解说 -#手游 -@营销号');
      expect(query.exclusions.length, 3);
      expect(query.exclusions[0].target, FilterTarget.title);
      expect(query.exclusions[0].val, '解说');
      expect(query.exclusions[1].target, FilterTarget.tag);
      expect(query.exclusions[1].val, '手游');
      expect(query.exclusions[2].target, FilterTarget.author);
      expect(query.exclusions[2].val, '营销号');
    });

    test('精确匹配 (Quotes): 标签精确全字匹配与UP主精确全名匹配', () {
      final query = BiliFilterEngine.parseSearchQuery('#"游戏" @"官方"');
      expect(query.branches.length, 1);
      final branch = query.branches.first;
      expect(branch.length, 2);
      expect(branch[0].isExact, isTrue);
      expect(branch[0].target, FilterTarget.tag);
      expect(branch[0].val, '游戏');
      expect(branch[1].isExact, isTrue);
      expect(branch[1].target, FilterTarget.author);
      expect(branch[1].val, '官方');
    });

    test('方案1严格成对引号与单侧未闭合平滑退化', () {
      // 1. 成对闭合：严格判定为精确匹配
      final qPaired = BiliFilterEngine.parseSearchQuery('#"vue 3"');
      expect(qPaired.branches.first.first.isExact, isTrue);
      expect(qPaired.branches.first.first.val, 'vue 3');

      // 2. 单侧未闭合：剥除孤立引号并平滑退化为普通模糊匹配
      final qUnclosed = BiliFilterEngine.parseSearchQuery('#"vue 3');
      expect(qUnclosed.branches.first.first.isExact, isFalse);
      expect(qUnclosed.branches.first.first.val, 'vue 3');

      // 3. 单侧未闭合排除：平滑退化为普通模糊排除 -#vue
      final qNeg = BiliFilterEngine.parseSearchQuery('-#"vue');
      expect(qNeg.exclusions.first.isNeg, isTrue);
      expect(qNeg.exclusions.first.isExact, isFalse);
      expect(qNeg.exclusions.first.target, FilterTarget.tag);
      expect(qNeg.exclusions.first.val, 'vue');
    });

    test('带空格精确短语: "deepseek v3"', () {
      final query = BiliFilterEngine.parseSearchQuery('"deepseek v3"');
      expect(query.branches.length, 1);
      final token = query.branches.first.first;
      expect(token.target, FilterTarget.title);
      expect(token.isExact, isTrue);
      expect(token.val, 'deepseek v3');
    });

    test('全角符号与简繁归一化兼容', () {
      final query = BiliFilterEngine.parseSearchQuery('貓｜狗 －＃手遊');
      expect(query.branches.length, 2);
      expect(query.branches[0].first.val, '猫');
      expect(query.branches[1].first.val, '狗');
      expect(query.exclusions.length, 1);
      expect(query.exclusions.first.target, FilterTarget.tag);
      expect(query.exclusions.first.val, '手游');
    });

    test('filterSearchVideos filtering logic end-to-end', () {
      final video1 = SearchVideoItemModel.fromJson({
        'title': '黑神话悟空真好玩',
        'tag': '单机,动作',
        'bvid': 'BV1',
        'author': '玩家A',
      });
      final video2 = SearchVideoItemModel.fromJson({
        'title': '艾尔登法环全收集',
        'tag': '魂系,RPG',
        'bvid': 'BV2',
        'author': '玩家B',
      });
      final video3 = SearchVideoItemModel.fromJson({
        'title': '原神抽卡日常',
        'tag': '手游,抽卡',
        'bvid': 'BV3',
        'author': '玩家C',
      });
      final video4 = SearchVideoItemModel.fromJson({
        'title': '黑神话手游版虚假宣传',
        'tag': '手游,测评',
        'bvid': 'BV4',
        'author': '玩家D',
      });

      final candidates = [video1, video2, video3, video4];

      // 规则: 黑神话 或 艾尔登法环，同时排除标签包含手游
      final filtered = BiliFilterEngine.filterSearchVideos(
        candidates,
        keyword: '黑神话 | 艾尔登法环 -#手游',
      );

      expect(filtered.length, 2);
      expect(filtered.map((e) => e.bvid).toList(), ['BV1', 'BV2']);
    });
  });
}
