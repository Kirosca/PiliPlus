import 'dart:io';

import 'package:PiliPlus/bili_feed/model/bili_feed_channel.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_preset_templates.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_rule.dart';
import 'package:PiliPlus/bili_feed/page/bili_feed_channels_view.dart';
import 'package:PiliPlus/models/common/search/video_search_type.dart';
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
    await GStorage.setting.clear();
    await GStorage.localCache.clear();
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
    test('全部预设模板 ID 唯一、分类完整、名称符合 5 字规范且规则均非空', () {
      expect(biliFeedPresetTemplates.length, 20);
      final ids = <String>{};
      final names = <String>{};
      final categoryCounts = <BiliFeedPresetCategory, int>{};

      for (final tpl in biliFeedPresetTemplates) {
        expect(ids.add(tpl.id), isTrue, reason: '重复模板 ID: ${tpl.id}');
        expect(names.add(tpl.name), isTrue, reason: '重复模板名称: ${tpl.name}');
        expect(tpl.name.trim().isNotEmpty, isTrue);
        expect(
          tpl.name.length,
          lessThanOrEqualTo(BiliFeedChannel.maxNameLength),
          reason: '频道名超过 5 字上限: ${tpl.name}',
        );
        expect(tpl.description.trim().isNotEmpty, isTrue);
        expect(tpl.keywords.length, greaterThanOrEqualTo(3));
        for (final kw in tpl.keywords) {
          expect(kw.trim().isNotEmpty, isTrue);
        }
        categoryCounts[tpl.category] = (categoryCounts[tpl.category] ?? 0) + 1;
      }

      expect(categoryCounts[BiliFeedPresetCategory.techHumanities], 8);
      expect(categoryCounts[BiliFeedPresetCategory.gamingEnt], 4);
      expect(categoryCounts[BiliFeedPresetCategory.lifeConsume], 4);
      expect(categoryCounts[BiliFeedPresetCategory.learnGrow], 4);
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
      expect(loadedChannel!.name, 'AI前沿');
      expect(loadedChannel.curatedOnlyEnabled, isTrue);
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
      expect(find.text('科技人文'), findsOneWidget);
      expect(find.text('游戏娱乐'), findsOneWidget);
      expect(find.text('生活消费'), findsOneWidget);
      expect(find.text('学习成长'), findsOneWidget);
      expect(find.text('硬核科普'), findsOneWidget);

      await tester.tap(find.text('游戏娱乐'));
      await tester.pumpAndSettle();
      expect(find.text('游戏精选'), findsOneWidget);
      expect(find.text('番剧漫评'), findsOneWidget);
      expect(find.text('硬核科普'), findsNothing);

      await tester.tap(find.text('生活消费'));
      await tester.pumpAndSettle();
      expect(find.text('地道美食'), findsOneWidget);
      expect(find.text('游戏精选'), findsNothing);

      await tester.tap(find.text('学习成长'));
      await tester.pumpAndSettle();
      expect(find.text('视频播客'), findsOneWidget);
      expect(find.text('地道美食'), findsNothing);

      await tester.tap(find.text('全部'));
      await tester.pumpAndSettle();
      expect(find.text('硬核科普'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    });
  });
}
