import 'dart:io';

import 'package:PiliPlus/bili_feed/model/bili_feed_channel.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_group.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_preset_templates.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_rule.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('bili_feed_groups_test_');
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

  group('BiliFeedGroup 模型与命名工具', () {
    test('序列化往返与名称规范化截断正确', () {
      final group = BiliFeedGroup(
        id: 'grp_1',
        name: '知识视野超长名',
        enabled: false,
        order: 3,
      );
      final json = group.toJson();
      final restored = BiliFeedGroup.fromJson(json);
      expect(restored.id, 'grp_1');
      expect(restored.name, '知识视');
      expect(restored.enabled, isFalse);
      expect(restored.order, 3);
      expect(BiliFeedChannel.isNameWithinLimit(restored.name), isTrue);
    });

    test('uniqueNameWithSuffix 在 6 半角单位限制内安全加序号', () {
      expect(
        BiliFeedGroup.uniqueNameWithSuffix('知识', const <String>[]),
        '知识',
      );
      expect(
        BiliFeedGroup.uniqueNameWithSuffix('知识', const ['知识']),
        '知识2',
      );
      expect(
        BiliFeedGroup.uniqueNameWithSuffix('知识', const ['知识', '知识2']),
        '知识3',
      );
      // 3 个汉字（6 半角单位）加数字后缀时自动截断 1 个汉字再拼后缀，仍满足 ≤ 6 单位
      final suffixed = BiliFeedGroup.uniqueNameWithSuffix(
        '大师课',
        const ['大师课'],
      );
      expect(suffixed, '大师2');
      expect(BiliFeedChannel.isNameWithinLimit(suffixed), isTrue);
    });

    test('预设模板 10 个分类两字默认分组名配置正确', () {
      expect(BiliFeedPresetCategory.knowledgeVision.shortGroupName, '视野');
      expect(
        BiliFeedPresetCategory.systematicDisciplines.shortGroupName,
        '学科',
      );
      expect(BiliFeedPresetCategory.deepHumanities.shortGroupName, '深度');
      expect(BiliFeedPresetCategory.businessFinance.shortGroupName, '财经');
      expect(BiliFeedPresetCategory.chinesePhilosophy.shortGroupName, '中哲');
      expect(BiliFeedPresetCategory.guofeng.shortGroupName, '国风');
      expect(BiliFeedPresetCategory.worldCivilization.shortGroupName, '世界');
      expect(BiliFeedPresetCategory.aestheticArts.shortGroupName, '艺术');
      expect(BiliFeedPresetCategory.lifeHealing.shortGroupName, '生活');
      expect(BiliFeedPresetCategory.safetyGuard.shortGroupName, '安全');
    });
  });

  group('预设模板分类一键添加为一级分组', () {
    test('连续两次一键添加国风雅韵，分别创建独立分组「国风」「国风2」及独立频道副本', () async {
      final first = await addPresetCategoryAsGroup(
        BiliFeedPresetCategory.guofeng,
      );
      expect(first.group.name, '国风');
      expect(first.addedChannels.length, 10);
      expect(
        first.addedChannels.map((c) => c.name).toList(),
        ['非遗', '文博', '国乐', '戏曲', '诗词', '书画', '民俗', '静坐', '导引', '武学'],
      );
      for (final ch in first.addedChannels) {
        expect(ch.groupId, first.group.id);
        expect(BiliFeedStorage.getRules(channelId: ch.id), isNotEmpty);
      }

      final second = await addPresetCategoryAsGroup(
        BiliFeedPresetCategory.guofeng,
      );
      expect(second.group.name, '国风2');
      expect(second.group.id, isNot(first.group.id));
      expect(second.addedChannels.length, 10);
      expect(
        second.addedChannels.map((c) => c.name).toList(),
        ['非遗2', '文博2', '国乐2', '戏曲2', '诗词2', '书画2', '民俗2', '静坐2', '导引2', '武学2'],
      );

      final topItems = BiliFeedStorage.getTopLevelEntries();
      final groupItems = topItems.whereType<BiliFeedGroupItem>().toList();
      expect(groupItems.length, 2);
      expect(groupItems[0].group.name, '国风');
      expect(groupItems[0].channels.length, 10);
      expect(groupItems[1].group.name, '国风2');
      expect(groupItems[1].channels.length, 10);
    });

    test('批量一键添加全部分类，按 10 大类创建 10 个独立分组与全部频道，再次添加自动编号副本', () async {
      final first = await addPresetCategoriesAsGroups(
        BiliFeedPresetCategory.values,
      );
      expect(
        first.groups.map((g) => g.name).toList(),
        ['视野', '学科', '深度', '财经', '中哲', '国风', '世界', '艺术', '生活', '安全'],
      );
      expect(first.addedChannels.length, biliFeedPresetTemplates.length);

      final second = await addPresetCategoriesAsGroups(
        BiliFeedPresetCategory.values,
      );
      expect(
        second.groups.map((g) => g.name).toList(),
        ['视野2', '学科2', '深度2', '财经2', '中哲2', '国风2', '世界2', '艺术2', '生活2', '安全2'],
      );
      expect(second.addedChannels.length, biliFeedPresetTemplates.length);
    });
  });

  group('BiliFeedGroupOps 拖拽合并、移出、解散与多选跨组迁入', () {
    test('两独立频道合并、独立加入分组、移出至 1 频道保留分组、移出至 0 频道自动解散', () async {
      final chA = BiliFeedChannel(id: 'a', name: '科普', order: 0);
      final chB = BiliFeedChannel(id: 'b', name: 'AI', order: 1);
      final chC = BiliFeedChannel(id: 'c', name: '财经', order: 2);
      await BiliFeedStorage.saveChannelsAndGroups(
        channels: [chA, chB, chC],
        groups: const <BiliFeedGroup>[],
      );

      // 1. 合并 A 到 B -> 创建「知识」分组，位置在 B 原先处
      final merged = BiliFeedGroupOps.mergeTwoStandalone(
        currentTopItems: BiliFeedStorage.getTopLevelEntries(),
        draggedChannelId: 'a',
        targetChannelId: 'b',
        groupName: '知识',
      );
      await BiliFeedStorage.saveTopLevelItems(merged.topItems);

      var top = BiliFeedStorage.getTopLevelEntries();
      expect(top.length, 2);
      expect(top[0], isA<BiliFeedGroupItem>());
      final gItem = top[0] as BiliFeedGroupItem;
      expect(gItem.group.name, '知识');
      expect(gItem.channels.map((c) => c.id).toList(), ['b', 'a']);
      expect((top[1] as BiliFeedStandaloneItem).channel.id, 'c');

      // 2. 将独立频道 C 拖入已有分组「知识」
      final added = BiliFeedGroupOps.addStandaloneToGroup(
        currentTopItems: top,
        draggedChannelId: 'c',
        targetGroupId: merged.group.id,
      );
      await BiliFeedStorage.saveTopLevelItems(added);
      top = BiliFeedStorage.getTopLevelEntries();
      expect(top.length, 1);
      expect(
        (top[0] as BiliFeedGroupItem).channels.map((c) => c.id).toList(),
        ['b', 'a', 'c'],
      );

      // 3. 移出 A 与 C -> 仅剩 B（1 个频道）时仍保留分组「知识」
      var afterRemove = BiliFeedGroupOps.removeChannelFromGroup(
        currentTopItems: top,
        channelId: 'a',
      );
      afterRemove = BiliFeedGroupOps.removeChannelFromGroup(
        currentTopItems: afterRemove,
        channelId: 'c',
      );
      await BiliFeedStorage.saveTopLevelItems(afterRemove);
      top = BiliFeedStorage.getTopLevelEntries();
      expect(top.whereType<BiliFeedGroupItem>().length, 1);
      expect(
        top.whereType<BiliFeedGroupItem>().first.channels.map((c) => c.id),
        ['b'],
      );

      // 4. 移出最后一个频道 B -> 0 频道时分组自动解散
      final afterRemoveLast = BiliFeedGroupOps.removeChannelFromGroup(
        currentTopItems: top,
        channelId: 'b',
      );
      await BiliFeedStorage.saveTopLevelItems(afterRemoveLast);
      expect(BiliFeedStorage.getGroups(), isEmpty);
      expect(BiliFeedStorage.getChannels().every((c) => c.groupId == null), isTrue);
    });

    test('一屏多选合并支持跨组直接迁入，并在源分组被掏空时自动解散', () async {
      final g1 = BiliFeedGroup(id: 'g1', name: '知识', order: 0);
      final g2 = BiliFeedGroup(id: 'g2', name: '国风', order: 1);
      final ch1 = BiliFeedChannel(id: 'c1', name: '科普', order: 0, groupId: 'g1');
      final ch2 = BiliFeedChannel(id: 'c2', name: '国学', order: 0, groupId: 'g2');
      final ch3 = BiliFeedChannel(id: 'c3', name: '美食', order: 2);

      await BiliFeedStorage.saveChannelsAndGroups(
        channels: [ch1, ch2, ch3],
        groups: [g1, g2],
      );

      // 将 g2 里的 ch2 与独立 ch3 一并选入 g1，同时保留 g1 的 ch1
      final result = BiliFeedGroupOps.applyMultiSelectMerge(
        currentTopItems: BiliFeedStorage.getTopLevelEntries(),
        selectedChannelIds: const {'c1', 'c2', 'c3'},
        targetGroupId: 'g1',
      );
      await BiliFeedStorage.saveTopLevelItems(result.topItems);

      // g2 因唯一成员 c2 迁出而自动解散；g1 现含 3 个频道
      final groups = BiliFeedStorage.getGroups();
      expect(groups.length, 1);
      expect(groups.first.id, 'g1');
      final g1Members = BiliFeedStorage.getTopLevelEntries()
          .whereType<BiliFeedGroupItem>()
          .first
          .channels;
      expect(g1Members.map((c) => c.id).toList(), ['c1', 'c2', 'c3']);
    });

    test('分组总开关独立于子频道开关且解散分组原地恢复独立', () async {
      final g = BiliFeedGroup(id: 'g1', name: '深度', enabled: false, order: 0);
      final ch1 = BiliFeedChannel(
        id: 'c1',
        name: '影评',
        enabled: true,
        order: 0,
        groupId: 'g1',
      );
      final ch2 = BiliFeedChannel(
        id: 'c2',
        name: '历史',
        enabled: false,
        order: 1,
        groupId: 'g1',
      );
      await BiliFeedStorage.saveChannelsAndGroups(
        channels: [ch1, ch2],
        groups: [g],
      );

      final loadedGroup = BiliFeedStorage.getGroup('g1')!;
      expect(loadedGroup.enabled, isFalse);
      expect(BiliFeedStorage.getChannel('c1')!.enabled, isTrue);
      expect(BiliFeedStorage.getChannel('c2')!.enabled, isFalse);

      // 解散分组后两个频道均保留原开关并变为独立
      final dissolved = BiliFeedGroupOps.dissolveGroup(
        currentTopItems: BiliFeedStorage.getTopLevelEntries(),
        groupId: 'g1',
      );
      await BiliFeedStorage.saveTopLevelItems(dissolved);
      expect(BiliFeedStorage.getGroups(), isEmpty);
      expect(BiliFeedStorage.getChannel('c1')!.groupId, isNull);
      expect(BiliFeedStorage.getChannel('c1')!.enabled, isTrue);
      expect(BiliFeedStorage.getChannel('c2')!.enabled, isFalse);
    });

    test('组内子频道支持拖出到顶层指定位置、跨组拖入指定位置，以及与独立频道合并', () async {
      final g1 = BiliFeedGroup(id: 'g1', name: '国风', order: 0);
      final g2 = BiliFeedGroup(id: 'g2', name: '知识', order: 1);
      final a1 = BiliFeedChannel(id: 'a1', name: '国学', order: 0, groupId: 'g1');
      final a2 = BiliFeedChannel(id: 'a2', name: '非遗', order: 1, groupId: 'g1');
      final b1 = BiliFeedChannel(id: 'b1', name: '科普', order: 0, groupId: 'g2');
      final s1 = BiliFeedChannel(id: 's1', name: '选推', order: 2);
      await BiliFeedStorage.saveChannelsAndGroups(
        channels: [a1, a2, b1, s1],
        groups: [g1, g2],
      );

      // 1. 跨组拖入：把 a1 拖进 g2 第 0 位
      final crossMoved = BiliFeedGroupOps.moveChannelIntoGroupAt(
        currentTopItems: BiliFeedStorage.getTopLevelEntries(),
        channelId: 'a1',
        targetGroupId: 'g2',
        insertSubIndex: 0,
      );
      expect(crossMoved.dissolvedGroupName, isNull);
      await BiliFeedStorage.saveTopLevelItems(crossMoved.topItems);
      final g2Members =
          (BiliFeedStorage.getTopLevelEntries()[1] as BiliFeedGroupItem)
              .channels;
      expect(g2Members.map((c) => c.id).toList(), ['a1', 'b1']);

      // 2. 拖出到顶层最后位置：把 g1 剩余最后一个成员 a2 拖到末尾 -> g1 自动解散并修正插入下标
      final extracted = BiliFeedGroupOps.extractChannelToTopLevelAt(
        currentTopItems: BiliFeedStorage.getTopLevelEntries(),
        channelId: 'a2',
        insertIndex: 3,
      );
      expect(extracted.dissolvedGroupName, '国风');
      await BiliFeedStorage.saveTopLevelItems(extracted.topItems);
      final afterExtract = BiliFeedStorage.getTopLevelEntries();
      expect(afterExtract.length, 3);
      expect((afterExtract[0] as BiliFeedGroupItem).group.id, 'g2');
      expect((afterExtract[1] as BiliFeedStandaloneItem).channel.id, 's1');
      expect((afterExtract[2] as BiliFeedStandaloneItem).channel.id, 'a2');

      // 3. 把组内子频道 b1 直接拖到独立频道 s1 合并为新组
      final merged = BiliFeedGroupOps.mergeTwoStandalone(
        currentTopItems: BiliFeedStorage.getTopLevelEntries(),
        draggedChannelId: 'b1',
        targetChannelId: 's1',
        groupName: '精选',
      );
      await BiliFeedStorage.saveTopLevelItems(merged.topItems);
      final finalTop = BiliFeedStorage.getTopLevelEntries();
      expect(finalTop.length, 3);
      expect(
        (finalTop[0] as BiliFeedGroupItem).channels.map((c) => c.id).toList(),
        ['a1'],
      );
      expect(
        (finalTop[1] as BiliFeedGroupItem).channels.map((c) => c.id).toList(),
        ['s1', 'b1'],
      );
    });
  });

  group('全频道含分组导出/导入往返与向下兼容', () {
    test('V2 Bundle 完整保留分组、顶层混排顺序与总开关，旧版数组格式清空分组兼容导入', () async {
      final chStandalone = BiliFeedChannel(id: 's1', name: '选推', order: 0);
      final g = BiliFeedGroup(id: 'g1', name: '国风', enabled: false, order: 1);
      final chSub1 = BiliFeedChannel(
        id: 'sub1',
        name: '国学',
        order: 0,
        groupId: 'g1',
      );
      final chSub2 = BiliFeedChannel(
        id: 'sub2',
        name: '非遗',
        order: 1,
        groupId: 'g1',
      );
      await BiliFeedStorage.saveRules(
        [BiliFeedRule(id: 'r1', keyword: '国学')],
        channelId: 'sub1',
      );
      await BiliFeedStorage.saveChannelsAndGroups(
        channels: [chStandalone, chSub1, chSub2],
        groups: [g],
      );

      final bundle = BiliFeedStorage.exportAllChannelsBundle();
      expect(bundle['version'], 2);
      expect((bundle['groups'] as List).length, 1);

      // 清空后重新导入 V2 Bundle
      await GStorage.setting.clear();
      await BiliFeedStorage.importAllChannelsData(bundle);

      final restoredTop = BiliFeedStorage.getTopLevelEntries();
      expect(restoredTop.length, 2);
      expect((restoredTop[0] as BiliFeedStandaloneItem).channel.id, 's1');
      final restoredGroup = restoredTop[1] as BiliFeedGroupItem;
      expect(restoredGroup.group.name, '国风');
      expect(restoredGroup.group.enabled, isFalse);
      expect(restoredGroup.channels.map((c) => c.id).toList(), ['sub1', 'sub2']);

      // 再导入旧版纯数组格式（无 groups 字段）：应清空旧分组并剥离悬空 groupId
      final legacyList = BiliFeedStorage.exportAllChannelsData();
      await BiliFeedStorage.importAllChannelsData(legacyList);
      expect(BiliFeedStorage.getGroups(), isEmpty);
      expect(
        BiliFeedStorage.getChannels().every((c) => c.groupId == null),
        isTrue,
      );
    });

    test('单频道导入始终清除原 groupId 并作为独立频道追加', () async {
      final g = BiliFeedGroup(id: 'g1', name: '知识', order: 0);
      final ch = BiliFeedChannel(
        id: 'sub1',
        name: '科普',
        order: 0,
        groupId: 'g1',
      );
      await BiliFeedStorage.saveChannelsAndGroups(channels: [ch], groups: [g]);

      final singlePkg = BiliFeedStorage.exportSingleChannelPackage(
        'sub1',
        channel: ch,
        rules: [BiliFeedRule(id: 'r1', keyword: '科普')],
      );
      final imported = await BiliFeedStorage.importSingleChannelAsNew(singlePkg);
      expect(imported.groupId, isNull);
    });
  });

  group('批量删除与批量启停模型操作', () {
    test('removeChannels 自动移除被清空的空分组并保留有剩余成员的分组', () {
      final g1 = BiliFeedGroup(id: 'g1', name: '知识', order: 0);
      final g2 = BiliFeedGroup(id: 'g2', name: '国风', order: 1);
      final c1 = BiliFeedChannel(id: 'c1', name: '科普', order: 0, groupId: 'g1');
      final c2 = BiliFeedChannel(id: 'c2', name: 'AI', order: 1, groupId: 'g1');
      final c3 = BiliFeedChannel(id: 'c3', name: '非遗', order: 0, groupId: 'g2');
      final s1 = BiliFeedChannel(id: 's1', name: '选推', order: 2);

      final topItems = <BiliFeedTopLevelItem>[
        BiliFeedGroupItem(group: g1, channels: [c1, c2]),
        BiliFeedGroupItem(group: g2, channels: [c3]),
        BiliFeedStandaloneItem(s1),
      ];

      // 删掉 g1 中的 c1、g2 的全部成员 c3，以及独立频道 s1
      final res = BiliFeedGroupOps.removeChannels(
        currentTopItems: topItems,
        channelIdsToRemove: {'c1', 'c3', 's1'},
      );
      expect(res.removedChannelIds, containsAll(['c1', 'c3', 's1']));
      expect(res.removedGroupNames, ['国风']);
      expect(res.topItems.length, 1);
      final survivingGroup = res.topItems.first as BiliFeedGroupItem;
      expect(survivingGroup.group.id, 'g1');
      expect(survivingGroup.channels.map((c) => c.id).toList(), ['c2']);
    });

    test('setChannelsEnabled 批量关闭整组同步关闭分组开关，批量启用组内成员同步开启分组开关', () {
      final g1 = BiliFeedGroup(id: 'g1', name: '知识', enabled: true, order: 0);
      final c1 = BiliFeedChannel(
        id: 'c1',
        name: '科普',
        enabled: true,
        order: 0,
        groupId: 'g1',
      );
      final c2 = BiliFeedChannel(
        id: 'c2',
        name: 'AI',
        enabled: true,
        order: 1,
        groupId: 'g1',
      );
      final s1 = BiliFeedChannel(id: 's1', name: '选推', enabled: true, order: 1);

      final topItems = <BiliFeedTopLevelItem>[
        BiliFeedGroupItem(group: g1, channels: [c1, c2]),
        BiliFeedStandaloneItem(s1),
      ];

      // 仅关闭组内 c1 时，g1 总开关保持开启
      final changed1 = BiliFeedGroupOps.setChannelsEnabled(
        currentTopItems: topItems,
        selectedChannelIds: {'c1'},
        enabled: false,
      );
      expect(changed1, 1);
      expect(c1.enabled, isFalse);
      expect(c2.enabled, isTrue);
      expect(g1.enabled, isTrue);

      // 选中整组（c1 + c2）批量关闭，g1 总开关同步关闭
      final changed2 = BiliFeedGroupOps.setChannelsEnabled(
        currentTopItems: topItems,
        selectedChannelIds: {'c1', 'c2'},
        enabled: false,
      );
      expect(changed2, 1);
      expect(c2.enabled, isFalse);
      expect(g1.enabled, isFalse);

      // 批量启用 c1 与独立频道 s1，g1 总开关同步开启确保首页立即可见
      final changed3 = BiliFeedGroupOps.setChannelsEnabled(
        currentTopItems: topItems,
        selectedChannelIds: {'c1', 's1'},
        enabled: true,
      );
      expect(changed3, 1);
      expect(c1.enabled, isTrue);
      expect(c2.enabled, isFalse);
      expect(g1.enabled, isTrue);
    });
  });
}
