import 'dart:io';

import 'package:PiliPlus/bili_feed/core/bili_filter_engine.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_channel.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_preset_templates.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_rule.dart';
import 'package:PiliPlus/models/common/search/video_search_type.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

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
    await Hive.close();
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('选推预设频道模板库校验与持久化', () {
    test('全部预设模板 ID 唯一、名称符合 5 字规范且规则均非空', () {
      expect(biliFeedPresetTemplates.length, 12);
      final ids = <String>{};
      final names = <String>{};
      final categories = <BiliFeedPresetCategory>{};

      for (final tpl in biliFeedPresetTemplates) {
        categories.add(tpl.category);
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
          // 预设模板不使用 `|` 拼接跨主题规则，避免出站搜索强交集坍缩及优先级误用
          expect(
            kw.contains('|'),
            isFalse,
            reason: '预设模板不应使用 `|` 跨主题拼接: ${tpl.id} -> $kw',
          );
          final parsed = BiliFilterEngine.parseSearchQuery(kw);
          expect(
            parsed.branches.length,
            1,
            reason: '预设模板规则应为单正向分支: ${tpl.id} -> $kw',
          );
          expect(
            BiliFilterEngine.cleanKeyword(kw).trim().isNotEmpty,
            isTrue,
            reason: '清洗后出站搜索词不能为空: ${tpl.id} -> $kw',
          );
        }
      }
      expect(categories, containsAll(BiliFeedPresetCategory.values));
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
      expect(loadedChannel.resolvedSortOrder, ArchiveFilterType.totalrank);

      // 校验含自定义排序、时长与纪录片区文案的模板往返
      final docTpl = biliFeedPresetTemplates.firstWhere(
        (t) => t.id == 'documentary',
      );
      expect(docTpl.filterBadges, contains('纪录片区'));
      expect(docTpl.filterBadges, isNot(contains('记录区')));
      expect(docTpl.filterBadges, contains(ArchiveFilterType.stow.desc));

      final docChannel = docTpl.buildChannel(id: 'ch_doc_test', order: 2);
      await BiliFeedStorage.saveChannels([channel, docChannel]);
      final loadedDoc = BiliFeedStorage.getChannel('ch_doc_test');
      expect(loadedDoc, isNotNull);
      expect(loadedDoc!.resolvedSortOrder, ArchiveFilterType.stow);
      expect(loadedDoc.resolvedDurationType, VideoDurationType.hour);
      expect(loadedDoc.resolvedZoneType, VideoZoneType.documentary);
    });
  });
}
