import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:PiliPlus/bili_feed/core/bili_quality_rules_config.dart';
import 'package:PiliPlus/bili_feed/core/bili_quality_rules_updater.dart';
import 'package:PiliPlus/bili_feed/core/bili_quality_scoring.dart';
import 'package:PiliPlus/bili_feed/page/bili_quality_setting_view.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

void main() {
  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('pili_quality_rules_test_');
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
    BiliQualityRulesUpdater.resetForTest();
  });

  group('BiliQualityRulesConfig 解析与兜底校验', () {
    test('compareQualityRulesVersion 正确比较分段数字版本号', () {
      expect(compareQualityRulesVersion('2026.12.22.1', '2026.12.13.1'), greaterThan(0));
      expect(compareQualityRulesVersion('2026.12.13.1', '2026.12.13.1'), 0);
      expect(compareQualityRulesVersion('2026.12.12.9', '2026.12.13.1'), lessThan(0));
      expect(compareQualityRulesVersion('2027.1.1', '2026.12.31.9'), greaterThan(0));
    });

    test('schemaVersion 不匹配或缺失 rulesVersion 时拒绝解析', () {
      expect(
        BiliQualityRulesConfig.tryParseWithFallback({
          'schemaVersion': 2,
          'rulesVersion': '2026.12.22.1',
        }),
        isNull,
      );
      expect(
        BiliQualityRulesConfig.tryParseWithFallback({
          'schemaVersion': 1,
          'rulesVersion': '   ',
        }),
        isNull,
      );
    });

    test('异常数值字段与非法正则安全回退至内置默认值', () {
      final parsed = BiliQualityRulesConfig.tryParseWithFallback({
        'schemaVersion': 1,
        'rulesVersion': '2026.12.22.1',
        'metrics': {
          'durBaseMinutes': -5, // 非法负数 -> 回退 5.0
          'durFactorMin': 3.0, // min > max -> 整对回退 0.4..2.0
          'durFactorMax': 1.0,
          'playFactorThreshold': 60000, // 合法值保留
        },
        'zones': {
          'hardcoreBoost': {'source': '[unclosed_regex', 'flags': ''},
          'entertainment': {'source': '自定义娱乐', 'flags': 'i'},
        },
        'bonuses': {
          'tripleFull': {'delta': 5, 'minLikeRatio': 'bad_type'},
        },
      });

      expect(parsed, isNotNull);
      expect(parsed!.metrics.durBaseMinutes, 5.0);
      expect(parsed.metrics.durFactorMin, 0.4);
      expect(parsed.metrics.durFactorMax, 2.0);
      expect(parsed.metrics.playFactorThreshold, 60000);
      expect(parsed.zones.hardcoreBoost.hasMatch('科普'), isTrue);
      expect(parsed.zones.entertainment.hasMatch('自定义娱乐'), isTrue);
      expect(parsed.bonuses.rule('tripleFull').delta, 5);
      expect(parsed.bonuses.rule('tripleFull').numParam('minLikeRatio', 0), 0.1);
    });

    test('自定义规则配置可驱动评分引擎计算结果变化', () {
      final custom = BiliQualityRulesConfig.tryParseWithFallback({
        'schemaVersion': 1,
        'rulesVersion': '2026.12.22.1',
        'quadrants': {
          'lowSampleMaxPlay': 500000,
          'lowSampleGemMinPlay': 500000,
        },
      })!;
      const data = QualityVideoData(
        play: 50000,
        like: 5000,
        favorites: 3000,
        danmaku: 400,
        review: 200,
        duration: 600,
      );
      final defaultRes = evaluateVideoQuality(
        data,
        config: BiliQualityRulesConfig.builtinDefault,
      );
      final customRes = evaluateVideoQuality(data, config: custom);
      expect(defaultRes!.quadrant.className, isNot('q-low-sample'));
      expect(customRes!.quadrant.className, 'q-low-sample');
    });
  });

  group('BiliQualityRulesUpdater 竞速、缓存与 ETag 304', () {
    String buildRulesJson(String version) => jsonEncode({
      'schemaVersion': 1,
      'rulesVersion': version,
      'updatedAt': '2026-12-22T00:00:00+08:00',
    });

    test('3 源并发竞速：最快合法源胜出并取消其余慢源', () async {
      final tokenByUrl = <String, CancelToken>{};
      final fastUrl = BiliQualityRulesUpdater.sources[1].url;

      BiliQualityRulesUpdater.debugFetcher = (
        url, {
        ifNoneMatch,
        required cancelToken,
        required timeout,
      }) async {
        tokenByUrl[url] = cancelToken;
        if (url == fastUrl) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
          return QualityRulesFetchResponse(
            statusCode: 200,
            body: buildRulesJson('2026.12.22.1'),
            etag: '"v2026-12-22-1"',
          );
        }
        await Future<void>.delayed(const Duration(milliseconds: 300));
        return QualityRulesFetchResponse(
          statusCode: 200,
          body: buildRulesJson('2026.12.22.1'),
        );
      };

      final prevPrefsVer = BiliQualityPrefs.version.value;
      final res = await BiliQualityRulesUpdater.checkForUpdatesNow();

      expect(res.status, QualityRulesCheckStatus.updated);
      expect(res.version, '2026.12.22.1');
      expect(res.sourceName, BiliQualityRulesUpdater.sources[1].name);
      expect(BiliQualityRulesUpdater.activeConfig.rulesVersion, '2026.12.22.1');
      expect(BiliQualityPrefs.version.value, prevPrefsVer + 1);
      final cancelledUrls = tokenByUrl.entries
          .where((e) => e.value.isCancelled)
          .map((e) => e.key)
          .toList();
      expect(cancelledUrls.length, 2);
      expect(cancelledUrls, isNot(contains(fastUrl)));
    });

    test('后台静默拉取仅落盘待下次生效，不跳变当前会话分数；下次 init 自动加载', () async {
      BiliQualityRulesUpdater.debugFetcher = (
        url, {
        ifNoneMatch,
        required cancelToken,
        required timeout,
      }) async {
        return QualityRulesFetchResponse(
          statusCode: 200,
          body: buildRulesJson('2026.12.25.1'),
          etag: '"etag-25"',
        );
      };

      final bgRes = await BiliQualityRulesUpdater.refreshInBackground();
      expect(bgRes.status, QualityRulesCheckStatus.updated);
      expect(
        BiliQualityRulesUpdater.activeConfig.rulesVersion,
        builtinQualityRulesVersion,
      );
      expect(BiliQualityRulesUpdater.pendingNextLaunchVersion, '2026.12.25.1');

      // 模拟下次冷启动
      BiliQualityRulesUpdater.resetForTest();
      BiliQualityRulesUpdater.init(triggerBackgroundFetch: false);
      expect(BiliQualityRulesUpdater.activeConfig.rulesVersion, '2026.12.25.1');
      expect(BiliQualityRulesUpdater.isUsingCachedRules, isTrue);
    });

    test('冷启动后台检查进行中手动点检查更新：复用在途请求并立即生效通知 UI', () async {
      final gate = Completer<void>();
      int fetchCallCount = 0;

      BiliQualityRulesUpdater.debugFetcher = (
        url, {
        ifNoneMatch,
        required cancelToken,
        required timeout,
      }) async {
        fetchCallCount++;
        await gate.future;
        return QualityRulesFetchResponse(
          statusCode: 200,
          body: buildRulesJson('2026.12.26.1'),
          etag: '"etag-26"',
        );
      };

      final prevPrefsVer = BiliQualityPrefs.version.value;
      final bgFuture = BiliQualityRulesUpdater.refreshInBackground();
      final manualFuture = BiliQualityRulesUpdater.checkForUpdatesNow();

      // 两者复用同一轮 3 源竞速，不应发起第二轮请求
      expect(fetchCallCount, BiliQualityRulesUpdater.sources.length);

      gate.complete();
      final results = await Future.wait([bgFuture, manualFuture]);
      final bgRes = results[0];
      final manualRes = results[1];

      expect(bgRes.status, QualityRulesCheckStatus.updated);
      expect(manualRes.status, QualityRulesCheckStatus.updated);
      expect(manualRes.version, '2026.12.26.1');
      expect(BiliQualityRulesUpdater.activeConfig.rulesVersion, '2026.12.26.1');
      expect(BiliQualityRulesUpdater.pendingNextLaunchVersion, isNull);
      expect(BiliQualityRulesUpdater.isLatestConfirmed, isTrue);
      expect(BiliQualityPrefs.version.value, prevPrefsVer + 1);
    });

    test('冷启动后台检查失败时并发的手动检查如实返回 failed', () async {
      final gate = Completer<void>();
      int fetchCallCount = 0;

      BiliQualityRulesUpdater.debugFetcher = (
        url, {
        ifNoneMatch,
        required cancelToken,
        required timeout,
      }) async {
        fetchCallCount++;
        await gate.future;
        return const QualityRulesFetchResponse(statusCode: 500);
      };

      final bgFuture = BiliQualityRulesUpdater.refreshInBackground();
      final manualFuture = BiliQualityRulesUpdater.checkForUpdatesNow();
      expect(fetchCallCount, BiliQualityRulesUpdater.sources.length);

      gate.complete();
      final results = await Future.wait([bgFuture, manualFuture]);
      expect(results[0].status, QualityRulesCheckStatus.failed);
      expect(results[1].status, QualityRulesCheckStatus.failed);
      expect(BiliQualityRulesUpdater.isLatestConfirmed, isFalse);
    });

    test('携带 If-None-Match 收到 304 返回 alreadyLatest 且零正文开销', () async {
      // 先写入一条带 ETag 的本地缓存
      BiliQualityRulesUpdater.debugFetcher = (
        url, {
        ifNoneMatch,
        required cancelToken,
        required timeout,
      }) async {
        return QualityRulesFetchResponse(
          statusCode: 200,
          body: buildRulesJson('2026.12.22.1'),
          etag: '"etag-abc"',
        );
      };
      await BiliQualityRulesUpdater.checkForUpdatesNow();

      String? receivedIfNoneMatch;
      BiliQualityRulesUpdater.debugFetcher = (
        url, {
        ifNoneMatch,
        required cancelToken,
        required timeout,
      }) async {
        receivedIfNoneMatch = ifNoneMatch;
        return const QualityRulesFetchResponse(statusCode: 304);
      };

      final res = await BiliQualityRulesUpdater.refreshInBackground();
      expect(receivedIfNoneMatch, '"etag-abc"');
      expect(res.status, QualityRulesCheckStatus.alreadyLatest);
      expect(res.version, '2026.12.22.1');
    });

    test('防倒退：本地缓存版本低于内置版本时 init 自动丢弃缓存', () async {
      await GStorage.localCache.put(
        'bili_quality_rules_cache_json',
        buildRulesJson('2025.01.01.1'),
      );
      BiliQualityRulesUpdater.init(triggerBackgroundFetch: false);
      expect(
        BiliQualityRulesUpdater.activeConfig.rulesVersion,
        builtinQualityRulesVersion,
      );
      expect(BiliQualityRulesUpdater.isUsingCachedRules, isFalse);
      expect(
        GStorage.localCache.get('bili_quality_rules_cache_json'),
        isNull,
      );
    });

    test('formatQualityCriteria 随热更新 quadrants 阈值动态更新说明数字', () {
      final defaultCriteria = formatQualityCriteria('q-hall-of-fame');
      expect(defaultCriteria, contains('播放 ≥ 2万'));
      expect(defaultCriteria, contains('赞 ≥ 1500'));

      final customConfig = BiliQualityRulesConfig.tryParseWithFallback({
        'schemaVersion': 1,
        'rulesVersion': '2026.12.25.1',
        'quadrants': {
          'hallOfFameMinPlay': 30000,
          'hallOfFameMinLike': 2500,
          'lowSampleMaxPlay': 5000,
        },
      })!;
      final customCriteria = formatQualityCriteria(
        'q-hall-of-fame',
        config: customConfig,
      );
      expect(customCriteria, contains('播放 ≥ 3万'));
      expect(customCriteria, contains('赞 ≥ 2500'));
      expect(
        formatQualityCriteria('q-warning', config: customConfig),
        contains('播放 ≥ 5000'),
      );
      expect(
        formatQualityCriteria('q-low-sample', config: customConfig),
        contains('播放量 < 5000'),
      );
    });

    test('evaluateVideoQuality 样本较少 desc 与冷门宝藏/弹幕密集门槛文案随热更新动态反映', () {
      final customConfig = BiliQualityRulesConfig.tryParseWithFallback({
        'schemaVersion': 1,
        'rulesVersion': '2026.12.27.1',
        'quadrants': {
          'lowSampleMaxPlay': 5000,
          'lowSampleGemMinNormLike': 0.12,
          'entDmDensityMult': 0.9,
        },
      })!;

      const lowSampleVideo = QualityVideoData(
        play: 4000,
        like: 100,
        favorites: 30,
        danmaku: 10,
        review: 5,
        duration: 300,
      );
      final evalRes = evaluateVideoQuality(
        lowSampleVideo,
        config: customConfig,
      );
      expect(evalRes, isNotNull);
      expect(evalRes!.quadrant.className, 'q-low-sample');
      expect(evalRes.quadrant.desc, contains('播放量 < 5000'));

      final hiddenGemCriteria = formatQualityCriteria(
        'q-hidden-gem',
        config: customConfig,
      );
      expect(hiddenGemCriteria, contains('赞播比*权重 ≥ 12%'));
      expect(hiddenGemCriteria, contains('赞播比*权重 ≥ 8%'));

      final danmakuDefault = formatQualityCriteria('q-danmaku-carnival');
      expect(danmakuDefault, contains('密度门槛调整 +15%'));
      expect(danmakuDefault, isNot(contains('上调 +15%')));

      final danmakuCustom = formatQualityCriteria(
        'q-danmaku-carnival',
        config: customConfig,
      );
      expect(danmakuCustom, contains('密度门槛调整 -10%'));
      expect(danmakuCustom, isNot(contains('上调 -10%')));
    });

    test('防降级：多 CDN 竞速时滞后镜像返回旧版本不得覆写本地新版缓存', () async {
      // 先通过手动检查更新写入 2026.12.22.1
      BiliQualityRulesUpdater.debugFetcher = (
        url, {
        ifNoneMatch,
        required cancelToken,
        required timeout,
      }) async {
        return QualityRulesFetchResponse(
          statusCode: 200,
          body: buildRulesJson('2026.12.22.1'),
          etag: '"etag-22"',
        );
      };
      final firstRes = await BiliQualityRulesUpdater.checkForUpdatesNow();
      expect(firstRes.status, QualityRulesCheckStatus.updated);
      expect(BiliQualityRulesUpdater.activeConfig.rulesVersion, '2026.12.22.1');

      // 模拟滞后镜像返回更旧但仍高于内置版本的 2026.12.20.1
      BiliQualityRulesUpdater.debugFetcher = (
        url, {
        ifNoneMatch,
        required cancelToken,
        required timeout,
      }) async {
        return QualityRulesFetchResponse(
          statusCode: 200,
          body: buildRulesJson('2026.12.20.1'),
          etag: '"etag-20"',
        );
      };
      final secondRes = await BiliQualityRulesUpdater.refreshInBackground();
      expect(secondRes.status, QualityRulesCheckStatus.alreadyLatest);
      expect(secondRes.version, '2026.12.22.1');
      expect(
        GStorage.localCache.get('bili_quality_rules_cache_json'),
        contains('2026.12.22.1'),
      );
      expect(
        GStorage.localCache.get('bili_quality_rules_cache_etag'),
        '"etag-22"',
      );

      // 模拟下次冷启动：磁盘缓存未被降级
      BiliQualityRulesUpdater.resetForTest();
      BiliQualityRulesUpdater.init(triggerBackgroundFetch: false);
      expect(BiliQualityRulesUpdater.activeConfig.rulesVersion, '2026.12.22.1');
    });
  });
}
