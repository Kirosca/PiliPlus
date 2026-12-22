import 'dart:async';
import 'dart:convert';

import 'package:PiliPlus/bili_feed/core/bili_quality_rules_config.dart';
import 'package:PiliPlus/bili_feed/page/bili_quality_setting_view.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:get/get.dart';

/// 外部规则热更新源定义
class QualityRulesSource {
  final String name;
  final String url;

  const QualityRulesSource({required this.name, required this.url});
}

/// 单源网络响应结果（供单测 mock 注入）
class QualityRulesFetchResponse {
  final int statusCode;
  final String? body;
  final String? etag;

  const QualityRulesFetchResponse({
    required this.statusCode,
    this.body,
    this.etag,
  });
}

enum QualityRulesCheckStatus {
  updated,
  alreadyLatest,
  failed,
}

class QualityRulesCheckResult {
  final QualityRulesCheckStatus status;
  final String version;
  final String? sourceName;
  final String? error;

  const QualityRulesCheckResult({
    required this.status,
    required this.version,
    this.sourceName,
    this.error,
  });
}

typedef QualityRulesFetcher =
    Future<QualityRulesFetchResponse> Function(
      String url, {
      String? ifNoneMatch,
      required CancelToken cancelToken,
      required Duration timeout,
    });

/// 视频品质评分外部规则热更新器（全自动无感版）
///
/// - 3 源 CDN 3 秒并发竞速（jsdMirror 国内优先 -> jsDelivr Fastly -> jsDelivr）
/// - 冷启动先秒读本地缓存生效，再后台异步携带 `If-None-Match`（ETag 304 零流量优化）静默检查更新
/// - 后台拉到新版本仅落盘标记待下次启动生效，避免当前页分数跳变
/// - 设置页手动触发 [checkForUpdatesNow] 若拉到新版本则立即生效并通知刷新
abstract final class BiliQualityRulesUpdater {
  static const String _cacheJsonKey = 'bili_quality_rules_cache_json';
  static const String _cacheEtagKey = 'bili_quality_rules_cache_etag';
  static const String _cacheSourceKey = 'bili_quality_rules_cache_source';
  static const String _lastCheckAtKey = 'bili_quality_rules_last_check_at';

  static const Duration raceTimeout = Duration(seconds: 3);

  /// 与油猴脚本 1:1 共用同一份外部规则源
  static const List<QualityRulesSource> sources = [
    QualityRulesSource(
      name: 'jsdMirror(国内)',
      url:
          'https://cdn.jsdmirror.com/gh/Kirosca/bilibili-search-cleaner@main/quality-rules.json',
    ),
    QualityRulesSource(
      name: 'jsDelivr-Fastly',
      url:
          'https://fastly.jsdelivr.net/gh/Kirosca/bilibili-search-cleaner@main/quality-rules.json',
    ),
    QualityRulesSource(
      name: 'jsDelivr',
      url:
          'https://cdn.jsdelivr.net/gh/Kirosca/bilibili-search-cleaner@main/quality-rules.json',
    ),
  ];

  /// 当前会话生效的规则配置
  static BiliQualityRulesConfig get activeConfig => activeQualityRulesConfig;

  static void _setActiveConfig(BiliQualityRulesConfig config) {
    activeQualityRulesConfig = config;
  }

  /// 当前生效配置是否来自本地热更新缓存（否则为内置默认）
  static bool _isUsingCachedRules = false;
  static bool get isUsingCachedRules => _isUsingCachedRules;

  /// 当前热更新规则来源名称（如 `jsdMirror(国内)`）
  static String? _activeSourceName;
  static String? get activeSourceName => _activeSourceName;

  /// 后台已静默下载完成、待下次启动生效的新版本号
  static String? _pendingNextLaunchVersion;
  static String? get pendingNextLaunchVersion => _pendingNextLaunchVersion;

  /// 最近一次联网检查是否已确认当前即为最新版本
  static bool _isLatestConfirmed = false;
  static bool get isLatestConfirmed =>
      _isLatestConfirmed && _pendingNextLaunchVersion == null;

  /// 上次检查时间戳（毫秒）
  static int? _lastCheckAtMs;
  static int? get lastCheckAtMs => _lastCheckAtMs;

  /// 供设置页响应式刷新版本号显示
  static final RxInt stateVersion = 0.obs;

