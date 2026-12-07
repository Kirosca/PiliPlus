import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:PiliPlus/bili_feed/core/bili_quality_scoring.dart';
import 'package:PiliPlus/bili_feed/page/bili_quality_setting_view.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:flutter/foundation.dart';

/// 外部评分规则更新结果
class QualityRulesUpdateResult {
  final bool updated;
  final bool skipped;
  final String? source;
  final String? error;

  const QualityRulesUpdateResult({
    required this.updated,
    this.skipped = false,
    this.source,
    this.error,
  });
}

/// 外部评分规则管理器（多源国内加速回退 + Hive 本地缓存 + 内置规则兜底）
class BiliQualityRulesManager {
  BiliQualityRulesManager._();

  static final BiliQualityRulesManager instance = BiliQualityRulesManager._();

  /// 默认多源降级链路：Gitee 国内直连 → jsDelivr Fastly → jsDelivr GCore → GitHub Raw
  static const List<String> defaultRuleUrls = [
    'https://gitee.com/Kirosca/bilibili-search-cleaner/raw/main/rules/quality_scoring_rules.json',
    'https://fastly.jsdelivr.net/gh/Kirosca/bilibili-search-cleaner@main/rules/quality_scoring_rules.json',
    'https://gcore.jsdelivr.net/gh/Kirosca/bilibili-search-cleaner@main/rules/quality_scoring_rules.json',
    'https://raw.githubusercontent.com/Kirosca/bilibili-search-cleaner/main/rules/quality_scoring_rules.json',
  ];

  static const Duration refreshInterval = Duration(hours: 12);
  static const Duration perSourceTimeout = Duration(seconds: 5);

  bool _initialized = false;
  bool _isRefreshing = false;
  String _activeSource = '内置默认';
  int _lastCheckedAtMs = 0;

  bool get isRefreshing => _isRefreshing;
  String get activeVersion =>
      activeQualityRules?.rulesVersion ?? qualityScoringVersion;
  String get activeSource => _activeSource;
  String get updatedAt => activeQualityRules?.updatedAt ?? '';
  bool get isUsingExternal => activeQualityRules != null;
  int get lastCheckedAtMs => _lastCheckedAtMs;

  String get customUrl =>
      (GStorage.setting.get(SettingBoxKey.qualityRulesCustomUrl) as String?)
          ?.trim() ??
      '';

  Future<void> setCustomUrl(String url) async {
    await GStorage.setting.put(
      SettingBoxKey.qualityRulesCustomUrl,
      url.trim(),
    );
  }

  /// 应用启动时调用：先同步恢复本地缓存（0ms 不阻塞首屏），再后台静默检查更新
  void init() {
    if (_initialized) return;
    _initialized = true;
    _restoreFromCache();
    unawaited(refresh(force: false));
  }

  void _restoreFromCache() {
    try {
      final rawJson =
          GStorage.setting.get(SettingBoxKey.qualityRulesJsonCache) as String?;
      final metaStr =
          GStorage.setting.get(SettingBoxKey.qualityRulesMeta) as String?;
      Map<String, dynamic> meta = const {};
      if (metaStr != null && metaStr.isNotEmpty) {
        final decoded = jsonDecode(metaStr);
        if (decoded is Map) {
          meta = Map<String, dynamic>.from(decoded);
        }
      }
      _lastCheckedAtMs = (meta['checkedAt'] is num)
          ? (meta['checkedAt'] as num).round()
          : 0;

      if (rawJson != null && rawJson.isNotEmpty) {
        if (applyQualityRulesJson(rawJson)) {
          _activeSource = _formatSourceLabel(meta['source']?.toString());
        }
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[BiliQualityRulesManager] restore cache error: $e');
      }
    }
  }

  static String _formatSourceLabel(String? source) {
    if (source == null || source.isEmpty) return '本地缓存';
    if (source == 'manual_json') return '手动导入 JSON';
    if (source.contains('gitee.com')) return 'Gitee 国内镜像';
    if (source.contains('fastly.jsdelivr.net')) return 'jsDelivr (Fastly)';
    if (source.contains('gcore.jsdelivr.net')) return 'jsDelivr (GCore)';
    if (source.contains('raw.githubusercontent.com')) return 'GitHub Raw';
    return source;
  }

