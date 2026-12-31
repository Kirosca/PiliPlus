import 'dart:io';
import 'dart:math' as math;

import 'package:PiliPlus/bili_feed/core/bili_custom_sync.dart';
import 'package:PiliPlus/bili_feed/core/bili_feed_batch_sorter.dart';
import 'package:PiliPlus/bili_feed/core/bili_feed_cache_store.dart';
import 'package:PiliPlus/bili_feed/core/bili_feed_request_scheduler.dart';
import 'package:PiliPlus/bili_feed/core/bili_history_progress_service.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_channel.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_rule.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_video_item.dart';
import 'package:PiliPlus/bili_feed/page/bili_feed_controller.dart';
import 'package:PiliPlus/models/common/search/video_search_type.dart';
import 'package:PiliPlus/models/model_video.dart';
import 'package:PiliPlus/pages/search_panel/video/widgets/video_search_filter_sheet.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';

class _PlainBaseStat extends BaseStat {
  _PlainBaseStat({int? view, int? danmu, int? like}) {
    this.view = view;
    this.danmu = danmu;
    this.like = like;
  }
}

BiliFeedVideoItemModel _buildItem({
  required String bvid,
  int? pubdate,
  int? view,
  int? danmu,
  int? like,
  int? favorite,
  int? reply,
  BaseStat? customStat,
}) {
  return BiliFeedVideoItemModel(
    title: '视频_$bvid',
    bvid: bvid,
    pubdate: pubdate,
    owner: BiliFeedOwner(mid: 1, name: 'UP'),
    stat:
        customStat ??
        BiliFeedStat(
          view: view,
          danmu: danmu,
          like: like,
          favorite: favorite,
          reply: reply,
        ),
  );
}