  static bool _initialized = false;
  static Future<QualityRulesCheckResult>? _inFlightCheck;

  /// 仅供单元测试覆盖网络请求与存储
  @visibleForTesting
  static QualityRulesFetcher? debugFetcher;

  @visibleForTesting
  static void resetForTest() {
    _setActiveConfig(BiliQualityRulesConfig.builtinDefault);
    _isUsingCachedRules = false;
    _activeSourceName = null;
    _pendingNextLaunchVersion = null;
    _isLatestConfirmed = false;
    _lastCheckAtMs = null;
    _initialized = false;
    _inFlightCheck = null;
    debugFetcher = null;
    stateVersion.value++;
  }

  /// 应用冷启动初始化：同步加载本地缓存规则，并在后台静默发起一次 ETag 条件拉取
  static void init({bool triggerBackgroundFetch = true}) {
    if (_initialized) return;
    _initialized = true;
    _loadFromCache();
    if (triggerBackgroundFetch) {
      unawaited(refreshInBackground());
    }
  }

  static void _loadFromCache() {
    try {
      final cache = GStorage.localCache;
      final lastCheck = cache.get(_lastCheckAtKey);
      if (lastCheck is int) {
        _lastCheckAtMs = lastCheck;
      }
      final rawJson = cache.get(_cacheJsonKey);
      if (rawJson is! String || rawJson.isEmpty) {
        return;
      }
      final decoded = jsonDecode(rawJson);
      if (decoded is! Map<String, dynamic>) {
        _clearCache();
        return;
      }
      final parsed = BiliQualityRulesConfig.tryParseWithFallback(decoded);
      if (parsed == null) {
        _clearCache();
        return;
      }
      // 防倒退：缓存版本低于内置版本时自动丢弃缓存
      if (compareQualityRulesVersion(
            parsed.rulesVersion,
            builtinQualityRulesVersion,
          ) <
          0) {
        _clearCache();
        return;
      }
      _setActiveConfig(parsed);
      _isUsingCachedRules = true;
      final src = cache.get(_cacheSourceKey);
      _activeSourceName = src is String ? src : null;
      stateVersion.value++;
    } catch (_) {
      // 缓存损坏或未初始化时静默回退内置规则
    }
  }

  static void _clearCache() {
    try {
      GStorage.localCache
        ..delete(_cacheJsonKey)
        ..delete(_cacheEtagKey)
        ..delete(_cacheSourceKey);
    } catch (_) {}
  }

  static void _saveCache({
    required String rawJson,
    required String sourceName,
    String? etag,
  }) {
    try {
      final cache = GStorage.localCache
        ..put(_cacheJsonKey, rawJson)
        ..put(_cacheSourceKey, sourceName);
      if (etag != null && etag.isNotEmpty) {
        cache.put(_cacheEtagKey, etag);
      } else {
        cache.delete(_cacheEtagKey);
      }
    } catch (_) {}
  }

  static void _recordCheckTime() {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    _lastCheckAtMs = nowMs;
    try {
      GStorage.localCache.put(_lastCheckAtKey, nowMs);
    } catch (_) {}
  }

  static String? _readCachedEtag() {
    try {
      final hasJson = GStorage.localCache.get(_cacheJsonKey);
      if (hasJson is! String || hasJson.isEmpty) return null;
      final etag = GStorage.localCache.get(_cacheEtagKey);
      return etag is String && etag.isNotEmpty ? etag : null;
    } catch (_) {
      return null;
    }
  }

  /// 冷启动后台静默拉取：
  /// - 携带 `If-None-Match` 享受 304 零正文流量；
  /// - 拉到新版本仅落盘待下次启动生效，避免当前页分数跳变。
  static Future<QualityRulesCheckResult> refreshInBackground() =>
      _performFetch(applyImmediately: false, useEtag: true);

  /// 设置页手动「检查更新」：
  /// - 若拉到新版本（或存在后台已下载的待生效版本），立即生效并通知全局刷新。
  static Future<QualityRulesCheckResult> checkForUpdatesNow() =>
      _performFetch(applyImmediately: true, useEtag: true);

  static void _applyPendingUpdate() {
    _loadFromCache();
    _pendingNextLaunchVersion = null;
    _isLatestConfirmed = true;
    BiliQualityPrefs.notifyChanged();
    stateVersion.value++;
  }

