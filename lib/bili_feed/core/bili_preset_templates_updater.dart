import 'dart:async';
import 'dart:convert';

import 'package:PiliPlus/bili_feed/core/bili_quality_rules_config.dart'
    show compareQualityRulesVersion;
import 'package:PiliPlus/bili_feed/model/bili_feed_channel.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_preset_templates.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_rule.dart';
import 'package:PiliPlus/models/common/search/video_search_type.dart';
import 'package:PiliPlus/pages/search_panel/video/widgets/video_search_filter_sheet.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:get/get.dart';

/// 预设模板远端热更新协议版本
const int presetTemplatesSchemaVersion = 1;

/// 内置 76 套预设模板基准版本号（分段数字，与 `preset-templates.json` 保持同步）
const String builtinPresetTemplatesVersion = '2027.01.02.1';

/// 预设模板热更新源定义
class PresetTemplatesSource {
  final String name;
  final String url;

  const PresetTemplatesSource({required this.name, required this.url});
}

/// 单源网络响应结果（供单测 mock 注入）
class PresetTemplatesFetchResponse {
  final int statusCode;
  final String? body;
  final String? etag;

  const PresetTemplatesFetchResponse({
    required this.statusCode,
    this.body,
    this.etag,
  });
}

enum PresetTemplatesCheckStatus {
  updated,
  alreadyLatest,
  failed,
}

class PresetTemplatesCheckResult {
  final PresetTemplatesCheckStatus status;
  final String version;
  final String? sourceName;
  final String? error;
  final Set<String> changedTemplateIds;

  const PresetTemplatesCheckResult({
    required this.status,
    required this.version,
    this.sourceName,
    this.error,
    this.changedTemplateIds = const <String>{},
  });
}

class PresetTemplatesSyncResult {
  final int updatedChannelCount;
  final int updatedRuleCount;
  final List<String> updatedChannelNames;

  const PresetTemplatesSyncResult({
    required this.updatedChannelCount,
    required this.updatedRuleCount,
    required this.updatedChannelNames,
  });
}

typedef PresetTemplatesFetcher =
    Future<PresetTemplatesFetchResponse> Function(
      String url, {
      String? ifNoneMatch,
      required CancelToken cancelToken,
      required Duration timeout,
    });

/// 解析后的预设模板热更新包（内置模板 + 远端增量防噪补丁/覆盖 + 可选远端新增模板）
class BiliPresetTemplatesBundle {
  final int schemaVersion;
  final String rulesVersion;
  final String updatedAt;
  final List<BiliFeedPresetTemplate> templates;
  final Set<String> changedTemplateIds;

  const BiliPresetTemplatesBundle({
    required this.schemaVersion,
    required this.rulesVersion,
    required this.updatedAt,
    required this.templates,
    this.changedTemplateIds = const <String>{},
  });

  static const BiliPresetTemplatesBundle builtinDefault =
      BiliPresetTemplatesBundle(
        schemaVersion: presetTemplatesSchemaVersion,
        rulesVersion: builtinPresetTemplatesVersion,
        updatedAt: '2027-01-02T14:00:00+08:00',
        templates: biliFeedPresetTemplates,
      );

