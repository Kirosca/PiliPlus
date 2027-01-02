import 'dart:io';

import 'package:PiliPlus/bili_feed/model/bili_feed_channel.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_preset_templates.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_rule.dart';
import 'package:PiliPlus/bili_feed/page/bili_feed_channels_view.dart';
import 'package:PiliPlus/bili_feed/page/bili_feed_setting_view.dart';
import 'package:PiliPlus/models/common/search/video_search_type.dart';
import 'package:PiliPlus/pages/search_panel/video/widgets/video_search_filter_sheet.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('bili_feed_presets_test_');
    Hive.init(tempDir.path);
    GStorage.setting = await Hive.openBox('setting');
    GStorage.localCache = await Hive.openBox('localCache');
  });

  setUp(() async {
    await GStorage.setting.clear().timeout(const Duration(seconds: 2));
    await GStorage.localCache.clear().timeout(const Duration(seconds: 2));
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

  group('选推预设频道模板库校验与持久化', () {
    test('全部预设模板 ID 唯一、分类完整、名称 2~3 字且规则均非空', () {
      expect(biliFeedPresetTemplates.length, 76);
      final ids = <String>{};
      final names = <String>{};
      final categoryCounts = <BiliFeedPresetCategory, int>{};

      for (final tpl in biliFeedPresetTemplates) {
        expect(ids.add(tpl.id), isTrue, reason: '重复模板 ID: ${tpl.id}');
        expect(names.add(tpl.name), isTrue, reason: '重复模板名称: ${tpl.name}');
        expect(tpl.name.trim().isNotEmpty, isTrue);
        expect(
          BiliFeedChannel.isNameWithinLimit(tpl.name),
          isTrue,
          reason: '频道名超过 3 全角上限: ${tpl.name}',
        );
        expect(
          BiliFeedChannel.nameWidthUnits(tpl.name),
          inInclusiveRange(2, BiliFeedChannel.maxNameUnits),
          reason: '模板名称视觉宽度应在 1~3 全角内: ${tpl.name}',
        );
        expect(tpl.description.trim().isNotEmpty, isTrue);
        expect(
          tpl.description.contains('排除') ||
              tpl.description.contains('过滤') ||
              tpl.description.contains('屏蔽'),
          isFalse,
          reason: '模板副标题不含负面排除描述: ${tpl.description}',
        );
        expect(tpl.keywords.length, greaterThanOrEqualTo(3));
        for (final kw in tpl.keywords) {
          expect(kw.trim().isNotEmpty, isTrue);
        }
        if (tpl.minDurationMinutes != null) {
          final bounds = VideoSearchFilterHelper.minDurationStopBounds(
            durationType: tpl.durationType,
          );
          final allowedStops = VideoSearchFilterHelper.customMinDurationStops
              .sublist(bounds.minIndex + 1, bounds.maxIndex + 1);
          expect(
            allowedStops,
            contains(tpl.minDurationMinutes),
            reason:
                '模板 ${tpl.name}(${tpl.id}) 的最低时长 ${tpl.minDurationMinutes} 分钟不在手动滑块刻度 $allowedStops 内',
          );
        }
        categoryCounts[tpl.category] = (categoryCounts[tpl.category] ?? 0) + 1;
      }

      expect(categoryCounts[BiliFeedPresetCategory.knowledgeVision], 8);
      expect(categoryCounts[BiliFeedPresetCategory.systematicDisciplines], 9);
      expect(categoryCounts[BiliFeedPresetCategory.deepHumanities], 9);
      expect(categoryCounts[BiliFeedPresetCategory.businessFinance], 7);
      expect(categoryCounts[BiliFeedPresetCategory.chinesePhilosophy], 6);
      expect(categoryCounts[BiliFeedPresetCategory.guofeng], 10);
      expect(categoryCounts[BiliFeedPresetCategory.worldCivilization], 5);
      expect(categoryCounts[BiliFeedPresetCategory.aestheticArts], 10);
      expect(categoryCounts[BiliFeedPresetCategory.lifeHealing], 7);
      expect(categoryCounts[BiliFeedPresetCategory.safetyGuard], 5);

      final masterTpl = biliFeedPresetTemplates.firstWhere(
        (t) => t.id == 'master_class',
      );
      expect(masterTpl.name, '大师课');
      expect(masterTpl.category, BiliFeedPresetCategory.deepHumanities);
      expect(masterTpl.minDurationMinutes, 20);
      expect(masterTpl.filterBadges, contains('≥20分钟'));

      final speechTpl = biliFeedPresetTemplates.firstWhere(
        (t) => t.id == 'speech_talk',
      );
      expect(speechTpl.name, '演讲');
      expect(speechTpl.category, BiliFeedPresetCategory.deepHumanities);
      expect(speechTpl.minDurationMinutes, 8);
      expect(speechTpl.filterBadges, contains('≥8分钟'));

      final podcastTpl = biliFeedPresetTemplates.firstWhere(
        (t) => t.id == 'video_podcast',
      );
      expect(podcastTpl.name, '播客');
      expect(podcastTpl.category, BiliFeedPresetCategory.deepHumanities);
      expect(podcastTpl.onlyCuratedQuality, isTrue);
      expect(podcastTpl.zoneType, VideoZoneType.all);
      expect(podcastTpl.pubTimeType, VideoPubTimeType.all);
      expect(podcastTpl.minDurationMinutes, 15);
      expect(podcastTpl.filterBadges, contains('≥15分钟'));

      final docTpl = biliFeedPresetTemplates.firstWhere(
        (t) => t.id == 'documentary',
      );
      expect(docTpl.category, BiliFeedPresetCategory.deepHumanities);
      expect(docTpl.minDurationMinutes, 20);
      expect(docTpl.filterBadges, contains('≥20分钟'));
      expect(docTpl.keywords.first, '纪录片 -大型');

      final gameTpl = biliFeedPresetTemplates.firstWhere(
        (t) => t.id == 'game_critique',
      );
      expect(gameTpl.name, '游戏');
      expect(gameTpl.category, BiliFeedPresetCategory.aestheticArts);
      expect(gameTpl.onlyCuratedQuality, isTrue);
      expect(gameTpl.zoneType, VideoZoneType.game);
      expect(gameTpl.minDurationMinutes, 8);
      expect(gameTpl.filterBadges, containsAll(['仅精选', '游戏区', '≥8分钟']));

      final foodTpl = biliFeedPresetTemplates.firstWhere(
        (t) => t.id == 'authentic_food',
      );
      expect(foodTpl.keywords.first, '美食 -吃播 -大胃王 -#娱乐');
      expect(foodTpl.keywords.any((k) => k.contains('探店')), isFalse);

      final knowledgeNames = biliFeedPresetTemplates
          .where((t) => t.category == BiliFeedPresetCategory.knowledgeVision)
          .map((t) => t.name)
          .toList();
      expect(
        knowledgeNames,
        ['科普', '宇宙', '博物', '地理', '工程', '前沿', 'AI', '见闻'],
      );

      final disciplinesNames = biliFeedPresetTemplates
          .where(
            (t) => t.category == BiliFeedPresetCategory.systematicDisciplines,
          )
          .map((t) => t.name)
          .toList();
      expect(
        disciplinesNames,
        ['数学', '统计', '物理', '化学', '材料', '生物', '脑科学', '计算机', '语言'],
      );

      final engTpl = biliFeedPresetTemplates.firstWhere(
        (t) => t.id == 'engineering_principles',
      );
      expect(engTpl.name, '工程');
      expect(engTpl.onlyCuratedQuality, isTrue);
      expect(engTpl.pubTimeType, VideoPubTimeType.all);
      expect(engTpl.minDurationMinutes, 5);
      expect(engTpl.filterBadges, containsAll(['仅精选', '≥5分钟']));

      final humanitiesNames = biliFeedPresetTemplates
          .where((t) => t.category == BiliFeedPresetCategory.deepHumanities)
          .map((t) => t.name)
          .toList();
      expect(
        humanitiesNames,
        ['纪录片', '大师课', '演讲', '播客', '读书', '逻辑', '心理', '社会', '传播'],
      );

      final financeNames = biliFeedPresetTemplates
          .where((t) => t.category == BiliFeedPresetCategory.businessFinance)
          .map((t) => t.name)
          .toList();
      expect(financeNames, ['经济', '货币', '博弈', '商业', '企业史', '消费', '理财']);

      final safetyNames = biliFeedPresetTemplates
          .where((t) => t.category == BiliFeedPresetCategory.safetyGuard)
          .map((t) => t.name)
          .toList();
      expect(safetyNames, ['普法', '维权', '反诈', '急救', '医学']);

      final philosophyNames = biliFeedPresetTemplates
          .where((t) => t.category == BiliFeedPresetCategory.chinesePhilosophy)
          .map((t) => t.name)
          .toList();
      expect(philosophyNames, ['文字', '历史', '兵法', '儒学', '道家', '佛禅']);

      final guofengNames = biliFeedPresetTemplates
          .where((t) => t.category == BiliFeedPresetCategory.guofeng)
          .map((t) => t.name)
          .toList();
      expect(
        guofengNames,
        ['非遗', '文博', '国乐', '戏曲', '诗词', '书画', '民俗', '静坐', '导引', '武学'],
      );

      final worldNames = biliFeedPresetTemplates
          .where((t) => t.category == BiliFeedPresetCategory.worldCivilization)
          .map((t) => t.name)
          .toList();
      expect(worldNames, ['古文明', '神话', '世界史', '西哲', '古典']);

      final aestheticNames = biliFeedPresetTemplates
          .where((t) => t.category == BiliFeedPresetCategory.aestheticArts)
          .map((t) => t.name)
          .toList();
      expect(
        aestheticNames,
        ['绘画', '雕塑', '建筑', '摄影', '设计', '舞蹈', '戏剧', '电影', '动画', '游戏'],
      );

      final lifeNames = biliFeedPresetTemplates
          .where((t) => t.category == BiliFeedPresetCategory.lifeHealing)
          .map((t) => t.name)
          .toList();
      expect(lifeNames, ['美食', '萌宠', '音乐', '手作', '旅行', '健身', '冥想']);
    });

    test('频道名称按 3 全角（6 半角单位）校验，超长历史/导入名称自动安全截断', () async {
      // 合法边界：3 汉字、中英混排 AI前沿/科技UP、6 位英文
      expect(BiliFeedChannel.nameWidthUnits('大师课'), 6);
      expect(BiliFeedChannel.nameWidthUnits('AI前沿'), 6);
      expect(BiliFeedChannel.nameWidthUnits('科技UP'), 6);
      expect(BiliFeedChannel.nameWidthUnits('Python'), 6);
      expect(BiliFeedChannel.isNameWithinLimit('大师课'), isTrue);
      expect(BiliFeedChannel.isNameWithinLimit('AI前沿'), isTrue);
      expect(BiliFeedChannel.isNameWithinLimit('Python'), isTrue);

      // 超长边界自动截断（含 Emoji 字形簇不拆断）
      expect(BiliFeedChannel.isNameWithinLimit('影视飓风'), isFalse);
      expect(BiliFeedChannel.normalizeName('影视飓风'), '影视飓');
      expect(BiliFeedChannel.normalizeName('AI大模型'), 'AI大模');
      expect(BiliFeedChannel.normalizeName('Flutter'), 'Flutte');
      expect(BiliFeedChannel.normalizeName('🐱猫狗日常'), '🐱猫狗');
      expect(BiliFeedChannel.normalizeName('   '), '选推');

      // 历史存储在 Hive 里的 4~5 字频道名读取时自动截断兼容
      await GStorage.setting.put('curatedFeedChannels', [
        {'id': 'legacy_1', 'name': '硬核科普台', 'enabled': true, 'order': 0},
        {'id': 'legacy_2', 'name': 'AI前沿', 'enabled': true, 'order': 1},
      ]);
      final loaded = BiliFeedStorage.getChannels();
      expect(loaded[0].name, '硬核科');
      expect(loaded[1].name, 'AI前沿');
    });

    test('预设模板生成的频道与规则持久化往返完全一致', () async {
      final aiTpl = biliFeedPresetTemplates.firstWhere(
        (t) => t.id == 'ai_frontier',
      );
      final channel = aiTpl.buildChannel(id: 'ch_ai_test', order: 1);
      final rules = aiTpl.buildRules(channel.id);

      await BiliFeedStorage.saveChannels([channel]);
      await BiliFeedStorage.saveRules(rules, channelId: channel.id);

      final loadedChannel = BiliFeedStorage.getChannel('ch_ai_test');
      expect(loadedChannel, isNotNull);
      expect(loadedChannel!.name, 'AI');
      expect(loadedChannel.curatedOnlyEnabled, isFalse);
      expect(loadedChannel.filterSyntaxEnabled, isTrue);
      expect(loadedChannel.resolvedPubTimeType, VideoPubTimeType.halfYear);
      expect(loadedChannel.resolvedZoneType, VideoZoneType.tech);
      expect(loadedChannel.resolvedDurationType, VideoDurationType.all);

      final loadedRules = BiliFeedStorage.getRules(channelId: 'ch_ai_test');
      expect(loadedRules.map((r) => r.keyword).toList(), aiTpl.keywords);
    });

    testWidgets('预设频道模板库弹窗支持按分类胶囊筛选展示对应模板', (tester) async {
      await tester.runAsync(() async {
        await BiliFeedStorage.saveChannels([
          BiliFeedChannel(id: 'default', name: '选推', order: 0),
        ]);
        await BiliFeedStorage.saveRules(
          [BiliFeedRule(id: 'r1', keyword: '测试', order: 0)],
          channelId: 'default',
        );
      });

      await tester.pumpWidget(
        MaterialApp(
          builder: FlutterSmartDialog.init(),
          home: const BiliFeedChannelsPage(),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('预设频道模板库'));
      await tester.pumpAndSettle();

      expect(find.text('全部'), findsOneWidget);
      expect(find.text('视野'), findsOneWidget);
      expect(find.text('学科'), findsOneWidget);
      expect(find.text('生活'), findsOneWidget);
      expect(find.text('科普'), findsOneWidget);

      await tester.tap(find.text('生活'));
      await tester.pumpAndSettle();
      expect(find.text('生活治愈（7）'), findsOneWidget);
      expect(find.text('美食'), findsOneWidget);
      expect(find.text('健身'), findsOneWidget);
      expect(find.text('科普'), findsNothing);

      await tester.tap(find.text('视野'));
      await tester.pumpAndSettle();
      expect(find.text('知识视野（8）'), findsOneWidget);
      expect(find.text('科普'), findsOneWidget);
      expect(find.text('宇宙'), findsOneWidget);
      expect(find.text('博物'), findsOneWidget);
      expect(find.text('前沿'), findsOneWidget);
      expect(find.text('见闻'), findsOneWidget);
      expect(find.text('工程'), findsOneWidget);
      expect(find.text('美食'), findsNothing);

      await tester.tap(find.text('学科'));
      await tester.pumpAndSettle();
      expect(find.text('系统学科（9）'), findsOneWidget);
      expect(find.text('数学'), findsOneWidget);
      expect(find.text('脑科学'), findsOneWidget);
      expect(find.text('计算机'), findsOneWidget);
      expect(find.text('语言'), findsOneWidget);
      expect(find.text('美食'), findsNothing);

      await tester.tap(find.text('全部'));
      await tester.pumpAndSettle();
      expect(find.text('科普'), findsOneWidget);

      // 默认收起搜索框，点击标题栏放大镜按需展开，再次点击收起并清空搜索词
      expect(find.byType(TextField), findsNothing);
      await tester.tap(find.byKey(const ValueKey('preset_toggle_search')));
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsOneWidget);

      await tester.enterText(find.byType(TextField), '贝叶斯');
      await tester.pumpAndSettle();
      expect(find.text('统计'), findsOneWidget);
      expect(find.text('科普'), findsNothing);

      await tester.tap(find.byKey(const ValueKey('preset_toggle_search')));
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsNothing);
      expect(find.text('科普'), findsOneWidget);

      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
    });

    testWidgets('模板添加后显示去编辑按钮，多次添加时跳转至最后一次添加的频道', (tester) async {
      await tester.runAsync(() async {
        await BiliFeedStorage.saveChannels([
          BiliFeedChannel(id: 'default', name: '选推', order: 0),
        ]);
        await BiliFeedStorage.saveRules(
          [BiliFeedRule(id: 'r1', keyword: '测试', order: 0)],
          channelId: 'default',
        );
      });

      await tester.pumpWidget(
        MaterialApp(
          builder: FlutterSmartDialog.init(),
          home: const BiliFeedChannelsPage(),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('预设频道模板库'));
      await tester.pumpAndSettle();

      expect(find.text('去编辑'), findsNothing);

      Future<void> drainHiveWrites() async {
        for (int i = 0; i < 6; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump();
        }
        await tester.pumpAndSettle();
      }

      // 第一次添加第一个模板
      await tester.tap(find.text('添加').first);
      await drainHiveWrites();
      expect(find.text('去编辑'), findsOneWidget);
      expect(find.text('再添加'), findsOneWidget);

      final firstTpl = biliFeedPresetTemplates.first;
      final afterFirst = BiliFeedStorage.getChannels()
          .where((c) => c.id.endsWith('_${firstTpl.id}'))
          .toList();
      expect(afterFirst.length, 1);

      // 第二次添加同一个模板
      await tester.tap(find.text('再添加').first);
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('再添加'),
        ),
      );
      await drainHiveWrites();

      final afterSecond = BiliFeedStorage.getChannels()
          .where((c) => c.id.endsWith('_${firstTpl.id}'))
          .toList();
      expect(afterSecond.length, 2);
      final latestChannelId = afterSecond.last.id;
      expect(latestChannelId, isNot(afterFirst.first.id));

      // 点击「去编辑」，应进入最后一次添加的模板频道规则页
      await tester.tap(find.text('去编辑').first);
      await tester.pumpAndSettle();

      final settingFinder = find.byType(BiliFeedSettingPage);
      expect(settingFinder, findsOneWidget);
      final settingPage = tester.widget<BiliFeedSettingPage>(settingFinder);
      expect(settingPage.channelId, latestChannelId);

      // 清理页面并推进时钟，确保 Toast 与 300ms 延迟销毁的 ScrollController 定时器结束
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
    });

    test('filterPresetTemplates 支持按分类、名称、简介与规则词实时筛选', () {
      expect(filterPresetTemplates().length, biliFeedPresetTemplates.length);
      expect(
        filterPresetTemplates(query: '光刻机').map((t) => t.id).toList(),
        ['engineering_principles'],
      );
      expect(
        filterPresetTemplates(query: 'ai 大模型').map((t) => t.id).toList(),
        ['ai_frontier'],
      );
      expect(
        filterPresetTemplates(
          category: BiliFeedPresetCategory.safetyGuard,
          query: '急救',
        ).map((t) => t.id).toList(),
        ['first_aid_safety'],
      );
      expect(
        filterPresetTemplates(
          category: BiliFeedPresetCategory.lifeHealing,
          query: '光刻机',
        ),
        isEmpty,
      );
    });
  });
}
