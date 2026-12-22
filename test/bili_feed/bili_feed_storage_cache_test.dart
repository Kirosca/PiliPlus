import 'dart:io';

import 'package:PiliPlus/bili_feed/model/bili_feed_rule.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_video_item.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:flutter_test/flutter_test.dart';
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
  });

  setUp(() async {
    await GStorage.setting.clear();
    await GStorage.localCache.clear();
  });

  tearDownAll(() async {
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
}