  /// 校验并合并远端 JSON；非法协议版本或空版本号返回 null，单字段异常安全回退内置值
  static BiliPresetTemplatesBundle? tryParseWithFallback(
    Map<String, dynamic> json, {
    List<BiliFeedPresetTemplate>? baseTemplates,
  }) {
    final schema = json['schemaVersion'];
    if (schema is! int || schema != presetTemplatesSchemaVersion) {
      return null;
    }
    final rawVersion = json['rulesVersion'];
    if (rawVersion is! String || rawVersion.trim().isEmpty) {
      return null;
    }
    final version = rawVersion.trim();
    final updatedAt = json['updatedAt'] is String
        ? (json['updatedAt'] as String).trim()
        : '';

    final base = baseTemplates ?? biliFeedPresetTemplates;
    final globalExcludes = _parseExclusionList(json['globalExcludes']);
    final overridesRaw = json['overrides'];
    final overrides = overridesRaw is Map
        ? overridesRaw
        : const <dynamic, dynamic>{};

    final merged = <BiliFeedPresetTemplate>[];
    final usedIds = <String>{};
    final changedIds = <String>{};

    for (final baseTpl in base) {
      usedIds.add(baseTpl.id);
      final rawOverride = overrides[baseTpl.id];
      final overrideMap = rawOverride is Map
          ? Map<String, dynamic>.from(rawOverride)
          : null;

      final nextTpl = _applyOverride(
        baseTpl,
        overrideMap: overrideMap,
        globalExcludes: globalExcludes,
      );
      merged.add(nextTpl);
      if (!_templateEquals(baseTpl, nextTpl)) {
        changedIds.add(baseTpl.id);
      }
    }

    final extraRaw = json['extraTemplates'];
    if (extraRaw is List) {
      for (final item in extraRaw) {
        if (item is! Map) continue;
        final parsed = _parseExtraTemplate(
          Map<String, dynamic>.from(item),
          globalExcludes: globalExcludes,
        );
        if (parsed == null) continue;
        if (!usedIds.add(parsed.id)) continue;
        merged.add(parsed);
        changedIds.add(parsed.id);
      }
    }

    return BiliPresetTemplatesBundle(
      schemaVersion: schema,
      rulesVersion: version,
      updatedAt: updatedAt,
      templates: List<BiliFeedPresetTemplate>.unmodifiable(merged),
      changedTemplateIds: Set<String>.unmodifiable(changedIds),
    );
  }

  static List<String> _parseExclusionList(dynamic raw) {
    if (raw is! List) return const <String>[];
    final result = <String>[];
    final seen = <String>{};
    for (final item in raw) {
      if (item is! String) continue;
      final token = item.trim();
      if (token.isEmpty || !token.startsWith('-')) continue;
      // 拒绝孤立 '-' / '-#' / '-@'
      if (token == '-' || token == '-#' || token == '-@') continue;
      final lower = token.toLowerCase();
      if (seen.add(lower)) {
        result.add(token);
      }
    }
    return result;
  }

  static List<String>? _parseKeywordsList(dynamic raw) {
    if (raw is! List || raw.isEmpty) return null;
    final result = <String>[];
    for (final item in raw) {
      if (item is! String) continue;
      final kw = item.trim();
      if (kw.isNotEmpty) {
        result.add(kw);
      }
    }
    return result.isEmpty ? null : result;
  }

  static String _appendExcludesToRule(String rule, List<String> excludes) {
    if (excludes.isEmpty) return rule;
    final existingTokens = rule
        .split(RegExp(r'\s+'))
        .map((e) => e.trim().toLowerCase())
        .where((e) => e.isNotEmpty)
        .toSet();
    final toAppend = <String>[];
    for (final token in excludes) {
      final lower = token.toLowerCase();
      if (!existingTokens.contains(lower)) {
        existingTokens.add(lower);
        toAppend.add(token);
      }
    }
    if (toAppend.isEmpty) return rule;
    return '$rule ${toAppend.join(' ')}';
  }

  static T _parseEnumByName<T extends Enum>(
    dynamic raw,
    List<T> values,
    T fallback,
  ) {
    if (raw is! String || raw.trim().isEmpty) return fallback;
    final target = raw.trim();
    for (final v in values) {
      if (v.name == target) return v;
    }
    return fallback;
  }

  static int? _validateMinDuration(
    dynamic raw, {
    required VideoDurationType durationType,
    required int? fallback,
    required bool hasKey,
  }) {
    if (!hasKey) return fallback;
    if (raw == null) return null;
    if (raw is! int) return fallback;
    final bounds = VideoSearchFilterHelper.minDurationStopBounds(
      durationType: durationType,
    );
    final idx = VideoSearchFilterHelper.customMinDurationStops.indexOf(raw);
    if (idx < bounds.minIndex || idx > bounds.maxIndex) {
      return fallback;
    }
    return raw;
  }