  static Future<QualityRulesCheckResult> _performFetch({
    required bool applyImmediately,
    required bool useEtag,
  }) async {
    final existing = _inFlightCheck;
    if (existing != null) {
      final result = await existing;
      if (applyImmediately &&
          result.status != QualityRulesCheckStatus.failed &&
          _pendingNextLaunchVersion != null) {
        _applyPendingUpdate();
        return QualityRulesCheckResult(
          status: QualityRulesCheckStatus.updated,
          version: activeConfig.rulesVersion,
          sourceName: _activeSourceName ?? result.sourceName,
        );
      }
      return result;
    }

    final future = _runFetch(
      applyImmediately: applyImmediately,
      useEtag: useEtag,
    );
    _inFlightCheck = future;
    try {
      return await future;
    } finally {
      if (identical(_inFlightCheck, future)) {
        _inFlightCheck = null;
      }
    }
  }

  static Future<QualityRulesCheckResult> _runFetch({
    required bool applyImmediately,
    required bool useEtag,
  }) async {
    final cachedEtag = useEtag ? _readCachedEtag() : null;
    final raceResult = await _raceSources(ifNoneMatch: cachedEtag);
    _recordCheckTime();

    if (raceResult == null) {
      _isLatestConfirmed = false;
      stateVersion.value++;
      return QualityRulesCheckResult(
        status: QualityRulesCheckStatus.failed,
        version: activeConfig.rulesVersion,
        error: '所有规则源均请求超时或不可用',
      );
    }

    if (raceResult.notModified) {
      // 若后台之前已落盘过更新版本，手动检查时顺手激活
      if (applyImmediately && _pendingNextLaunchVersion != null) {
        _applyPendingUpdate();
        return QualityRulesCheckResult(
          status: QualityRulesCheckStatus.updated,
          version: activeConfig.rulesVersion,
          sourceName: _activeSourceName ?? raceResult.sourceName,
        );
      }
      _isLatestConfirmed = _pendingNextLaunchVersion == null;
      stateVersion.value++;
      return QualityRulesCheckResult(
        status: QualityRulesCheckStatus.alreadyLatest,
        version: activeConfig.rulesVersion,
        sourceName: raceResult.sourceName,
      );
    }

    final parsed = raceResult.config!;
    final rawJson = raceResult.rawJson!;
    final cmpBuiltin = compareQualityRulesVersion(
      parsed.rulesVersion,
      builtinQualityRulesVersion,
    );
    if (cmpBuiltin < 0) {
      _isLatestConfirmed = true;
      stateVersion.value++;
      return QualityRulesCheckResult(
        status: QualityRulesCheckStatus.alreadyLatest,
        version: activeConfig.rulesVersion,
        sourceName: raceResult.sourceName,
      );
    }

    final cmpActive = compareQualityRulesVersion(
      parsed.rulesVersion,
      activeConfig.rulesVersion,
    );
    final pendingVer = _pendingNextLaunchVersion;
    final cmpPending = pendingVer != null
        ? compareQualityRulesVersion(parsed.rulesVersion, pendingVer)
        : 0;

    // 防降级：多 CDN 竞速时若滞后镜像返回低于当前生效版本或待生效版本的规则，不覆写本地缓存
    if (cmpActive < 0 || (pendingVer != null && cmpPending < 0)) {
      if (applyImmediately && pendingVer != null) {
        _applyPendingUpdate();
        return QualityRulesCheckResult(
          status: QualityRulesCheckStatus.updated,
          version: activeConfig.rulesVersion,
          sourceName: _activeSourceName ?? raceResult.sourceName,
        );
      }
      _isLatestConfirmed = _pendingNextLaunchVersion == null;
      stateVersion.value++;
      return QualityRulesCheckResult(
        status: QualityRulesCheckStatus.alreadyLatest,
        version: activeConfig.rulesVersion,
        sourceName: raceResult.sourceName,
      );
    }

    _saveCache(
      rawJson: rawJson,
      sourceName: raceResult.sourceName,
      etag: raceResult.etag,
    );

    if (cmpActive > 0) {
      if (applyImmediately) {
        _setActiveConfig(parsed);
        _isUsingCachedRules = true;
        _activeSourceName = raceResult.sourceName;
        _pendingNextLaunchVersion = null;
        _isLatestConfirmed = true;
        BiliQualityPrefs.notifyChanged();
      } else {
        _pendingNextLaunchVersion = parsed.rulesVersion;
        _isLatestConfirmed = false;
      }
      stateVersion.value++;
      return QualityRulesCheckResult(
        status: QualityRulesCheckStatus.updated,
        version: parsed.rulesVersion,
        sourceName: raceResult.sourceName,
      );
    }

    // 版本号相等但可能更新了 ETag / 缓存，标记已是最新
    if (applyImmediately && _pendingNextLaunchVersion != null) {
      _pendingNextLaunchVersion = null;
    }
    _isLatestConfirmed = _pendingNextLaunchVersion == null;
    stateVersion.value++;
    return QualityRulesCheckResult(
      status: QualityRulesCheckStatus.alreadyLatest,
      version: activeConfig.rulesVersion,
      sourceName: raceResult.sourceName,
    );
  }

