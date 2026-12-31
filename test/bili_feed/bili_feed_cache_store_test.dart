import 'dart:io';

import 'package:PiliPlus/bili_feed/core/bili_custom_sync.dart';
import 'package:PiliPlus/bili_feed/core/bili_export_service.dart';
import 'package:PiliPlus/bili_feed/core/bili_feed_cache_store.dart';
import 'package:PiliPlus/bili_feed/core/bili_history_progress_service.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_channel.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_rule.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_video_item.dart';
import 'package:PiliPlus/models/common/search/video_search_type.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory tempDir;

  BiliFeedVideoItemModel makeVideo(String bvid, {String title = '测试视频'}) =>
      BiliFeedVideoItemModel(
        title: title,
        bvid: bvid,
        aid: 100,
        duration: 120,
        owner: BiliFeedOwner(mid: 1, name: 'UP'),
        stat: BiliFeedStat(view: 1000, like: 50),
      );

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('piliplus-cache-audit-');
    Hive.init(tempDir.path);
    GStorage.regAdapter();
    GStorage.setting = await Hive.openBox('setting');
    GStorage.localCache = await Hive.openBox('localCache');
    BiliHistoryProgressService.instance.debugMidProvider = () => null;
  });

  setUp(() async {
    Get.reset();
    await GStorage.setting.clear();
    await GStorage.localCache.clear();
    BiliFeedCacheStore.instance.resetForTest();
    BiliFeedCacheStore.instance.debugDirectoryProvider = () async => tempDir;
    final cacheDir = Directory(p.join(tempDir.path, 'bili_feed_cache'));
    if (cacheDir.existsSync()) {
      await cacheDir.delete(recursive: true);
    }
  });

  tearDownAll(() async {
    BiliFeedCacheStore.instance.resetForTest();
    BiliHistoryProgressService.instance.resetForTest();
    await Hive.close();
    if (tempDir.existsSync()) {
      try {
        await tempDir.delete(recursive: true);
      } catch (_) {}
    }
  });

  group('BiliFeedCacheStore 并发队列、安全文件名与清理', () {
    test('_writeQueues 在 saveNow / flushChannel / delete 完成后正确释放，无内存泄漏', () async {
      final store = BiliFeedCacheStore.instance;
      await store.saveNow(
        channelId: 'ch_a',
        items: [makeVideo('BV1')],
        buffers: const {},
      );
      expect(store.debugWriteQueueLength, 0);

      store.scheduleSave(
        channelId: 'ch_b',
        items: [makeVideo('BV2')],
        buffers: const {},
      );
      await store.flushChannel('ch_b');
      expect(store.debugWriteQueueLength, 0);

      await store.delete('ch_a');
      await store.delete('ch_b');
      expect(store.debugWriteQueueLength, 0);
    });

    test('load() 等待在途 flushChannel 与 delete 完成，不读到旧盘或待删数据', () async {
      final store = BiliFeedCacheStore.instance;
      await store.saveNow(
        channelId: 'ch_race',
        items: [makeVideo('BV_OLD')],
        buffers: const {},
      );

      // 发起删除后立即并发 load：应等待删除完成并返回 null
      final deleteFuture = store.delete('ch_race');
      final loadedAfterDelete = await store.load('ch_race');
      await deleteFuture;
      expect(loadedAfterDelete, isNull);

      // 发起写入后立即并发 load：应等待写入完成并返回最新快照
      final saveFuture = store.saveNow(
        channelId: 'ch_race',
        items: [makeVideo('BV_NEW')],
        buffers: const {},
      );
      final loadedAfterSave = await store.load('ch_race');
      await saveFuture;
      expect(loadedAfterSave, isNotNull);
      expect(loadedAfterSave!.items.single.bvid, 'BV_NEW');
      expect(store.debugWriteQueueLength, 0);
    });

    test('非 ASCII 或含特殊字符的频道 ID 不发生文件名冲突，且兼容原 ASCII 文件名', () async {
      final store = BiliFeedCacheStore.instance;
      expect(store.debugSafeFileName('default'), 'default');
      expect(store.debugSafeFileName('ch_123-abc'), 'ch_123-abc');
      expect(
        store.debugSafeFileName('科技'),
        isNot(store.debugSafeFileName('音乐')),
      );
      expect(
        store.debugSafeFileName('ch/1'),
        isNot(store.debugSafeFileName('ch:1')),
      );

      await store.saveNow(
        channelId: '科技',
        items: [makeVideo('BV_TECH')],
        buffers: const {},
      );
      await store.saveNow(
        channelId: '音乐',
        items: [makeVideo('BV_MUSIC')],
        buffers: const {},
      );

      expect((await store.load('科技'))!.items.single.bvid, 'BV_TECH');
      expect((await store.load('音乐'))!.items.single.bvid, 'BV_MUSIC');
    });

    test('pruneExcept 与 clearAll 正确清理孤儿磁盘缓存及未落盘任务', () async {
      final store = BiliFeedCacheStore.instance;
      await store.saveNow(
        channelId: 'keep_1',
        items: [makeVideo('BV_KEEP')],
        buffers: const {},
      );
      await store.saveNow(
        channelId: 'orphan_1',
        items: [makeVideo('BV_ORPHAN')],
        buffers: const {},
      );
      store.scheduleSave(
        channelId: 'orphan_pending',
        items: [makeVideo('BV_PENDING')],
        buffers: const {},
      );

      await store.pruneExcept({'keep_1'});
      expect((await store.load('keep_1'))!.items.single.bvid, 'BV_KEEP');
      expect(await store.load('orphan_1'), isNull);
      expect(await store.load('orphan_pending'), isNull);

      await store.clearAll();
      expect(await store.load('keep_1'), isNull);
    });

    test('clearLastFeedItems 在未 await 时立即同步挂载磁盘删除屏障，并发 load 不读到旧盘数据', () async {
      await BiliFeedStorage.saveLastFeedItems(
        [makeVideo('BV_HIVE_STALE')],
        channelId: 'ch_clear_barrier',
      );
      await BiliFeedCacheStore.instance.saveNow(
        channelId: 'ch_clear_barrier',
        items: [makeVideo('BV_DISK_STALE')],
        buffers: const {},
      );

      final clearFuture = BiliFeedStorage.clearLastFeedItems(
        channelId: 'ch_clear_barrier',
      );
      // 未等待 clearLastFeedItems 完成前立即并发 load：应等待删除完成并返回 null
      expect(await BiliFeedCacheStore.instance.load('ch_clear_barrier'), isNull);
      await clearFuture;
      expect(
        BiliFeedStorage.getLastFeedItems(channelId: 'ch_clear_barrier'),
        isEmpty,
      );
    });
  });

  group('BiliCustomSync 与 Hive/磁盘缓存一致性', () {
    test('reloadRuntimeState 无条件清空同指纹频道缓存与已移除频道孤儿缓存，并保留同步页码', () async {
      final chDefault = BiliFeedChannel(id: 'default', name: '选推', order: 0);
      await BiliFeedStorage.saveChannels([chDefault]);
      await BiliFeedStorage.saveRules([
        BiliFeedRule(id: 'r1', keyword: 'Python', currentPage: 7, order: 0),
      ]);
      // 模拟同指纹旧缓存（规则已在备份中变更）与已移除频道的孤儿缓存
      await BiliFeedStorage.saveLastFeedItems(
        [makeVideo('BV_OLD_RUST')],
        channelId: 'default',
        configFingerprint: chDefault.configFingerprint,
      );
      await BiliFeedCacheStore.instance.saveNow(
        channelId: 'default',
        items: [makeVideo('BV_OLD_RUST_DISK')],
        buffers: const {},
        configFingerprint: chDefault.configFingerprint,
      );
      await BiliFeedStorage.saveLastFeedItems(
        [makeVideo('BV_REMOVED_CH')],
        channelId: 'removed_ch',
      );
      await BiliFeedCacheStore.instance.saveNow(
        channelId: 'removed_ch',
        items: [makeVideo('BV_REMOVED_CH_DISK')],
        buffers: const {},
      );

      BiliCustomSync.reloadRuntimeState();
      // 即使立即调用 load，也会等待 clearAll 完成后返回 null
      expect(await BiliFeedCacheStore.instance.load('default'), isNull);
      expect(await BiliFeedCacheStore.instance.load('removed_ch'), isNull);
      expect(BiliFeedStorage.getLastFeedItems(channelId: 'default'), isEmpty);
      expect(
        BiliFeedStorage.getLastFeedItems(channelId: 'removed_ch'),
        isEmpty,
      );
      expect(
        GStorage.localCache.containsKey(
          '${SettingBoxKey.curatedFeedLastData}_removed_ch_fp',
        ),
        isFalse,
      );
      // 保留备份恢复的规则分页进度，不因本机旧缓存指纹不同而误归零
      expect(BiliFeedStorage.getRules().single.currentPage, 7);
    });

    test('isCacheFingerprintStale 对无指纹旧缓存仅放行完全默认关键词频道', () {
      final defaultCh = BiliFeedChannel(id: 'default', name: '选推');
      expect(
        BiliFeedStorage.isCacheFingerprintStale(
          savedFingerprint: null,
          expectedFingerprint: defaultCh.configFingerprint,
        ),
        isFalse,
      );

      final syntaxOffCh = BiliFeedChannel(
        id: 'c1',
        name: '无语法',
        useFilterSyntax: false,
      );
      expect(
        BiliFeedStorage.isCacheFingerprintStale(
          savedFingerprint: null,
          expectedFingerprint: syntaxOffCh.configFingerprint,
        ),
        isTrue,
      );

      final filteredCh = BiliFeedChannel(
        id: 'c2',
        name: '分区',
        zoneTypeName: VideoZoneType.tech.name,
      );
      expect(
        BiliFeedStorage.isCacheFingerprintStale(
          savedFingerprint: null,
          expectedFingerprint: filteredCh.configFingerprint,
        ),
        isTrue,
      );
    });

    test('getLastFeedItems 隔离单条损坏缓存，BiliFeedVideoItemModel 容忍数值类型转换', () async {
      await GStorage.localCache.put(SettingBoxKey.curatedFeedLastData, [
        'not_a_map',
        {
          'title': '类型容错视频',
          'bvid': 'BV_OK',
          'aid': '12345',
          'duration': 60.0,
          'owner': {'mid': '99', 'name': '作者'},
          'stat': {'view': '500', 'like': 12.0},
        },
        {
          'title': '非法嵌套',
          'bvid': 'BV_OK2',
          'owner': 'broken_owner',
          'stat': 123,
        },
      ]);

      final items = BiliFeedStorage.getLastFeedItems();
      expect(items, hasLength(2));
      expect(items[0].aid, 12345);
      expect(items[0].duration, 60);
      expect(items[0].owner.mid, 99);
      expect(items[0].stat.view, 500);
      expect(items[1].bvid, 'BV_OK2');
    });
  });

  group('单频道/全频道导入导出与默认规则一次性迁移', () {
    test('单频道导出导入完整保留 useFilterSyntax / onlyCuratedQuality 并归零 currentPage', () async {
      final srcCh = BiliFeedChannel(
        id: 'kw_src',
        name: '源频道',
        useFilterSyntax: false,
        onlyCuratedQuality: true,
        order: 0,
      );
      final dstCh = BiliFeedChannel(
        id: 'kw_dst',
        name: '目标',
        useFilterSyntax: true,
        onlyCuratedQuality: false,
        order: 1,
      );
      await BiliFeedStorage.saveChannels([srcCh, dstCh]);
      await BiliFeedStorage.saveRules([
        BiliFeedRule(id: 'r1', keyword: 'Flutter', currentPage: 12, order: 0),
      ], channelId: srcCh.id);

      final exportedData = BiliFeedStorage.exportSingleChannelData(
        channelId: srcCh.id,
      );
      final res = await BiliFeedStorage.importSingleChannelData(
        exportedData,
        channelId: dstCh.id,
      );
      expect(res.useFilterSyntax, isFalse);
      expect(res.onlyCuratedQuality, isTrue);
      expect(res.rules.single.currentPage, 1);

      final updatedDst = BiliFeedStorage.getChannel(dstCh.id)!;
      expect(updatedDst.filterSyntaxEnabled, isFalse);
      expect(updatedDst.curatedOnlyEnabled, isTrue);

      // 同样验证 exportSingleChannelPackage 格式往返
      final pkg = BiliFeedStorage.exportSingleChannelPackage(srcCh.id);
      await BiliFeedStorage.saveChannels([
        srcCh,
        BiliFeedChannel(
          id: 'kw_dst',
          name: '目标',
          useFilterSyntax: true,
          onlyCuratedQuality: false,
          order: 1,
        ),
      ]);
      final pkgRes = await BiliFeedStorage.importSingleChannelData(
        pkg,
        channelId: dstCh.id,
      );
      expect(pkgRes.useFilterSyntax, isFalse);
      expect(pkgRes.onlyCuratedQuality, isTrue);
      expect(pkgRes.rules.single.currentPage, 1);
      expect(BiliFeedStorage.getChannel(dstCh.id)!.filterSyntaxEnabled, isFalse);
      expect(BiliFeedStorage.getChannel(dstCh.id)!.curatedOnlyEnabled, isTrue);
    });

    test('importAllChannelsData 拦截误导入的规则数组/空对象并自动清理被移除旧频道孤儿数据', () async {
      final origCh = BiliFeedChannel(id: 'old_ch', name: '保留原', order: 0);
      await BiliFeedStorage.saveChannels([origCh]);
      await BiliFeedStorage.saveRules([
        BiliFeedRule(id: 'r_old', keyword: '旧规则', order: 0),
      ], channelId: 'old_ch');
      await BiliFeedStorage.saveLastFeedItems(
        [makeVideo('BV_OLD_CH')],
        channelId: 'old_ch',
      );
      await BiliFeedCacheStore.instance.saveNow(
        channelId: 'old_ch',
        items: [makeVideo('BV_OLD_CH_DISK')],
        buffers: const {},
      );

      // 误导入旧版单频道规则数组 -> 拒绝且不破坏原频道
      await expectLater(
        () => BiliFeedStorage.importAllChannelsData([
          {'id': 'r1', 'keyword': 'Flutter'},
          {'id': 'r2', 'keyword': 'Dart'},
        ]),
        throwsA(isA<String>()),
      );
      // 误导入空对象数组 -> 拒绝且不破坏原频道
      await expectLater(
        () => BiliFeedStorage.importAllChannelsData([<String, dynamic>{}]),
        throwsA(isA<String>()),
      );
      expect(BiliFeedStorage.getChannels().single.id, 'old_ch');

      // 合法全频道导入 -> 同步清理被移除旧频道的 Hive 规则/缓存与磁盘缓存
      final imported = await BiliFeedStorage.importAllChannelsData([
        {
          'channel': {'id': 'new_ch', 'name': '新频道'},
          'rules': [
            {'id': 'r_new', 'keyword': 'AI'},
          ],
        },
      ]);
      expect(imported.single.id, 'new_ch');
      expect(
        GStorage.setting.containsKey('${SettingBoxKey.curatedFeedRules}_old_ch'),
        isFalse,
      );
      expect(
        BiliFeedStorage.getLastFeedItems(channelId: 'old_ch'),
        isEmpty,
      );
      expect(await BiliFeedCacheStore.instance.load('old_ch'), isNull);
    });

    test('default 频道旧版迁移仅执行一次（v4Defaults 可命中），后续允许用户添加同名规则或清空规则', () async {
      // 1. 模拟旧版 v4Defaults（无迁移版本号）：应整体迁移为当前默认词条
      await GStorage.setting.put(SettingBoxKey.curatedFeedRules, [
        {'id': '1', 'keyword': 'TED演讲', 'order': 0},
        {'id': '2', 'keyword': '余华 #余华', 'order': 1},
        {'id': '3', 'keyword': '@影视飓风', 'order': 2},
      ]);
      final migrated = BiliFeedStorage.getRules();
      expect(
        migrated.map((r) => r.keyword).toList(),
        BiliFeedStorage.defaultKeywords,
      );

      // 2. 迁移完成后，用户主动添加曾被迁移过的关键词不再被删除或改写
      await BiliFeedStorage.saveRules([
        BiliFeedRule(id: 'u1', keyword: '八极拳', order: 0),
        BiliFeedRule(id: 'u2', keyword: '@渗透之c君', order: 1),
        BiliFeedRule(id: 'u3', keyword: 'TED演讲', order: 2),
      ]);
      final custom = BiliFeedStorage.getRules();
      expect(
        custom.map((r) => r.keyword).toList(),
        ['八极拳', '@渗透之c君', 'TED演讲'],
      );

      // 3. 用户主动清空默认频道规则后，不再复活默认词条
      await BiliFeedStorage.saveRules(const []);
      expect(BiliFeedStorage.getRules(), isEmpty);
    });
  });

  group('BiliExportService.sanitizeFileName 跨平台文件名安全', () {
    test('按字形簇截断不拆断 Emoji 代理对，过滤控制字符并转义 Windows 保留设备名', () {
      // 119 个 'a' + 1 个双 UTF-16 码元 Emoji + 后续字符 -> 应完整保留 120 字形簇而不产生孤立代理项
      final longWithEmoji = '${'a' * 119}🚀🌟额外字符';
      final sanitized = BiliExportService.sanitizeFileName(longWithEmoji);
      expect(sanitized, '${'a' * 119}🚀');
      expect(sanitized.runes.every((r) => r < 0xD800 || r > 0xDFFF), isTrue);

      // 控制字符替换与尾随点号清理
      expect(
        BiliExportService.sanitizeFileName('hello\x00\x1fworld...'),
        'hello__world',
      );

      // Windows 保留设备名转义
      expect(BiliExportService.sanitizeFileName('CON'), '_CON');
      expect(BiliExportService.sanitizeFileName('nul.txt'), '_nul.txt');
      expect(BiliExportService.sanitizeFileName('com1'), '_com1');
      expect(BiliExportService.sanitizeFileName('LPT9'), '_LPT9');
    });
  });
}