  static BiliFeedPresetTemplate _applyOverride(
    BiliFeedPresetTemplate base, {
    required Map<String, dynamic>? overrideMap,
    required List<String> globalExcludes,
  }) {
    final overrideExcludes = overrideMap == null
        ? const <String>[]
        : _parseExclusionList(overrideMap['appendExcludes']);
    final allAppends = <String>[...overrideExcludes, ...globalExcludes];

    if (overrideMap == null && allAppends.isEmpty) {
      return base;
    }

    final replacedKeywords = overrideMap == null
        ? null
        : _parseKeywordsList(overrideMap['keywords']);
    final rawKeywords = replacedKeywords ?? base.keywords;
    final finalKeywords = allAppends.isEmpty
        ? rawKeywords
        : rawKeywords
              .map((kw) => _appendExcludesToRule(kw, allAppends))
              .toList(growable: false);

    final name =
        overrideMap != null &&
            overrideMap['name'] is String &&
            (overrideMap['name'] as String).trim().isNotEmpty
        ? (overrideMap['name'] as String).trim()
        : base.name;
    final description =
        overrideMap != null &&
            overrideMap['description'] is String &&
            (overrideMap['description'] as String).trim().isNotEmpty
        ? (overrideMap['description'] as String).trim()
        : base.description;
    final onlyCuratedQuality =
        overrideMap != null && overrideMap['onlyCuratedQuality'] is bool
        ? overrideMap['onlyCuratedQuality'] as bool
        : base.onlyCuratedQuality;
    final pubTimeType = overrideMap == null
        ? base.pubTimeType
        : _parseEnumByName(
            overrideMap['pubTimeType'],
            VideoPubTimeType.values,
            base.pubTimeType,
          );
    final durationType = overrideMap == null
        ? base.durationType
        : _parseEnumByName(
            overrideMap['durationType'],
            VideoDurationType.values,
            base.durationType,
          );
    final minDurationMinutes = overrideMap == null
        ? base.minDurationMinutes
        : _validateMinDuration(
            overrideMap['minDurationMinutes'],
            durationType: durationType,
            fallback: base.minDurationMinutes,
            hasKey: overrideMap.containsKey('minDurationMinutes'),
          );
    final zoneType = overrideMap == null
        ? base.zoneType
        : _parseEnumByName(
            overrideMap['zoneType'],
            VideoZoneType.values,
            base.zoneType,
          );

    return BiliFeedPresetTemplate(
      id: base.id,
      name: name,
      description: description,
      category: base.category,
      keywords: List<String>.unmodifiable(finalKeywords),
      onlyCuratedQuality: onlyCuratedQuality,
      pubTimeType: pubTimeType,
      durationType: durationType,
      minDurationMinutes: minDurationMinutes,
      zoneType: zoneType,
    );
  }

  static BiliFeedPresetTemplate? _parseExtraTemplate(
    Map<String, dynamic> map, {
    required List<String> globalExcludes,
  }) {
    final id = map['id'] is String ? (map['id'] as String).trim() : '';
    final name = map['name'] is String ? (map['name'] as String).trim() : '';
    final description = map['description'] is String
        ? (map['description'] as String).trim()
        : '';
    final rawCategory = map['category'] is String
        ? (map['category'] as String).trim()
        : '';
    final keywords = _parseKeywordsList(map['keywords']);
    if (id.isEmpty ||
        name.isEmpty ||
        description.isEmpty ||
        rawCategory.isEmpty ||
        keywords == null) {
      return null;
    }

    BiliFeedPresetCategory? category;
    for (final c in BiliFeedPresetCategory.values) {
      if (c.name == rawCategory) {
        category = c;
        break;
      }
    }
    if (category == null) return null;

    final durationType = _parseEnumByName(
      map['durationType'],
      VideoDurationType.values,
      VideoDurationType.all,
    );
    final minDurationMinutes = _validateMinDuration(
      map['minDurationMinutes'],
      durationType: durationType,
      fallback: null,
      hasKey: map.containsKey('minDurationMinutes'),
    );
    final pubTimeType = _parseEnumByName(
      map['pubTimeType'],
      VideoPubTimeType.values,
      VideoPubTimeType.all,
    );
    final zoneType = _parseEnumByName(
      map['zoneType'],
      VideoZoneType.values,
      VideoZoneType.all,
    );
    final onlyCuratedQuality = map['onlyCuratedQuality'] is bool
        ? map['onlyCuratedQuality'] as bool
        : true;
    final finalKeywords = globalExcludes.isEmpty
        ? keywords
        : keywords
              .map((kw) => _appendExcludesToRule(kw, globalExcludes))
              .toList(growable: false);

    return BiliFeedPresetTemplate(
      id: id,
      name: name,
      description: description,
      category: category,
      keywords: List<String>.unmodifiable(finalKeywords),
      onlyCuratedQuality: onlyCuratedQuality,
      pubTimeType: pubTimeType,
      durationType: durationType,
      minDurationMinutes: minDurationMinutes,
      zoneType: zoneType,
    );
  }