void main() {
  group('BiliFeedChannel 排序方式模型与序列化', () {
    test('parseSortOrder 正确解析全部枚举并在空值/空白/非法值时回退 totalrank', () {
      for (final type in ArchiveFilterType.values) {
        expect(BiliFeedChannel.parseSortOrder(type.name), type);
        expect(BiliFeedChannel.parseSortOrder('  ${type.name}  '), type);
      }

      expect(BiliFeedChannel.parseSortOrder(null), ArchiveFilterType.totalrank);
      expect(BiliFeedChannel.parseSortOrder(''), ArchiveFilterType.totalrank);
      expect(
        BiliFeedChannel.parseSortOrder('   '),
        ArchiveFilterType.totalrank,
      );
      expect(
        BiliFeedChannel.parseSortOrder('unknown_sort'),
        ArchiveFilterType.totalrank,
      );
      expect(
        BiliFeedChannel.parseSortOrder('CLICK'),
        ArchiveFilterType.totalrank,
      );
    });

    test('resolvedSortOrder / hasCustomSortOrder / searchOrderParam 语义准确', () {
      final defaultCh = BiliFeedChannel(id: 'ch_def', name: '默认');
      expect(defaultCh.resolvedSortOrder, ArchiveFilterType.totalrank);
      expect(defaultCh.hasCustomSortOrder, isFalse);
      expect(defaultCh.searchOrderParam, '');

      final explicitTotalRank = BiliFeedChannel(
        id: 'ch_total',
        name: '综合',
        sortOrderName: ArchiveFilterType.totalrank.name,
      );
      expect(explicitTotalRank.resolvedSortOrder, ArchiveFilterType.totalrank);
      expect(explicitTotalRank.hasCustomSortOrder, isFalse);
      expect(explicitTotalRank.searchOrderParam, '');

      final invalidCh = BiliFeedChannel(
        id: 'ch_bad',
        name: '非法',
        sortOrderName: 'not_valid',
      );
      expect(invalidCh.resolvedSortOrder, ArchiveFilterType.totalrank);
      expect(invalidCh.hasCustomSortOrder, isFalse);
      expect(invalidCh.searchOrderParam, '');

      for (final type in ArchiveFilterType.values) {
        if (type == ArchiveFilterType.totalrank) continue;
        final ch = BiliFeedChannel(
          id: 'ch_${type.name}',
          name: type.desc,
          sortOrderName: type.name,
        );
        expect(ch.resolvedSortOrder, type);
        expect(ch.hasCustomSortOrder, isTrue);
        expect(ch.searchOrderParam, type.name);
      }
    });

    test('applySortOrder 与 resetSortOrder 正确维护 sortOrderName', () {
      final ch = BiliFeedChannel(id: 'ch_apply', name: '热点')
        ..applySortOrder(ArchiveFilterType.click);
      expect(ch.sortOrderName, 'click');
      expect(ch.resolvedSortOrder, ArchiveFilterType.click);
      expect(ch.hasCustomSortOrder, isTrue);
      expect(ch.searchOrderParam, 'click');

      ch.applySortOrder(ArchiveFilterType.scores);
      expect(ch.sortOrderName, 'scores');
      expect(ch.resolvedSortOrder, ArchiveFilterType.scores);

      ch.applySortOrder(ArchiveFilterType.totalrank);
      expect(ch.sortOrderName, isNull);
      expect(ch.resolvedSortOrder, ArchiveFilterType.totalrank);
      expect(ch.hasCustomSortOrder, isFalse);

      ch.applySortOrder(ArchiveFilterType.dm);
      expect(ch.sortOrderName, 'dm');
      ch.resetSortOrder();
      expect(ch.sortOrderName, isNull);
      expect(ch.resolvedSortOrder, ArchiveFilterType.totalrank);
    });

    test('toJson / fromJson 往返序列化与旧版缺省兼容', () {
      final legacy = BiliFeedChannel.fromJson({
        'id': 'legacy',
        'name': '旧频道',
        'enabled': true,
        'order': 0,
      });
      expect(legacy.sortOrderName, isNull);
      expect(legacy.resolvedSortOrder, ArchiveFilterType.totalrank);
      expect(legacy.toJson().containsKey('sortOrderName'), isFalse);

      final custom = BiliFeedChannel(
        id: 'ch_hot',
        name: '热点',
        sortOrderName: ArchiveFilterType.stow.name,
      );
      final json = custom.toJson();
      expect(json['sortOrderName'], 'stow');

      final restored = BiliFeedChannel.fromJson(json);
      expect(restored.sortOrderName, 'stow');
      expect(restored.resolvedSortOrder, ArchiveFilterType.stow);
      expect(restored.hasCustomSortOrder, isTrue);
      expect(restored.searchOrderParam, 'stow');

      final invalidJson = BiliFeedChannel.fromJson({
        'id': 'ch_invalid_json',
        'name': '非法',
        'sortOrderName': 'bogus',
      });
      expect(invalidJson.resolvedSortOrder, ArchiveFilterType.totalrank);
      expect(invalidJson.hasCustomSortOrder, isFalse);

      final nonStringSort = BiliFeedChannel.fromJson({
        'id': 'ch_non_str',
        'name': '数字',
        'sortOrderName': 999,
      });
      expect(nonStringSort.sortOrderName, isNull);
      expect(nonStringSort.resolvedSortOrder, ArchiveFilterType.totalrank);
    });

    test('copyWith 支持保留、修改、显式置空与 clearSortOrder', () {
      final original = BiliFeedChannel(
        id: 'ch_copy',
        name: '科技',
        sortOrderName: ArchiveFilterType.pubdate.name,
      );

      final renamed = original.copyWith(name: '前沿');
      expect(renamed.name, '前沿');
      expect(renamed.sortOrderName, 'pubdate');
      expect(renamed.resolvedSortOrder, ArchiveFilterType.pubdate);

      final updated = original.copyWith(
        sortOrderName: ArchiveFilterType.click.name,
      );
      expect(updated.sortOrderName, 'click');
      expect(updated.resolvedSortOrder, ArchiveFilterType.click);

      final explicitNull = original.copyWith(sortOrderName: null);
      expect(explicitNull.sortOrderName, isNull);
      expect(explicitNull.resolvedSortOrder, ArchiveFilterType.totalrank);

      final cleared = original.copyWith(
        sortOrderName: ArchiveFilterType.dm.name,
        clearSortOrder: true,
      );
      expect(cleared.sortOrderName, isNull);
      expect(cleared.resolvedSortOrder, ArchiveFilterType.totalrank);
    });
  });

  group('BiliFeedStorage 排序方式持久化与导入导出', () {
    late Directory tempDir;

    setUpAll(() async {
      tempDir = await Directory.systemTemp.createTemp('piliplus-feed-sort-');
      Hive.init(tempDir.path);
      GStorage.regAdapter();
      GStorage.setting = await Hive.openBox('setting');
      GStorage.localCache = await Hive.openBox('localCache');
      BiliHistoryProgressService.instance.debugMidProvider = () => null;
      BiliFeedCacheStore.instance.debugDirectoryProvider = () async => tempDir;
    });

    setUp(() async {
      BiliFeedRequestScheduler.instance.cancelAll();
      Get.reset();
      await GStorage.setting.clear();
      await GStorage.localCache.clear();
    });

    tearDownAll(() async {
      BiliFeedCacheStore.instance.resetForTest();
      BiliHistoryProgressService.instance.resetForTest();
      await Hive.close();
      if (tempDir.existsSync()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('updateChannelSortOrder 与 resetChannelSortOrder 正常持久化', () async {
      final channelId = BiliFeedStorage.getChannels().first.id;

      final updated = await BiliFeedStorage.updateChannelSortOrder(
        channelId,
        ArchiveFilterType.click,
      );
      expect(updated, isNotNull);
      expect(updated!.resolvedSortOrder, ArchiveFilterType.click);
      expect(updated.hasCustomSortOrder, isTrue);

      final reloaded = BiliFeedStorage.getChannel(channelId);
      expect(reloaded!.resolvedSortOrder, ArchiveFilterType.click);
      expect(reloaded.sortOrderName, 'click');

      final reset = await BiliFeedStorage.resetChannelSortOrder(channelId);
      expect(reset, isNotNull);
      expect(reset!.resolvedSortOrder, ArchiveFilterType.totalrank);
      expect(reset.sortOrderName, isNull);
      expect(
        BiliFeedStorage.getChannel(channelId)!.hasCustomSortOrder,
        isFalse,
      );

      // 不存在的频道返回 null 且不抛异常
      final missing = await BiliFeedStorage.updateChannelSortOrder(
        'non_existent_ch',
        ArchiveFilterType.dm,
      );
      expect(missing, isNull);
    });

    test('单频道导出携带顶层 sortOrderName 且不污染 filter', () async {
      final channelId = BiliFeedStorage.getChannels().first.id;
      await BiliFeedStorage.saveRules(
        [BiliFeedRule(id: 'r1', keyword: 'Flutter', order: 0)],
        channelId: channelId,
      );
      await BiliFeedStorage.updateChannelSearchFilter(
        channelId,
        const VideoSearchFilterSelection(
          pubTimeType: VideoPubTimeType.day,
          zoneType: VideoZoneType.tech,
        ),
      );
      await BiliFeedStorage.updateChannelSortOrder(
        channelId,
        ArchiveFilterType.scores,
      );

      final exported = BiliFeedStorage.exportSingleChannelData(
        channelId: channelId,
      );
      expect(exported['sortOrderName'], 'scores');
      final filterMap = exported['filter'] as Map;
      expect(filterMap.containsKey('sortOrderName'), isFalse);
      expect(filterMap['pubTimeTypeName'], VideoPubTimeType.day.name);
      expect(filterMap['zoneTypeName'], VideoZoneType.tech.name);

      // 默认排序时仍显式导出 totalrank
      await BiliFeedStorage.resetChannelSortOrder(channelId);
      final defaultExported = BiliFeedStorage.exportSingleChannelData(
        channelId: channelId,
      );
      expect(defaultExported['sortOrderName'], ArchiveFilterType.totalrank.name);
    });

    test('单频道导入兼容历史 JSON 保留原排序、新 JSON 恢复 totalrank 及非法值回退', () async {
      final channelId = BiliFeedStorage.getChannels().first.id;
      await BiliFeedStorage.updateChannelSortOrder(
        channelId,
        ArchiveFilterType.click,
      );

      // 1. 历史纯数组格式：保留现有 click 排序
      final legacyListResult = await BiliFeedStorage.importSingleChannelData(
        [
          {'id': 'l1', 'keyword': '规则A', 'enabled': true, 'order': 0},
        ],
        channelId: channelId,
      );
      expect(legacyListResult.sortOrder, isNull);
      expect(
        BiliFeedStorage.getChannel(channelId)!.resolvedSortOrder,
        ArchiveFilterType.click,
      );

      // 2. 历史 {rules, filter} 缺省 sortOrderName：保留现有 click 排序
      final legacyMapResult = await BiliFeedStorage.importSingleChannelData(
        {
          'rules': [
            {'id': 'l2', 'keyword': '规则B', 'enabled': true, 'order': 0},
          ],
          'filter': {'durationTypeName': VideoDurationType.tenMins.name},
        },
        channelId: channelId,
      );
      expect(legacyMapResult.sortOrder, isNull);
      expect(
        BiliFeedStorage.getChannel(channelId)!.resolvedSortOrder,
        ArchiveFilterType.click,
      );

      // 3. 历史 {curatedFeedRules} 缺省 sortOrderName：保留现有 click 排序
      final legacyCuratedResult = await BiliFeedStorage.importSingleChannelData(
        {
          'curatedFeedRules': [
            {'id': 'l3', 'keyword': '规则C', 'enabled': true, 'order': 0},
          ],
        },
        channelId: channelId,
      );
      expect(legacyCuratedResult.sortOrder, isNull);
      expect(
        BiliFeedStorage.getChannel(channelId)!.resolvedSortOrder,
        ArchiveFilterType.click,
      );

      // 4. 新格式显式携带 totalrank：将已有 click 恢复为 totalrank
      final restoreDefaultResult =
          await BiliFeedStorage.importSingleChannelData(
            {
              'rules': [
                {'id': 'n1', 'keyword': '规则D', 'enabled': true, 'order': 0},
              ],
              'filter': <String, dynamic>{},
              'sortOrderName': ArchiveFilterType.totalrank.name,
            },
            channelId: channelId,
          );
      expect(restoreDefaultResult.sortOrder, ArchiveFilterType.totalrank);
      expect(
        BiliFeedStorage.getChannel(channelId)!.resolvedSortOrder,
        ArchiveFilterType.totalrank,
      );
      expect(BiliFeedStorage.getChannel(channelId)!.sortOrderName, isNull);

      // 5. 新格式携带自定义排序 dm：正常恢复
      final customResult = await BiliFeedStorage.importSingleChannelData(
        {
          'curatedFeedRules': [
            {'id': 'n2', 'keyword': '规则E', 'enabled': true, 'order': 0},
          ],
          'sortOrderName': ArchiveFilterType.dm.name,
        },
        channelId: channelId,
      );
      expect(customResult.sortOrder, ArchiveFilterType.dm);
      expect(
        BiliFeedStorage.getChannel(channelId)!.resolvedSortOrder,
        ArchiveFilterType.dm,
      );

      // 6. 新格式携带非法 sortOrderName（字符串或非字符串）：回退 totalrank
      final invalidStringResult = await BiliFeedStorage.importSingleChannelData(
        {
          'rules': [
            {'id': 'n3', 'keyword': '规则F', 'enabled': true, 'order': 0},
          ],
          'sortOrderName': 'invalid_value',
        },
        channelId: channelId,
      );
      expect(invalidStringResult.sortOrder, ArchiveFilterType.totalrank);
      expect(
        BiliFeedStorage.getChannel(channelId)!.resolvedSortOrder,
        ArchiveFilterType.totalrank,
      );

      await BiliFeedStorage.updateChannelSortOrder(
        channelId,
        ArchiveFilterType.stow,
      );
      final invalidTypeResult = await BiliFeedStorage.importSingleChannelData(
        {
          'rules': [
            {'id': 'n4', 'keyword': '规则G', 'enabled': true, 'order': 0},
          ],
          'sortOrderName': 12345,
        },
        channelId: channelId,
      );
      expect(invalidTypeResult.sortOrder, ArchiveFilterType.totalrank);
      expect(
        BiliFeedStorage.getChannel(channelId)!.resolvedSortOrder,
        ArchiveFilterType.totalrank,
      );
    });

    test('全频道导出/导入完整保留各频道排序方式', () async {
      await BiliFeedStorage.saveChannels([
        BiliFeedChannel(
          id: 'default',
          name: '选推',
          order: 0,
        ),
        BiliFeedChannel(
          id: 'ch_hot',
          name: '热点',
          order: 1,
          sortOrderName: ArchiveFilterType.click.name,
        ),
        BiliFeedChannel(
          id: 'ch_discuss',
          name: '热议',
          order: 2,
          sortOrderName: ArchiveFilterType.scores.name,
        ),
      ]);
      await BiliFeedStorage.saveRules(
        [BiliFeedRule(id: 'r_def', keyword: '默认词', order: 0)],
        channelId: 'default',
      );
      await BiliFeedStorage.saveRules(
        [BiliFeedRule(id: 'r_hot', keyword: '热点词', order: 0)],
        channelId: 'ch_hot',
      );
      await BiliFeedStorage.saveRules(
        [BiliFeedRule(id: 'r_dis', keyword: '热议词', order: 0)],
        channelId: 'ch_discuss',
      );

      final exported = BiliFeedStorage.exportAllChannelsData();
      await GStorage.setting.clear();

      final imported = await BiliFeedStorage.importAllChannelsData(exported);
      expect(imported, hasLength(3));
      expect(imported[0].resolvedSortOrder, ArchiveFilterType.totalrank);
      expect(imported[0].hasCustomSortOrder, isFalse);
      expect(imported[1].resolvedSortOrder, ArchiveFilterType.click);
      expect(imported[1].searchOrderParam, 'click');
      expect(imported[2].resolvedSortOrder, ArchiveFilterType.scores);
      expect(imported[2].searchOrderParam, 'scores');

      expect(
        BiliFeedStorage.getChannel('ch_hot')!.resolvedSortOrder,
        ArchiveFilterType.click,
      );
      expect(
        BiliFeedStorage.getChannel('ch_discuss')!.resolvedSortOrder,
        ArchiveFilterType.scores,
      );
    });

    test('BiliFeedController 将频道排序方式同步至 Worker order 参数并触发重载', () async {
      const channelId = 'ch_ctrl_sort';
      await BiliFeedStorage.saveChannels([
        BiliFeedChannel(
          id: channelId,
          name: '排序测试',
          enabled: true,
          order: 0,
        ),
      ]);
      await BiliFeedStorage.saveRules(
        [
          BiliFeedRule(id: 'rule_1', keyword: 'AI', enabled: true, order: 0),
          BiliFeedRule(id: 'rule_2', keyword: 'Dart', enabled: true, order: 1),
        ],
        channelId: channelId,
      );
      await BiliFeedStorage.saveLastFeedItems(
        [_buildItem(bvid: 'BV_CACHED', pubdate: 1000, view: 100)],
        channelId: channelId,
      );

      final controller = BiliFeedController(channelId: channelId)..onInit();
      addTearDown(controller.onClose);

      // 初始为默认排序 totalrank -> order 为空字符串 ''
      expect(controller.debugWorkerFilterParams, hasLength(2));
      for (final params in controller.debugWorkerFilterParams) {
        expect(params.sortOrder, ArchiveFilterType.totalrank);
        expect(params.order, '');
      }

      int fetchCalls = 0;
      controller.debugFetchBatch =
          ({
            required requestType,
            required epoch,
            required isCancelled,
          }) async {
            fetchCalls++;
            return [_buildItem(bvid: 'BV_RELOAD_$fetchCalls', pubdate: 2000)];
          };

      // 切换为播放多 click -> 即使未显式传 fullReload，也会因配置指纹变化清缓存全量重载并下发 order='click'
      await BiliFeedStorage.updateChannelSortOrder(
        channelId,
        ArchiveFilterType.click,
      );
      await controller.onRulesChanged();
      expect(fetchCalls, 1);
      for (final params in controller.debugWorkerFilterParams) {
        expect(params.sortOrder, ArchiveFilterType.click);
        expect(params.order, 'click');
      }

      // 切换为收藏多 stow -> order='stow'
      await BiliFeedStorage.updateChannelSortOrder(
        channelId,
        ArchiveFilterType.stow,
      );
      await controller.onRulesChanged();
      expect(fetchCalls, 2);
      for (final params in controller.debugWorkerFilterParams) {
        expect(params.sortOrder, ArchiveFilterType.stow);
        expect(params.order, 'stow');
      }

      // 重置回默认排序 totalrank -> order=''
      await BiliFeedStorage.resetChannelSortOrder(channelId);
      await controller.onRulesChanged();
      expect(fetchCalls, 3);
      for (final params in controller.debugWorkerFilterParams) {
        expect(params.sortOrder, ArchiveFilterType.totalrank);
        expect(params.order, '');
      }
    });

    test('resetRulePages 可将未激活频道各规则页码统一归 1', () async {
      const channelId = 'ch_unregistered_reset';
      await BiliFeedStorage.saveChannels([
        BiliFeedChannel(id: channelId, name: '未激活', enabled: true, order: 0),
      ]);
      await BiliFeedStorage.saveRules(
        [
          BiliFeedRule(id: 'r1', keyword: 'A', currentPage: 10, order: 0),
          BiliFeedRule(
            id: 'r2',
            keyword: 'B',
            enabled: false,
            currentPage: 7,
            order: 1,
          ),
        ],
        channelId: channelId,
      );

      await BiliFeedStorage.resetRulePages(channelId: channelId);

      final reloaded = BiliFeedStorage.getRules(channelId: channelId);
      expect(reloaded.map((r) => r.currentPage).toList(), [1, 1]);
    });

    test('外部修改频道排序时，在途 _executeFetchBatch 中止拉取不混榜并标记 needReload', () async {
      const channelId = 'ch_race_guard';
      await BiliFeedStorage.saveChannels([
        BiliFeedChannel(id: channelId, name: '防竞态', enabled: true, order: 0),
      ]);
      await BiliFeedStorage.saveRules(
        [BiliFeedRule(id: 'r1', keyword: 'AI', enabled: true, order: 0)],
        channelId: channelId,
      );
      await BiliFeedStorage.saveLastFeedItems(
        [_buildItem(bvid: 'BV_OLD', pubdate: 1000, view: 100)],
        channelId: channelId,
      );

      final controller = BiliFeedController(channelId: channelId)..onInit();
      addTearDown(controller.onClose);
      expect(controller.items.map((e) => e.bvid).toList(), ['BV_OLD']);
      expect(controller.needReload, isFalse);

      // 模拟用户在设置页点击排序胶囊立即落盘，但尚未退出触发 onReload
      await BiliFeedStorage.updateChannelSortOrder(
        channelId,
        ArchiveFilterType.click,
      );

      // 此时若有排队中的 onLoadMore 落到真实 _executeFetchBatch，应直接中止、不发网络请求、不篡改旧列表/旧 Worker
      await controller.onLoadMore();
      expect(controller.needReload, isTrue);
      expect(controller.items.map((e) => e.bvid).toList(), ['BV_OLD']);
      expect(controller.hasMore.value, isTrue);
      expect(
        controller.debugWorkerFilterParams.single.sortOrder,
        ArchiveFilterType.totalrank,
      );
    });

    test('冷启动遇到配置指纹过期的 Hive/磁盘缓存时，丢弃旧数据与库存 buffer 并重置页码', () async {
      const channelId = 'ch_stale_cache';
      final initialCh = BiliFeedChannel(
        id: channelId,
        name: '指纹测试',
        enabled: true,
        order: 0,
      );
      await BiliFeedStorage.saveChannels([initialCh]);
      await BiliFeedStorage.saveRules(
        [BiliFeedRule(id: 'r1', keyword: 'AI', currentPage: 8, order: 0)],
        channelId: channelId,
      );
      await BiliFeedStorage.saveLastFeedItems(
        [_buildItem(bvid: 'BV_OLD_TOTAL', pubdate: 1000, view: 50)],
        channelId: channelId,
        configFingerprint: initialCh.configFingerprint,
      );
      await BiliFeedCacheStore.instance.saveNow(
        channelId: channelId,
        items: [_buildItem(bvid: 'BV_OLD_DISK', pubdate: 1000, view: 50)],
        buffers: {
          'r1': [_buildItem(bvid: 'BV_OLD_BUF', pubdate: 1000, view: 50)],
        },
        configFingerprint: initialCh.configFingerprint,
      );

      // 模拟修改排序后直接强杀 App（未触发 dispose 清缓存）
      await BiliFeedStorage.updateChannelSortOrder(
        channelId,
        ArchiveFilterType.click,
      );

      int fetchCalls = 0;
      final controller = BiliFeedController(channelId: channelId)
        ..debugFetchBatch =
            ({
              required requestType,
              required epoch,
              required isCancelled,
            }) async {
              fetchCalls++;
              return [
                _buildItem(bvid: 'BV_FRESH_CLICK', pubdate: 2000, view: 9999),
              ];
            }
        ..onInit();
      addTearDown(controller.onClose);

      // 首帧不会加载旧排序的 Hive 缓存
      expect(controller.items.any((e) => e.bvid == 'BV_OLD_TOTAL'), isFalse);
      await controller.debugDiskHydrationFuture;

      expect(fetchCalls, 1);
      expect(controller.items.map((e) => e.bvid).toList(), ['BV_FRESH_CLICK']);
      expect(controller.debugWorkerBufferCounts['r1'], 0);
      expect(BiliFeedStorage.getRules(channelId: channelId).single.currentPage, 1);
    });

    test('BiliCustomSync.reloadRuntimeState 会无条件清理全量本地/磁盘缓存并保留同步页码', () async {
      const channelId = 'ch_webdav_stale';
      final oldCh = BiliFeedChannel(
        id: channelId,
        name: '云同步',
        enabled: true,
        order: 0,
      );
      await BiliFeedStorage.saveChannels([oldCh]);
      await BiliFeedStorage.saveRules(
        [BiliFeedRule(id: 'r1', keyword: 'Flutter', currentPage: 6, order: 0)],
        channelId: channelId,
      );
      await BiliFeedStorage.saveLastFeedItems(
        [_buildItem(bvid: 'BV_OLD_SYNC', pubdate: 1000, view: 10)],
        channelId: channelId,
        configFingerprint: oldCh.configFingerprint,
      );
      await BiliFeedCacheStore.instance.saveNow(
        channelId: channelId,
        items: [_buildItem(bvid: 'BV_OLD_SYNC_DISK', pubdate: 1000, view: 10)],
        buffers: const {},
        configFingerprint: oldCh.configFingerprint,
      );

      // 模拟 WebDAV 恢复写入新的 setting（排序变为 pubdate），但 localCache/磁盘仍残留旧数据且控制器未注册
      await BiliFeedStorage.updateChannelSortOrder(
        channelId,
        ArchiveFilterType.pubdate,
      );

      BiliCustomSync.reloadRuntimeState();
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(
        BiliFeedStorage.getLastFeedItems(channelId: channelId),
        isEmpty,
      );
      expect(await BiliFeedCacheStore.instance.load(channelId), isNull);
      // 保留备份恢复的规则分页进度，不因本机旧缓存指纹不同而误归零
      expect(
        BiliFeedStorage.getRules(channelId: channelId).single.currentPage,
        6,
      );
    });
  });

  group('sortFeedBatch 单批视频排序纯函数', () {
    test('length <= 1 时直接返回不修改', () {
      final empty = <BiliFeedVideoItemModel>[];
      for (final type in ArchiveFilterType.values) {
        sortFeedBatch(empty, type, random: math.Random(1));
        expect(empty, isEmpty);
      }

      final singleItem = _buildItem(bvid: 'BV_ONLY', view: 100);
      final single = [singleItem];
      for (final type in ArchiveFilterType.values) {
        sortFeedBatch(single, type, random: math.Random(1));
        expect(single, [singleItem]);
      }
    });

    test('totalrank 使用 Random 打散并完整保留全部元素', () {
      final original = List.generate(
        10,
        (i) => _buildItem(bvid: 'BV_$i', pubdate: 1000 + i, view: i * 10),
      );
      final batch = List<BiliFeedVideoItemModel>.from(original);

      sortFeedBatch(batch, ArchiveFilterType.totalrank, random: math.Random(42));

      expect(batch, hasLength(original.length));
      expect(
        batch.map((e) => e.bvid).toSet(),
        original.map((e) => e.bvid).toSet(),
      );
      // 固定种子 42 下 10 条元素应当被重新排列
      expect(
        batch.map((e) => e.bvid).toList(),
        isNot(equals(original.map((e) => e.bvid).toList())),
      );
    });

    test('click 按 stat.view 降序，null 排在 0 及有效值之后', () {
      final batch = [
        _buildItem(bvid: 'BV_NULL', view: null, pubdate: 9999),
        _buildItem(bvid: 'BV_ZERO', view: 0, pubdate: 1000),
        _buildItem(bvid: 'BV_MID', view: 500, pubdate: 2000),
        _buildItem(bvid: 'BV_HIGH', view: 9000, pubdate: 1500),
      ];

      sortFeedBatch(batch, ArchiveFilterType.click);
      expect(
        batch.map((e) => e.bvid).toList(),
        ['BV_HIGH', 'BV_MID', 'BV_ZERO', 'BV_NULL'],
      );
    });

    test('pubdate 按发布时间降序，null 排最后', () {
      final batch = [
        _buildItem(bvid: 'BV_OLD', pubdate: 1700000100),
        _buildItem(bvid: 'BV_NULL', pubdate: null),
        _buildItem(bvid: 'BV_NEW', pubdate: 1700000900),
        _buildItem(bvid: 'BV_MID', pubdate: 1700000500),
      ];

      sortFeedBatch(batch, ArchiveFilterType.pubdate);
      expect(
        batch.map((e) => e.bvid).toList(),
        ['BV_NEW', 'BV_MID', 'BV_OLD', 'BV_NULL'],
      );
    });

    test('dm 按 stat.danmu 降序，null 排最后', () {
      final batch = [
        _buildItem(bvid: 'BV_LOW', danmu: 12, pubdate: 3000),
        _buildItem(bvid: 'BV_NULL', danmu: null, pubdate: 5000),
        _buildItem(bvid: 'BV_HIGH', danmu: 800, pubdate: 1000),
        _buildItem(bvid: 'BV_ZERO', danmu: 0, pubdate: 2000),
      ];

      sortFeedBatch(batch, ArchiveFilterType.dm);
      expect(
        batch.map((e) => e.bvid).toList(),
        ['BV_HIGH', 'BV_LOW', 'BV_ZERO', 'BV_NULL'],
      );
    });

    test('stow 按 BiliFeedStat.favorite 降序，非 BiliFeedStat 或 null 排最后', () {
      final batch = [
        _buildItem(
          bvid: 'BV_BASE_STAT',
          pubdate: 9000,
          customStat: _PlainBaseStat(view: 99999),
        ),
        _buildItem(bvid: 'BV_LOW', favorite: 20, pubdate: 1000),
        _buildItem(bvid: 'BV_NULL', favorite: null, pubdate: 4000),
        _buildItem(bvid: 'BV_HIGH', favorite: 300, pubdate: 2000),
        _buildItem(bvid: 'BV_ZERO', favorite: 0, pubdate: 500),
      ];

      sortFeedBatch(batch, ArchiveFilterType.stow);
      expect(
        batch.map((e) => e.bvid).toList(),
        ['BV_HIGH', 'BV_LOW', 'BV_ZERO', 'BV_BASE_STAT', 'BV_NULL'],
      );
    });

    test('scores 按 BiliFeedStat.reply 降序，非 BiliFeedStat 或 null 排最后', () {
      final batch = [
        _buildItem(bvid: 'BV_NULL', reply: null, pubdate: 1000),
        _buildItem(bvid: 'BV_MID', reply: 45, pubdate: 2000),
        _buildItem(
          bvid: 'BV_BASE_STAT',
          pubdate: 8000,
          customStat: _PlainBaseStat(view: 50000),
        ),
        _buildItem(bvid: 'BV_HIGH', reply: 120, pubdate: 1500),
        _buildItem(bvid: 'BV_ZERO', reply: 0, pubdate: 500),
      ];

      sortFeedBatch(batch, ArchiveFilterType.scores);
      expect(
        batch.map((e) => e.bvid).toList(),
        ['BV_HIGH', 'BV_MID', 'BV_ZERO', 'BV_BASE_STAT', 'BV_NULL'],
      );
    });

    test('主指标相同时按 pubdate 降序，pubdate 亦相同时保持原始索引升序稳定', () {
      final batch = [
        _buildItem(bvid: 'BV_TIE_OLD', view: 1000, pubdate: 100),
        _buildItem(bvid: 'BV_TIE_NULL_1', view: 1000, pubdate: null),
        _buildItem(bvid: 'BV_TIE_SAME_A', view: 1000, pubdate: 500),
        _buildItem(bvid: 'BV_TIE_NULL_2', view: 1000, pubdate: null),
        _buildItem(bvid: 'BV_TIE_SAME_B', view: 1000, pubdate: 500),
        _buildItem(bvid: 'BV_TIE_NEW', view: 1000, pubdate: 900),
      ];

      sortFeedBatch(batch, ArchiveFilterType.click);
      expect(
        batch.map((e) => e.bvid).toList(),
        [
          'BV_TIE_NEW',
          'BV_TIE_SAME_A',
          'BV_TIE_SAME_B',
          'BV_TIE_OLD',
          'BV_TIE_NULL_1',
          'BV_TIE_NULL_2',
        ],
      );
    });
  });
}