  /// 3 源并发 3 秒竞速：首个返回合法 JSON（或 304）即胜出并取消其余慢请求
  static Future<_RaceOutcome?> _raceSources({String? ifNoneMatch}) {
    final completer = Completer<_RaceOutcome?>();
    final tokens = <CancelToken>[];
    int remaining = sources.length;

    void cancelAllExcept(CancelToken? winner) {
      for (final token in tokens) {
        if (!identical(token, winner) && !token.isCancelled) {
          token.cancel('faster source won');
        }
      }
    }

    for (final src in sources) {
      final token = CancelToken();
      tokens.add(token);
      unawaited(
        _fetchOne(
          src,
          ifNoneMatch: ifNoneMatch,
          cancelToken: token,
        ).then((outcome) {
          if (outcome != null && !completer.isCompleted) {
            completer.complete(outcome);
            cancelAllExcept(token);
          } else {
            remaining--;
            if (remaining <= 0 && !completer.isCompleted) {
              completer.complete(null);
            }
          }
        }),
      );
    }

    return completer.future;
  }

  static Future<_RaceOutcome?> _fetchOne(
    QualityRulesSource src, {
    String? ifNoneMatch,
    required CancelToken cancelToken,
  }) async {
    try {
      final fetcher = debugFetcher ?? _defaultFetch;
      final res = await fetcher(
        src.url,
        ifNoneMatch: ifNoneMatch,
        cancelToken: cancelToken,
        timeout: raceTimeout,
      );
      if (res.statusCode == 304) {
        return _RaceOutcome(
          sourceName: src.name,
          notModified: true,
        );
      }
      if (res.statusCode != 200 || res.body == null || res.body!.isEmpty) {
        return null;
      }
      final decoded = jsonDecode(res.body!);
      if (decoded is! Map<String, dynamic>) return null;
      final parsed = BiliQualityRulesConfig.tryParseWithFallback(decoded);
      if (parsed == null) return null;
      return _RaceOutcome(
        sourceName: src.name,
        notModified: false,
        config: parsed,
        rawJson: res.body!,
        etag: res.etag,
      );
    } catch (_) {
      return null;
    }
  }

  static Future<QualityRulesFetchResponse> _defaultFetch(
    String url, {
    String? ifNoneMatch,
    required CancelToken cancelToken,
    required Duration timeout,
  }) async {
    final dio = Dio(
      BaseOptions(
        connectTimeout: timeout,
        receiveTimeout: timeout,
        sendTimeout: timeout,
        responseType: ResponseType.plain,
        validateStatus: (status) =>
            status != null && (status == 200 || status == 304),
      ),
    );
    try {
      final headers = <String, dynamic>{
        'Accept': 'application/json',
        if (ifNoneMatch != null && ifNoneMatch.isNotEmpty)
          'If-None-Match': ifNoneMatch,
      };
      final response = await dio.get<String>(
        url,
        cancelToken: cancelToken,
        options: Options(headers: headers),
      );
      final statusCode = response.statusCode ?? 0;
      final etag = response.headers.value('etag');
      return QualityRulesFetchResponse(
        statusCode: statusCode,
        body: statusCode == 200 ? response.data : null,
        etag: etag,
      );
    } finally {
      dio.close(force: false);
    }
  }
}

class _RaceOutcome {
  final String sourceName;
  final bool notModified;
  final BiliQualityRulesConfig? config;
  final String? rawJson;
  final String? etag;

  const _RaceOutcome({
    required this.sourceName,
    required this.notModified,
    this.config,
    this.rawJson,
    this.etag,
  });
}
