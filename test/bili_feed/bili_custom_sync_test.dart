import 'dart:convert';
import 'dart:io';

import 'package:PiliPlus/bili_feed/core/bili_custom_sync.dart';
import 'package:PiliPlus/bili_feed/core/bili_history_progress_service.dart';
import 'package:PiliPlus/bili_feed/core/bili_video_blacklist_service.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_channel.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_rule.dart';
import 'package:PiliPlus/bili_feed/page/bili_feed_controller.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('bili_custom_sync_test_');
    Hive.init(tempDir.path);
    GStorage.setting = await Hive.openBox('setting');
    GStorage.video = await Hive.openBox('video');
    GStorage.localCache = await Hive.openBox('localCache');
    BiliHistoryProgressService.instance.debugMidProvider = () => null;
  });

  setUp(() async {
    await GStorage.setting.clear();
    await GStorage.video.clear();
    await GStorage.localCache.clear();
    BiliVideoBlacklistService.reload();
  });

  tearDownAll(() async {
    BiliHistoryProgressService.instance.resetForTest();
    await Hive.close();
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('全量配置导出导入与旧备份向下兼容', () {
    test('exportAllSettings 与 importAllSettings 完整保留选推频道、黑名单与定制开关并即时重载内存', () async {
      await GStorage.setting.putAll({
        SettingBoxKey.curatedFeedChannels: [
          {'id': 'default', 'name': '选推', 'enabled': true, 'order': 0},
          {'id': 'ch_ai', 'name': 'AI前沿', 'enabled': true, 'order': 1},
        ],
        SettingBoxKey.curatedFeedRules: ['@影视飓风'],
        '${SettingBoxKey.curatedFeedRules}_ch_ai': ['LLM', 'Agent'],
        SettingBoxKey.qualityBadgeEnabled: false,
        SettingBoxKey.showHistoryProgress: false,
      });
      await GStorage.video.put(VideoBoxKey.playSpeedDefault, 1.25);
      await BiliVideoBlacklistService.add('BV1SYNC00001', title: '测试拉黑');

      final exported = GStorage.exportAllSettings();

      // 模拟在另一台设备清空后恢复
      await GStorage.setting.clear();
      await GStorage.video.clear();
      BiliVideoBlacklistService.reload();
      expect(BiliVideoBlacklistService.isBlacklisted('BV1SYNC00001'), isFalse);

      await GStorage.importAllSettings(exported);

      expect(
        GStorage.setting.get('${SettingBoxKey.curatedFeedRules}_ch_ai'),
        ['LLM', 'Agent'],
      );
      expect(GStorage.setting.get(SettingBoxKey.qualityBadgeEnabled), isFalse);
      expect(GStorage.setting.get(SettingBoxKey.showHistoryProgress), isFalse);
      expect(GStorage.video.get(VideoBoxKey.playSpeedDefault), 1.25);
      // 无需重启，单视频黑名单内存集已自动重载生效
      expect(BiliVideoBlacklistService.isBlacklisted('BV1SYNC00001'), isTrue);
    });

    test('向下兼容旧版备份 JSON（不含新定制键或缺失 video 节点时不崩溃且正常恢复）', () async {
      final legacyJson = jsonEncode({
        'setting': {
          SettingBoxKey.defaultTextScale: 1.15,
          SettingBoxKey.blacklistedBvids: jsonEncode([
            {'bvid': 'BV1LEGACY999', 'title': '旧备份黑名单', 'addedAt': 1700000000},
          ]),
        },
      });

      await GStorage.video.put(VideoBoxKey.playSpeedDefault, 1.5);
      await GStorage.importAllSettings(legacyJson);

      expect(GStorage.setting.get(SettingBoxKey.defaultTextScale), 1.15);
      expect(GStorage.video.get(VideoBoxKey.playSpeedDefault), 1.5);
      expect(BiliVideoBlacklistService.isBlacklisted('BV1LEGACY999'), isTrue);
    });

    test('reloadRuntimeState 标记已注册选推频道控制器需要重载', () async {
      Get.reset();
      await BiliFeedStorage.saveChannels([
        BiliFeedChannel(
          id: 'ch_sync',
          name: '同步频道',
          enabled: true,
          order: 0,
        ),
      ]);
      final controller = BiliFeedController(channelId: 'ch_sync');
      Get.put<BiliFeedController>(controller, tag: 'curated_ch_sync');
      expect(controller.needReload, isFalse);

      BiliCustomSync.reloadRuntimeState();
      expect(controller.needReload, isTrue);

      Get.reset();
    });
  });
}
