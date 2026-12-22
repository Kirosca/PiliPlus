import 'dart:io';

import 'package:PiliPlus/bili_feed/core/bili_feed_cache_store.dart';
import 'package:PiliPlus/bili_feed/core/bili_feed_request_scheduler.dart';
import 'package:PiliPlus/bili_feed/core/bili_history_progress_service.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_channel.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_rule.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_video_item.dart';
import 'package:PiliPlus/bili_feed/page/bili_feed_controller.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';

void main() {
  late Directory tempDir;

  BiliFeedVideoItemModel item(String title, {String? bvid}) =>
      BiliFeedVideoItemModel(
        title: title,
        bvid: bvid,
        owner: BiliFeedOwner(mid: 1, name: 'UP'),
      );

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('piliplus-feed-cache-');
    Hive.init(tempDir.path);
    GStorage.regAdapter();
    GStorage.setting = await Hive.openBox('setting');
    GStorage.localCache = await Hive.openBox('localCache');
    BiliHistoryProgressService.instance.debugMidProvider = () => null;
    BiliFeedCacheStore.instance.debugDirectoryProvider = () async => tempDir;
  });

  setUp(() async {
    await GStorage.setting.clear();
    await GStorage.localCache.clear();
  });

  tearDownAll(() async {
    BiliFeedCacheStore.instance.resetForTest();
    BiliHistoryProgressService.instance.resetForTest();
    await Hive.close();
    await tempDir.delete(recursive: true);
  });

  test('旧版 setting 数据仍可读取', () async {
    await GStorage.setting.put(
      SettingBoxKey.curatedFeedLastData,
      [item('旧缓存').toJson()],
    );

    final items = BiliFeedStorage.getLastFeedItems();
    expect(items, hasLength(1));
    expect(items.single.title, '旧缓存');
  });

  test('保存后写入 localCache 并清理 setting 残留', () async {
    await BiliFeedStorage.saveLastFeedItems([item('新缓存', bvid: 'BV1')]);

    expect(
      GStorage.localCache.containsKey(SettingBoxKey.curatedFeedLastData),
      isTrue,
    );
    expect(
      GStorage.setting.containsKey(SettingBoxKey.curatedFeedLastData),
      isFalse,
    );

    final items = BiliFeedStorage.getLastFeedItems();
    expect(items, hasLength(1));
    expect(items.single.bvid, 'BV1');
  });

  test('localCache 为空列表时回退读取旧 setting 数据', () async {
    await GStorage.localCache.put(SettingBoxKey.curatedFeedLastData, []);
    await GStorage.setting.put(
      SettingBoxKey.curatedFeedLastData,
      [item('回退缓存').toJson()],
    );

    final items = BiliFeedStorage.getLastFeedItems();
    expect(items, hasLength(1));
    expect(items.single.title, '回退缓存');
  });

  test('仅保留最近 100 条', () async {
    final many = List.generate(120, (i) => item('视频$i', bvid: 'BV$i'));
    await BiliFeedStorage.saveLastFeedItems(many);

    final raw = GStorage.localCache.get(SettingBoxKey.curatedFeedLastData);
    expect(raw, isA<List>());
    expect((raw as List), hasLength(100));
  });

  test('清空时同时清理 localCache 与 setting', () async {
    await GStorage.localCache.put(
      SettingBoxKey.curatedFeedLastData,
      [item('local').toJson()],
    );
    await GStorage.setting.put(
      SettingBoxKey.curatedFeedLastData,
      [item('setting').toJson()],
    );

    await BiliFeedStorage.clearLastFeedItems();

    expect(
      GStorage.localCache.containsKey(SettingBoxKey.curatedFeedLastData),
      isFalse,
    );
    expect(
      GStorage.setting.containsKey(SettingBoxKey.curatedFeedLastData),
      isFalse,
    );
  });

  test('deleteChannelData 同步清理 localCache 中的孤儿视频缓存', () async {
    const channelId = 'ch_orphan';
    await BiliFeedStorage.saveRules(
      [BiliFeedRule(id: 'r1', keyword: 'Flutter')],
      channelId: channelId,
    );
    await BiliFeedStorage.saveLastFeedItems(
      [item('孤儿视频', bvid: 'BV_ORPHAN')],
      channelId: channelId,
    );

    expect(
      BiliFeedStorage.getLastFeedItems(channelId: channelId),
      hasLength(1),
    );

    await BiliFeedStorage.deleteChannelData(channelId);

    expect(
      BiliFeedStorage.getLastFeedItems(channelId: channelId),
      isEmpty,
    );
    expect(
      GStorage.localCache.containsKey(
        '${SettingBoxKey.curatedFeedLastData}_$channelId',
      ),
      isFalse,
    );
  });

  test('BiliFeedCacheStore 独立文件可完整保存超过 100 条列表与未展示库存 buffer', () async {
    const channelId = 'ch_full_store';
    final manyItems = List.generate(
      250,
      (i) => item('已展示视频$i', bvid: 'BV_SHOW_$i'),
    );
    final rule1Buf = List.generate(
      17,
      (i) => item('库存视频$i', bvid: 'BV_BUF_$i'),
    );

    await BiliFeedCacheStore.instance.saveNow(
      channelId: channelId,
      items: manyItems,
      buffers: {'rule_1': rule1Buf},
      maxItems: 1000,
    );

    final loaded = await BiliFeedCacheStore.instance.load(channelId);
    expect(loaded, isNotNull);
    expect(loaded!.items, hasLength(250));
    expect(loaded.items.last.bvid, 'BV_SHOW_249');
    expect(loaded.buffers['rule_1'], hasLength(17));
    expect(loaded.buffers['rule_1']!.first.bvid, 'BV_BUF_0');

    // deleteChannelData 同步清理独立文件
    await BiliFeedStorage.deleteChannelData(channelId);
    final afterDelete = await BiliFeedCacheStore.instance.load(channelId);
    expect(afterDelete, isNull);
  });

  test('BiliFeedController 冷启动先秒开 Hive 100 条，再无缝水合完整列表与规则库存 buffer', () async {
    const channelId = 'ch_hydrate';
    BiliFeedRequestScheduler.instance.cancelAll();
    Get.reset();
    await BiliFeedStorage.saveChannels([
      BiliFeedChannel(id: channelId, name: '水合测试', enabled: true, order: 0),
    ]);
    await BiliFeedStorage.saveRules(
      [BiliFeedRule(id: 'rule_a', keyword: 'Dart', enabled: true, order: 0)],
      channelId: channelId,
    );

    final allItems = List.generate(
      180,
      (i) => item('视频$i', bvid: 'BV_H_$i'),
    );
    final savedBuf = List.generate(
      12,
      (i) => item('待展示库存$i', bvid: 'BV_STOCK_$i'),
    );
    // Hive 仅保存前 100 条；独立文件保存全部 180 条 + 12 条库存 buffer
    await BiliFeedStorage.saveLastFeedItems(allItems, channelId: channelId);
    await BiliFeedCacheStore.instance.saveNow(
      channelId: channelId,
      items: allItems,
      buffers: {'rule_a': savedBuf},
      maxItems: 1000,
    );

    final controller = BiliFeedController(channelId: channelId)..onInit();
    // 同步首帧立即展示前 100 条
    expect(controller.items, hasLength(100));

    // 等待异步水合完成：完整恢复 180 条 + 12 条未展示库存 buffer
    await controller.debugDiskHydrationFuture;
    expect(controller.items, hasLength(180));
    expect(controller.items.last.bvid, 'BV_H_179');
    expect(controller.debugWorkerBufferCounts['rule_a'], 12);

    controller.onClose();
    await BiliFeedCacheStore.instance.delete(channelId);
    BiliFeedRequestScheduler.instance.cancelAll();
    Get.reset();
  });
}