  static bool _templateEquals(
    BiliFeedPresetTemplate a,
    BiliFeedPresetTemplate b,
  ) {
    if (a.id != b.id ||
        a.name != b.name ||
        a.description != b.description ||
        a.category != b.category ||
        a.onlyCuratedQuality != b.onlyCuratedQuality ||
        a.pubTimeType != b.pubTimeType ||
        a.durationType != b.durationType ||
        a.minDurationMinutes != b.minDurationMinutes ||
        a.zoneType != b.zoneType ||
        a.keywords.length != b.keywords.length) {
      return false;
    }
    for (int i = 0; i < a.keywords.length; i++) {
      if (a.keywords[i] != b.keywords[i]) return false;
    }
    return true;
  }
}

/// 选推预设模板防噪词库热更新器
///
/// 复用 [BiliQualityRulesUpdater] 的 3 源 CDN 3 秒并发竞速 + ETag 304 + 本地防降级缓存架构：
/// - 冷启动同步加载本地缓存，后台异步携带 `If-None-Match` 静默检查更新；
/// - 模板库内支持手动检查更新，并提供将最新防噪规则按需同步至已添加预设频道的能力（保留用户自定义规则与开关状态）。
abstract final class BiliPresetTemplatesUpdater {
  static const String _cacheJsonKey = 'bili_preset_templates_cache_json';
  static const String _cacheEtagKey = 'bili_preset_templates_cache_etag';
  static const String _cacheSourceKey = 'bili_preset_templates_cache_source';
  static const String _lastCheckAtKey = 'bili_preset_templates_last_check_at';

  static const Duration raceTimeout = Duration(seconds: 3);

  static const String _repoFilePath = 'Kirosca/PiliPlus@main/preset-templates.json';

  static const List<PresetTemplatesSource> sources = [
    PresetTemplatesSource(
      name: 'jsdMirror(国内)',
      url: 'https://cdn.jsdmirror.com/gh/$_repoFilePath',
    ),
    PresetTemplatesSource(
      name: 'jsDelivr-Fastly',
      url: 'https://fastly.jsdelivr.net/gh/$_repoFilePath',
    ),
    PresetTemplatesSource(
      name: 'jsDelivr',
      url: 'https://cdn.jsdelivr.net/gh/$_repoFilePath',
    ),
  ];

  static BiliPresetTemplatesBundle _activeBundle =
      BiliPresetTemplatesBundle.builtinDefault;

  static BiliPresetTemplatesBundle get activeBundle => _activeBundle;
  static String get activeVersion => _activeBundle.rulesVersion;

  static bool _isUsingCachedRules = false;
  static bool get isUsingCachedRules => _isUsingCachedRules;

  static String? _activeSourceName;
  static String? get activeSourceName => _activeSourceName;

  static bool _isLatestConfirmed = false;
  static bool get isLatestConfirmed => _isLatestConfirmed;

  static int? _lastCheckAtMs;
  static int? get lastCheckAtMs => _lastCheckAtMs;

  /// 供模板库 UI 响应式刷新版本号与模板卡片
  static final RxInt stateVersion = 0.obs;

  static bool _initialized = false;
  static Future<PresetTemplatesCheckResult>? _inFlightCheck;

  @visibleForTesting
  static PresetTemplatesFetcher? debugFetcher;

  static void _setActiveBundle(BiliPresetTemplatesBundle bundle) {
    _activeBundle = bundle;
    setActiveBiliFeedPresetTemplates(
      identical(bundle, BiliPresetTemplatesBundle.builtinDefault)
          ? null
          : bundle.templates,
    );
  }