  /// 按多源顺序尝试拉取最新规则 JSON
  Future<QualityRulesUpdateResult> refresh({bool force = false}) async {
    if (_isRefreshing) {
      return const QualityRulesUpdateResult(updated: false, skipped: true);
    }
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    if (!force &&
        _lastCheckedAtMs > 0 &&
        (nowMs - _lastCheckedAtMs) < refreshInterval.inMilliseconds) {
      return const QualityRulesUpdateResult(updated: false, skipped: true);
    }

    _isRefreshing = true;
    try {
      final candidates = <String>[];
      final custom = customUrl;
      if (custom.isNotEmpty) candidates.add(custom);
      for (final url in defaultRuleUrls) {
        if (!candidates.contains(url)) candidates.add(url);
      }

      String? lastError;
      for (final url in candidates) {
        try {
          final body = await _fetchText(url);
          if (body != null && applyQualityRulesJson(body)) {
            _activeSource = _formatSourceLabel(url);
            _lastCheckedAtMs = DateTime.now().millisecondsSinceEpoch;
            await GStorage.setting.put(
              SettingBoxKey.qualityRulesJsonCache,
              body,
            );
            await GStorage.setting.put(
              SettingBoxKey.qualityRulesMeta,
              jsonEncode({
                'source': url,
                'checkedAt': _lastCheckedAtMs,
                'rulesVersion': activeVersion,
              }),
            );
            BiliQualityPrefs.notifyChanged();
            return QualityRulesUpdateResult(updated: true, source: url);
          }
          lastError = '规则格式校验未通过';
        } catch (e) {
          lastError = e.toString();
        }
      }
      return QualityRulesUpdateResult(
        updated: false,
        error: lastError ?? '所有镜像源均不可达',
      );
    } finally {
      _isRefreshing = false;
    }
  }

  /// 支持离线/内网环境直接粘贴 JSON 文本导入规则
  Future<bool> importFromJsonText(String rawJson) async {
    final trimmed = rawJson.trim();
    if (trimmed.isEmpty) return false;
    if (!applyQualityRulesJson(trimmed)) return false;
    _activeSource = _formatSourceLabel('manual_json');
    _lastCheckedAtMs = DateTime.now().millisecondsSinceEpoch;
    await GStorage.setting.put(SettingBoxKey.qualityRulesJsonCache, trimmed);
    await GStorage.setting.put(
      SettingBoxKey.qualityRulesMeta,
      jsonEncode({
        'source': 'manual_json',
        'checkedAt': _lastCheckedAtMs,
        'rulesVersion': activeVersion,
      }),
    );
    BiliQualityPrefs.notifyChanged();
    return true;
  }

  /// 清除本地外部规则缓存并恢复内置默认规则
  Future<void> resetToBuiltin() async {
    resetQualityRulesConfig();
    _activeSource = '内置默认';
    _lastCheckedAtMs = 0;
    await GStorage.setting.delete(SettingBoxKey.qualityRulesJsonCache);
    await GStorage.setting.delete(SettingBoxKey.qualityRulesMeta);
    BiliQualityPrefs.notifyChanged();
  }

  Future<String?> _fetchText(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null || !(uri.isScheme('http') || uri.isScheme('https'))) {
      throw const FormatException('无效的链接地址');
    }
    final client = HttpClient()..connectionTimeout = perSourceTimeout;
    try {
      final req = await client.getUrl(uri).timeout(perSourceTimeout);
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      req.headers.set(HttpHeaders.userAgentHeader, 'PiliPlus-QualityRules/1.0');
      final res = await req.close().timeout(perSourceTimeout);
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw HttpException('HTTP ${res.statusCode}', uri: uri);
      }
      return await res
          .transform(utf8.decoder)
          .join()
          .timeout(perSourceTimeout);
    } finally {
      client.close(force: true);
    }
  }
}
