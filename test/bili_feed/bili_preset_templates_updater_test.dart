import 'dart:convert';
import 'dart:io';

import 'package:PiliPlus/bili_feed/core/bili_preset_templates_updater.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_preset_templates.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_rule.dart';
import 'package:PiliPlus/models/common/search/video_search_type.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

void main() {
  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp(
      'pili_preset_templates_updater_test_',
    );
    Hive.init(tempDir.path);
    GStorage.localCache = await Hive.openBox('localCache');
    GStorage.setting = await Hive.openBox('setting');
  });

  tearDownAll(() async {
    await Hive.close();
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  setUp(() async {
    await GStorage.localCache.clear();
    await GStorage.setting.clear();
    BiliPresetTemplatesUpdater.resetForTest();
  });

  group('BiliPresetTemplatesBundle 解析与兜底校验', () {
    test('schemaVersion 不匹配或 rulesVersion 为空时拒绝解析', () {
      expect(
        BiliPresetTemplatesBundle.tryParseWithFallback({
          'schemaVersion': 2,
          'rulesVersion': '2027.01.05.1',
        }),
        isNull,
      );
      expect(
        BiliPresetTemplatesBundle.tryParseWithFallback({
          'schemaVersion': 1,
          'rulesVersion': '   ',
        }),
        isNull,
      );
    });

    test('appendExcludes 去重追加防噪词，过滤非法孤立符号，非法字段安全回退', () {
      final basePets = biliFeedPresetTemplates.firstWhere(
        (t) => t.id == 'cute_pets',
      );
      final bundle = BiliPresetTemplatesBundle.tryParseWithFallback({
        'schemaVersion': 1,
        'rulesVersion': '2027.01.05.1',
        'overrides': {
          'cute_pets': {
            'appendExcludes': [
              '-新噪声热梗',
              '-#新引战标签',
              '-新噪声热梗', // 重复去重
              '-', // 孤立符号丢弃
              '-#', // 孤立符号丢弃
              '无横杠词', // 非排除词丢弃
            ],
            'minDurationMinutes': 4, // 非合法滑块刻度 -> 回退内置值
            'zoneType': 'non_existent_zone', // 非法枚举 -> 回退内置值
          },
        },
      });

      expect(bundle, isNotNull);
      expect(bundle!.changedTemplateIds, contains('cute_pets'));
      final updatedPets = bundle.templates.firstWhere(
        (t) => t.id == 'cute_pets',
      );
      expect(updatedPets.minDurationMinutes, basePets.minDurationMinutes);
      expect(updatedPets.zoneType, basePets.zoneType);
      for (final kw in updatedPets.keywords) {
        expect(kw, contains('-新噪声热梗'));
        expect(kw, contains('-#新引战标签'));
        expect(kw, isNot(contains('无横杠词')));
      }
    });

    test('extraTemplates 支持远端新增合法模板并拒绝重复 ID 或非法分类', () {
      final bundle = BiliPresetTemplatesBundle.tryParseWithFallback({
        'schemaVersion': 1,
        'rulesVersion': '2027.01.06.1',
        'extraTemplates': [
          {
            'id': 'remote_architecture_sound',
            'name': '声景',
            'description': '自然声景与城市白噪音实录',
            'category': 'lifeHealing',
            'keywords': ['自然 声景 | #声景 -助眠卖课'],
            'minDurationMinutes': 5,
            'zoneType': 'life',
          },
          {
            'id': 'cute_pets', // 重复内置 ID -> 丢弃
            'name': '重复',
            'description': '不应覆盖',
            'category': 'lifeHealing',
            'keywords': ['测试'],
          },
          {
            'id': 'bad_cat',
            'name': '坏分类',
            'description': '未知分类',
            'category': 'unknownCategory',
            'keywords': ['测试'],
          },
        ],
      });

      expect(bundle, isNotNull);
      expect(bundle!.templates.length, biliFeedPresetTemplates.length + 1);
      final added = bundle.templates.firstWhere(
        (t) => t.id == 'remote_architecture_sound',
      );
      expect(added.category, BiliFeedPresetCategory.lifeHealing);
      expect(added.minDurationMinutes, 5);
      expect(added.zoneType, VideoZoneType.life);
    });
  });

  group('BiliPresetTemplatesUpdater 竞速、缓存与防降级', () {
    String buildJson(String version, {List<String> petsExcludes = const []}) =>
        jsonEncode({
          'schemaVersion': 1,
          'rulesVersion': version,
          'updatedAt': '2027-01-05T00:00:00+08:00',
          'overrides': {
            if (petsExcludes.isNotEmpty)
              'cute_pets': {'appendExcludes': petsExcludes},
          },
        });

    test('3 源并发竞速：最快源胜出、取消慢源并立即更新 activeBiliFeedPresetTemplates', () async {
      final tokens = <String, CancelToken>{};
      final fastUrl = BiliPresetTemplatesUpdater.sources[1].url;

      BiliPresetTemplatesUpdater.debugFetcher = (
        url, {
        ifNoneMatch,
        required cancelToken,
        required timeout,
      }) async {
        tokens[url] = cancelToken;
        if (url == fastUrl) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
          return PresetTemplatesFetchResponse(
            statusCode: 200,
            body: buildJson('2027.01.05.1', petsExcludes: ['-热更测试噪声']),
            etag: '"preset-v2"',
          );
        }
        await Future<void>.delayed(const Duration(milliseconds: 300));
        return PresetTemplatesFetchResponse(
          statusCode: 200,
          body: buildJson('2027.01.05.1'),
        );
      };

      final res = await BiliPresetTemplatesUpdater.checkForUpdatesNow();
      expect(res.status, PresetTemplatesCheckStatus.updated);
      expect(res.version, '2027.01.05.1');
      expect(res.sourceName, BiliPresetTemplatesUpdater.sources[1].name);
      expect(res.changedTemplateIds, contains('cute_pets'));
      expect(BiliPresetTemplatesUpdater.isUsingCachedRules, isTrue);

      final activePets = activeBiliFeedPresetTemplates.firstWhere(
        (t) => t.id == 'cute_pets',
      );
      expect(activePets.keywords.first, contains('-热更测试噪声'));
      // 内置编译期常量保持不变
      final builtinPets = biliFeedPresetTemplates.firstWhere(
        (t) => t.id == 'cute_pets',
      );
      expect(builtinPets.keywords.first, isNot(contains('-热更测试噪声')));

      final cancelled = tokens.entries
          .where((e) => e.value.isCancelled)
          .map((e) => e.key)
          .toList();
      expect(cancelled.length, 2);
      expect(cancelled, isNot(contains(fastUrl)));
    });

    test('支持 ETag 304 零正文流量确认最新与冷启动缓存加载', () async {
      BiliPresetTemplatesUpdater.debugFetcher = (
        url, {
        ifNoneMatch,
        required cancelToken,
        required timeout,
      }) async {
        return PresetTemplatesFetchResponse(
          statusCode: 200,
          body: buildJson('2027.01.08.1', petsExcludes: ['-缓存防噪词']),
          etag: '"etag-08"',
        );
      };
      await BiliPresetTemplatesUpdater.checkForUpdatesNow();

      // 模拟重启冷启动
      BiliPresetTemplatesUpdater.resetForTest();
      BiliPresetTemplatesUpdater.init(triggerBackgroundFetch: false);
      expect(BiliPresetTemplatesUpdater.activeVersion, '2027.01.08.1');
      expect(BiliPresetTemplatesUpdater.isUsingCachedRules, isTrue);

      String? capturedEtag;
      BiliPresetTemplatesUpdater.debugFetcher = (
        url, {
        ifNoneMatch,
        required cancelToken,
        required timeout,
      }) async {
        capturedEtag = ifNoneMatch;
        return const PresetTemplatesFetchResponse(statusCode: 304);
      };
      final checkRes = await BiliPresetTemplatesUpdater.checkForUpdatesNow();
      expect(capturedEtag, '"etag-08"');
      expect(checkRes.status, PresetTemplatesCheckStatus.alreadyLatest);
      expect(checkRes.version, '2027.01.08.1');
    });

    test('滞后 CDN 返回低版本时不降级覆盖', () async {
      BiliPresetTemplatesUpdater.debugFetcher = (
        url, {
        ifNoneMatch,
        required cancelToken,
        required timeout,
      }) async {
        return PresetTemplatesFetchResponse(
          statusCode: 200,
          body: buildJson('2026.01.01.1', petsExcludes: ['-旧词']),
        );
      };

      final res = await BiliPresetTemplatesUpdater.checkForUpdatesNow();
      expect(res.status, PresetTemplatesCheckStatus.alreadyLatest);
      expect(
        BiliPresetTemplatesUpdater.activeVersion,
        builtinPresetTemplatesVersion,
      );
      expect(BiliPresetTemplatesUpdater.isUsingCachedRules, isFalse);
    });
  });

  group('已添加预设频道的防噪规则按需同步', () {
    test('仅更新预设规则词，保留用户自定义规则、开关与翻页进度', () async {
      final basePets = biliFeedPresetTemplates.firstWhere(
        (t) => t.id == 'cute_pets',
      );
      final chId = '1798867200000_${basePets.id}';
      final channel = basePets.buildChannel(id: chId, order: 0);
      final initialPresetRules = basePets.buildRules(chId);
      // 用户关闭了第 2 条预设规则、保留了翻页进度，并手动新增了 1 条自定义规则
      final userRules = <BiliFeedRule>[
        BiliFeedRule(
          id: initialPresetRules[0].id,
          keyword: initialPresetRules[0].keyword,
          enabled: true,
          order: 0,
          currentPage: 4,
        ),
        BiliFeedRule(
          id: initialPresetRules[1].id,
          keyword: initialPresetRules[1].keyword,
          enabled: false,
          order: 1,
          currentPage: 2,
        ),
        ...initialPresetRules.skip(2),
        BiliFeedRule(
          id: 'custom_user_cat_rule',
          keyword: '布偶猫 治愈',
          enabled: true,
          order: 99,
          currentPage: 3,
        ),
      ];
      await BiliFeedStorage.saveRules(userRules, channelId: chId);

      // 热更新为萌宠追加新防噪词
      final bundle = BiliPresetTemplatesBundle.tryParseWithFallback({
        'schemaVersion': 1,
        'rulesVersion': '2027.01.10.1',
        'overrides': {
          'cute_pets': {
            'appendExcludes': ['-新增热门垃圾词'],
          },
        },
      })!;
      setActiveBiliFeedPresetTemplates(bundle.templates);

      final outdated = BiliPresetTemplatesUpdater.findOutdatedChannels(
        channels: [channel],
        channelRules: {chId: BiliFeedStorage.getRules(channelId: chId)},
      );
      expect(outdated.length, 1);
      expect(outdated.first.channel.id, chId);

      final syncRes =
          await BiliPresetTemplatesUpdater.syncChannelsWithActiveTemplates(
            channels: [channel],
          );
      expect(syncRes.updatedChannelCount, 1);
      expect(syncRes.updatedRuleCount, initialPresetRules.length);

      final synced = BiliFeedStorage.getRules(channelId: chId);
      expect(synced.length, initialPresetRules.length + 1);
      // 预设规则获得新防噪词且保留用户开关和页码
      expect(synced[0].keyword, contains('-新增热门垃圾词'));
      expect(synced[0].currentPage, 4);
      expect(synced[1].keyword, contains('-新增热门垃圾词'));
      expect(synced[1].enabled, isFalse);
      expect(synced[1].currentPage, 2);
      // 自定义规则原封不动保留
      final custom = synced.firstWhere((r) => r.id == 'custom_user_cat_rule');
      expect(custom.keyword, '布偶猫 治愈');
      expect(custom.currentPage, 3);
      // 同步完成后不再检测为过期
      expect(
        BiliPresetTemplatesUpdater.findOutdatedChannels(
          channels: [channel],
          channelRules: {chId: synced},
        ),
        isEmpty,
      );
    });
  });
}