  @visibleForTesting
  static void resetForTest() {
    _setActiveBundle(BiliPresetTemplatesBundle.builtinDefault);
    _isUsingCachedRules = false;
    _activeSourceName = null;
    _isLatestConfirmed = false;
    _lastCheckAtMs = null;
    _initialized = false;
    _inFlightCheck = null;
    debugFetcher = null;
    stateVersion.value++;
  }

  /// 应用冷启动初始化：同步加载本地热更新缓存，再后台静默发起一次 ETag 条件检查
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
      final parsed = BiliPresetTemplatesBundle.tryParseWithFallback(decoded);
      if (parsed == null) {
        _clearCache();
        return;
      }
      // 防倒退：缓存版本低于内置版本时自动丢弃缓存
      if (compareQualityRulesVersion(
            parsed.rulesVersion,
            builtinPresetTemplatesVersion,
          ) <
          0) {
        _clearCache();
        return;
      }
      _setActiveBundle(parsed);
      _isUsingCachedRules = true;
      final src = cache.get(_cacheSourceKey);
      _activeSourceName = src is String ? src : null;
      stateVersion.value++;
    } catch (_) {
      // 缓存损坏或未初始化时静默回退内置模板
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

  /// 后台静默拉取（携带 ETag 304，拉到新版本自动更新模板库供后续选用，不静默修改已添加的用户频道）
  static Future<PresetTemplatesCheckResult> refreshInBackground() =>
      _performFetch(useEtag: true);

  /// 模板库内手动触发「检查防噪词更新」
  static Future<PresetTemplatesCheckResult> checkForUpdatesNow() =>
      _performFetch(useEtag: true);

  static Future<PresetTemplatesCheckResult> _performFetch({
    required bool useEtag,
  }) async {
    final existing = _inFlightCheck;
    if (existing != null) {
      return existing;
    }
    final future = _runFetch(useEtag: useEtag);
    _inFlightCheck = future;
    try {
      return await future;
    } finally {
      if (identical(_inFlightCheck, future)) {
        _inFlightCheck = null;
      }
    }
  }

  static Future<PresetTemplatesCheckResult> _runFetch({
    required bool useEtag,
  }) async {
    final cachedEtag = useEtag ? _readCachedEtag() : null;
    final raceResult = await _raceSources(ifNoneMatch: cachedEtag);
    _recordCheckTime();

    if (raceResult == null) {
      _isLatestConfirmed = false;
      stateVersion.value++;
      return PresetTemplatesCheckResult(
        status: PresetTemplatesCheckStatus.failed,
        version: activeVersion,
        error: '所有预设模板规则源均请求超时或不可用',
      );
    }

    if (raceResult.notModified) {
      _isLatestConfirmed = true;
      stateVersion.value++;
      return PresetTemplatesCheckResult(
        status: PresetTemplatesCheckStatus.alreadyLatest,
        version: activeVersion,
        sourceName: raceResult.sourceName,
      );
    }

    final parsed = raceResult.bundle!;
    final rawJson = raceResult.rawJson!;
    if (compareQualityRulesVersion(
          parsed.rulesVersion,
          builtinPresetTemplatesVersion,
        ) <
        0) {
      _isLatestConfirmed = true;
      stateVersion.value++;
      return PresetTemplatesCheckResult(
        status: PresetTemplatesCheckStatus.alreadyLatest,
        version: activeVersion,
        sourceName: raceResult.sourceName,
      );
    }

    final cmpActive = compareQualityRulesVersion(
      parsed.rulesVersion,
      activeVersion,
    );
    // 防降级：滞后 CDN 镜像返回旧版本时不覆写本地缓存
    if (cmpActive < 0) {
      _isLatestConfirmed = true;
      stateVersion.value++;
      return PresetTemplatesCheckResult(
        status: PresetTemplatesCheckStatus.alreadyLatest,
        version: activeVersion,
        sourceName: raceResult.sourceName,
      );
    }

    _saveCache(
      rawJson: rawJson,
      sourceName: raceResult.sourceName,
      etag: raceResult.etag,
    );

    if (cmpActive > 0) {
      _setActiveBundle(parsed);
      _isUsingCachedRules = true;
      _activeSourceName = raceResult.sourceName;
      _isLatestConfirmed = true;
      stateVersion.value++;
      return PresetTemplatesCheckResult(
        status: PresetTemplatesCheckStatus.updated,
        version: parsed.rulesVersion,
        sourceName: raceResult.sourceName,
        changedTemplateIds: parsed.changedTemplateIds,
      );
    }

    _isLatestConfirmed = true;
    stateVersion.value++;
    return PresetTemplatesCheckResult(
      status: PresetTemplatesCheckStatus.alreadyLatest,
      version: activeVersion,
      sourceName: raceResult.sourceName,
    );
  }

  /// 根据频道 ID 前缀 `${timestamp}_${template.id}` 识别其对应的模板定义
  static BiliFeedPresetTemplate? matchTemplateForChannel(
    BiliFeedChannel channel, {
    List<BiliFeedPresetTemplate>? templates,
  }) {
    final catalog = templates ?? activeBiliFeedPresetTemplates;
    for (final tpl in catalog) {
      final suffix = '_${tpl.id}';
      if (!channel.id.endsWith(suffix)) continue;
      final prefix = channel.id.substring(0, channel.id.length - suffix.length);
      if (int.tryParse(prefix) != null) {
        return tpl;
      }
    }
    return null;
  }

  /// 检测用户已添加的预设频道中，哪些频道的预设规则与当前最新模板存在差异
  static List<({BiliFeedChannel channel, BiliFeedPresetTemplate template})>
  findOutdatedChannels({
    required List<BiliFeedChannel> channels,
    required Map<String, List<BiliFeedRule>> channelRules,
    List<BiliFeedPresetTemplate>? templates,
  }) {
    final catalog = templates ?? activeBiliFeedPresetTemplates;
    final outdated =
        <({BiliFeedChannel channel, BiliFeedPresetTemplate template})>[];

    for (final ch in channels) {
      final tpl = matchTemplateForChannel(ch, templates: catalog);
      if (tpl == null) continue;
      final existingRules = channelRules[ch.id] ?? const <BiliFeedRule>[];
      final prefix = 'preset_${ch.id}_${tpl.id}_';
      final presetRulesByIndex = <int, BiliFeedRule>{};
      for (final rule in existingRules) {
        if (!rule.id.startsWith(prefix)) continue;
        final idx = int.tryParse(rule.id.substring(prefix.length));
        if (idx != null && idx >= 0) {
          presetRulesByIndex[idx] = rule;
        }
      }
      if (presetRulesByIndex.isEmpty) continue;

      bool differs = presetRulesByIndex.length != tpl.keywords.length;
      if (!differs) {
        for (int i = 0; i < tpl.keywords.length; i++) {
          final existing = presetRulesByIndex[i];
          if (existing == null || existing.keyword != tpl.keywords[i]) {
            differs = true;
            break;
          }
        }
      }
      if (differs) {
        outdated.add((channel: ch, template: tpl));
      }
    }
    return outdated;
  }

  /// 将已添加预设频道的预设规则同步至最新防噪词库：
  /// - 仅更新 `preset_${channelId}_${templateId}_$i` 预设规则的关键词；
  /// - 完整保留用户对预设规则的启停开关、翻页进度以及用户手动新增的自定义规则。
  static Future<PresetTemplatesSyncResult> syncChannelsWithActiveTemplates({
    required List<BiliFeedChannel> channels,
    List<BiliFeedPresetTemplate>? templates,
  }) async {
    final catalog = templates ?? activeBiliFeedPresetTemplates;
    final channelRules = <String, List<BiliFeedRule>>{
      for (final ch in channels) ch.id: BiliFeedStorage.getRules(channelId: ch.id),
    };
    final targets = findOutdatedChannels(
      channels: channels,
      channelRules: channelRules,
      templates: catalog,
    );

    int updatedChannelCount = 0;
    int updatedRuleCount = 0;
    final updatedNames = <String>[];

    for (final entry in targets) {
      final ch = entry.channel;
      final tpl = entry.template;
      final existingRules = channelRules[ch.id] ?? const <BiliFeedRule>[];
      final prefix = 'preset_${ch.id}_${tpl.id}_';

      final presetByIndex = <int, BiliFeedRule>{};
      final customRules = <BiliFeedRule>[];
      for (final rule in existingRules) {
        if (rule.id.startsWith(prefix)) {
          final idx = int.tryParse(rule.id.substring(prefix.length));
          if (idx != null && idx >= 0) {
            presetByIndex[idx] = rule;
            continue;
          }
        }
        customRules.add(rule);
      }

      final nextPresetRules = <BiliFeedRule>[];
      int channelChangedRules = 0;
      for (int i = 0; i < tpl.keywords.length; i++) {
        final prev = presetByIndex[i];
        final kw = tpl.keywords[i];
        if (prev == null) {
          channelChangedRules++;
          nextPresetRules.add(
            BiliFeedRule(
              id: '$prefix$i',
              keyword: kw,
              enabled: true,
              order: i,
            ),
          );
        } else {
          if (prev.keyword != kw) {
            channelChangedRules++;
          }
          nextPresetRules.add(
            BiliFeedRule(
              id: prev.id,
              keyword: kw,
              enabled: prev.enabled,
              order: i,
              currentPage: prev.currentPage,
              upMid: prev.upMid,
              upFace: prev.upFace,
            ),
          );
        }
      }
      // 计入被精简掉的旧索引预设规则
      final removedIndices = presetByIndex.keys
          .where((idx) => idx >= tpl.keywords.length)
          .length;
      channelChangedRules += removedIndices;

      final mergedRules = <BiliFeedRule>[
        ...nextPresetRules,
        for (int i = 0; i < customRules.length; i++)
          BiliFeedRule(
            id: customRules[i].id,
            keyword: customRules[i].keyword,
            enabled: customRules[i].enabled,
            order: nextPresetRules.length + i,
            currentPage: customRules[i].currentPage,
            upMid: customRules[i].upMid,
            upFace: customRules[i].upFace,
          ),
      ];
      await BiliFeedStorage.saveRules(mergedRules, channelId: ch.id);
      updatedChannelCount++;
      updatedRuleCount += channelChangedRules;
      updatedNames.add(ch.name);
    }

    return PresetTemplatesSyncResult(
      updatedChannelCount: updatedChannelCount,
      updatedRuleCount: updatedRuleCount,
      updatedChannelNames: updatedNames,
    );
  }

  /// 3 源并发 3 秒竞速：首个返回合法 JSON（或 304）即胜出并取消其余慢请求
  static Future<_PresetRaceOutcome?> _raceSources({String? ifNoneMatch}) {
    final completer = Completer<_PresetRaceOutcome?>();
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

  static Future<_PresetRaceOutcome?> _fetchOne(
    PresetTemplatesSource src, {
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
        return _PresetRaceOutcome(
          sourceName: src.name,
          notModified: true,
        );
      }
      if (res.statusCode != 200 || res.body == null || res.body!.isEmpty) {
        return null;
      }
      final decoded = jsonDecode(res.body!);
      if (decoded is! Map<String, dynamic>) return null;
      final parsed = BiliPresetTemplatesBundle.tryParseWithFallback(decoded);
      if (parsed == null) return null;
      return _PresetRaceOutcome(
        sourceName: src.name,
        notModified: false,
        bundle: parsed,
        rawJson: res.body!,
        etag: res.etag,
      );
    } catch (_) {
      return null;
    }
  }

  static Future<PresetTemplatesFetchResponse> _defaultFetch(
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
      return PresetTemplatesFetchResponse(
        statusCode: statusCode,
        body: statusCode == 200 ? response.data : null,
        etag: etag,
      );
    } finally {
      dio.close(force: false);
    }
  }
}

class _PresetRaceOutcome {
  final String sourceName;
  final bool notModified;
  final BiliPresetTemplatesBundle? bundle;
  final String? rawJson;
  final String? etag;

  const _PresetRaceOutcome({
    required this.sourceName,
    required this.notModified,
    this.bundle,
    this.rawJson,
    this.etag,
  });
}
