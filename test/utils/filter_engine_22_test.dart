import 'dart:io';

import 'package:PiliPlus/bili_feed/bili_feed_hook.dart';
import 'package:PiliPlus/models/common/home_tab_type.dart';
import 'package:PiliPlus/models/common/search/search_type.dart';
import 'package:PiliPlus/models/search/result.dart';
import 'package:PiliPlus/pages/common/common_controller.dart';
import 'package:PiliPlus/pages/search_panel/video/controller.dart';
import 'package:PiliPlus/plugin/pl_player/models/audio_output_type.dart';
import 'package:PiliPlus/utils/extension/get_ext.dart';
import 'package:PiliPlus/utils/global_data.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';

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

    test('enableSyntax=false skips @UP / #Tag / -exclusion / title rules while keeping dedup', () {
      final v1 = SearchVideoItemModel.fromJson({
        'title': '普通视频标题',
        'tag': '日常,科技',
        'bvid': 'BV101',
        'author': '影视飓风',
      });
      final v2 = SearchVideoItemModel.fromJson({
        'title': '不含关键字的视频',
        'tag': '手游,广告',
        'bvid': 'BV102',
        'author': '极客湾',
      });
      final v2Dup = SearchVideoItemModel.fromJson({
        'title': '不含关键字的视频（重复）',
        'tag': '手游,广告',
        'bvid': 'BV102',
        'author': '极客湾',
      });

      final seenOff = <String>{};
      final offResult = BiliFilterEngine.filterSearchVideos(
        [v1, v2, v2Dup],
        keyword: '@影 视 组 #数码 -广告',
        enableSyntax: false,
        titleMatchOnly: false,
        seenVideoIds: seenOff,
      );
      expect(offResult.map((e) => e.bvid).toList(), ['BV101', 'BV102']);
      expect(seenOff, {'BV101', 'BV102'});

      // 对照：enableSyntax=true 时 @影 会过滤掉作者不含「影」的 BV102
      final onResult = BiliFilterEngine.filterSearchVideos(
        [v1, v2],
        keyword: '@影',
        enableSyntax: true,
        titleMatchOnly: true,
      );
      expect(onResult.map((e) => e.bvid).toList(), ['BV101']);
    });

    test('stripSyntax removes syntax symbols and converts to simplified Chinese', () {
      expect(BiliFilterEngine.stripSyntax('@影 视 组'), '影 视 组');
      expect(BiliFilterEngine.stripSyntax('#手遊 -廣告 "測試" | 評測'), '手游 广告 测试 评测');
      expect(BiliFilterEngine.stripSyntax('＠影 视 组'), '影 视 组');
      expect(BiliFilterEngine.stripSyntax('＃手遊 －廣告 “測試” ｜ 評測'), '手游 广告 测试 评测');
      expect(BiliFilterEngine.stripSyntax("vue-router -广告 'a' 'b' don't"), "vue-router 广告 a b don't");
      expect(BiliFilterEngine.stripSyntax('   '), '');
      expect(BiliFeedHook.stripSyntax('@影 视 组'), '影 视 组');
    });
  });

  group('Hive-backed search syntax, blacklist, and playback defaults', () {
    late Directory tempDir;

    setUpAll(() async {
      tempDir = await Directory.systemTemp.createTemp('piliplus-filter-test-');
      Hive.init(tempDir.path);
      GStorage.regAdapter();
      GStorage.setting = await Hive.openBox('setting');
      GStorage.localCache = await Hive.openBox('localCache');
    });

    setUp(() async {
      await GStorage.setting.clear();
      await GStorage.localCache.clear();
      GlobalData().blackMids = <int>{};
    });

    tearDownAll(() async {
      await Hive.close();
      await tempDir.delete(recursive: true);
    });

    test('enableSyntax=false keeps blacklisted UP veto and SearchVideoController routing', () async {
      await GStorage.localCache.put(LocalCacheKey.blackMids, <int>{999});
      GlobalData().blackMids = <int>{888};

      final allowed = SearchVideoItemModel.fromJson({
        'title': '不含关键字的视频',
        'tag': '手游,广告',
        'bvid': 'BV201',
        'author': '极客湾',
        'mid': 123,
      });
      final globalBlocked = SearchVideoItemModel.fromJson({
        'title': '影视组',
        'tag': '科技',
        'bvid': 'BV202',
        'author': '影视飓风',
        'mid': 888,
      });
      final prefBlocked = SearchVideoItemModel.fromJson({
        'title': '影视组',
        'tag': '科技',
        'bvid': 'BV203',
        'author': '影视飓风',
        'mid': 999,
      });

      final controller = SearchVideoController(
        keyword: '@影 视 组 -广告',
        searchType: SearchType.video,
        tag: 'test_search_syntax_off',
      );
      controller.titleMatchOnly.value = false;

      expect(controller.cleanSearchKeyword, '影 视 组 广告');
      final resOff = controller.getDataList(
        SearchVideoData(list: [allowed, globalBlocked, prefBlocked]),
      );
      expect(resOff?.map((e) => e.bvid).toList(), ['BV201']);

      controller.titleMatchOnly.value = true;
      expect(controller.cleanSearchKeyword, '影 视 组');
      final resOn = controller.getDataList(
        SearchVideoData(list: [allowed]),
      );
      expect(resOn, isEmpty);
    });

    test('playback defaults restore opensles and display-resample while keeping 16MB/30s buffer', () {
      expect(AudioOutput.defaultValue, 'opensles,aaudio,audiotrack');
      expect(Pref.audioOutput, 'opensles,aaudio,audiotrack');
      expect(Pref.videoSync, 'display-resample');
      expect(Pref.bufferSize, 16.0);
      expect(Pref.bufferSec, 30.0);
    });

    test('HomeTabType.curated.ctr resolves the same BiliFeedController instance registered by BiliFeedPage', () async {
      const tag = 'curated_${BiliFeedStorage.defaultChannelId}';
      await BiliFeedStorage.saveRules(
        const <BiliFeedRule>[],
        channelId: BiliFeedStorage.defaultChannelId,
      );
      await Get.delete<BiliFeedController>(tag: tag, force: true);
      await Get.delete<ScrollOrRefreshMixin>(tag: tag, force: true);
      addTearDown(() async {
        await Get.delete<BiliFeedController>(tag: tag, force: true);
        await Get.delete<ScrollOrRefreshMixin>(tag: tag, force: true);
      });

      final pageCtr = Get.putOrFind<BiliFeedController>(
        () => BiliFeedController(channelId: BiliFeedStorage.defaultChannelId),
        tag: tag,
      );
      final tabCtr = HomeTabType.curated.ctr();

      expect(identical(tabCtr, pageCtr), isTrue);
      expect(Get.isRegistered<ScrollOrRefreshMixin>(tag: tag), isFalse);
    });
  });

  group('Home TabBar outer Listener tap-to-top hit test', () {
    testWidgets('tapping center and padding edge of current tab triggers animateToTop; switching/dragging does not', (tester) async {
      final topCalls = <int>[];
      int selectedBeforeTap = -1;
      late TabController tabController;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                return DefaultTabController(
                  length: 4,
                  child: Builder(
                    builder: (context) {
                      tabController = DefaultTabController.of(context);
                      return SizedBox(
                        height: 42,
                        width: 400,
                        child: Listener(
                          behavior: HitTestBehavior.translucent,
                          onPointerDown: (_) =>
                              selectedBeforeTap = tabController.index,
                          child: TabBar(
                            controller: tabController,
                            tabs: const [
                              Tab(text: '选推'),
                              Tab(text: '推荐'),
                              Tab(text: '热门'),
                              Tab(text: '分区'),
                            ],
                            isScrollable: true,
                            tabAlignment: TabAlignment.center,
                            onTap: (index) {
                              final bool isTapCurrentTab =
                                  index == selectedBeforeTap;
                              selectedBeforeTap = -1;
                              if (isTapCurrentTab) {
                                topCalls.add(index);
                              }
                            },
                          ),
                        ),
                      );
                    },
                  ),
                );
              },
            ),
          ),
        ),
      );

      // 1. 点击当前 Tab「选推」文字中心 -> 触发回顶
      final curatedText = find.text('选推');
      await tester.tap(curatedText);
      await tester.pumpAndSettle();
      expect(topCalls, [0]);

      // 2. 点击当前 Tab「选推」右侧 labelPadding 边缘 -> 仍应触发回顶
      final curatedRect = tester.getRect(curatedText);
      await tester.tapAt(Offset(curatedRect.right + 10, curatedRect.center.dy));
      await tester.pumpAndSettle();
      expect(topCalls, [0, 0]);

      // 3. 点击其他 Tab「推荐」-> 切换 Tab，不触发回顶
      await tester.tap(find.text('推荐'));
      await tester.pumpAndSettle();
      expect(tabController.index, 1);
      expect(topCalls, [0, 0]);

      // 4. 点击当前 Tab「推荐」左侧 labelPadding 边缘 -> 触发「推荐」回顶
      final rcmdRect = tester.getRect(find.text('推荐'));
      await tester.tapAt(Offset(rcmdRect.left - 10, rcmdRect.center.dy));
      await tester.pumpAndSettle();
      expect(topCalls, [0, 0, 1]);

      // 5. 水平拖拽 TabBar -> 不触发回顶
      await tester.drag(find.byType(TabBar), const Offset(-80, 0));
      await tester.pumpAndSettle();
      expect(topCalls, [0, 0, 1]);
    });
  });
}
