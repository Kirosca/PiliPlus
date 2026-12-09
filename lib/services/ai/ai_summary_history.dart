import 'dart:convert';

import 'package:PiliPlus/services/ai/ai_summary_cache.dart';
import 'package:PiliPlus/utils/storage.dart';

class AiSummaryHistoryEntry {
  const AiSummaryHistoryEntry({
    required this.bvid,
    required this.cid,
    required this.title,
    required this.upName,
    required this.cover,
    required this.model,
    required this.style,
    required this.createdAt,
    required this.cacheKey,
    this.promptTokens = 0,
    this.completionTokens = 0,
  });

  final String bvid;
  final int cid;
  final String title;
  final String upName;
  final String cover;
  final String model;
  final String style;
  final int createdAt;
  final String cacheKey;
  final int promptTokens;
  final int completionTokens;

  int get totalTokens => promptTokens + completionTokens;

  Map<String, dynamic> toJson() => {
    'bvid': bvid,
    'cid': cid,
    'title': title,
    'upName': upName,
    'cover': cover,
    'model': model,
    'style': style,
    'createdAt': createdAt,
    'cacheKey': cacheKey,
    'promptTokens': promptTokens,
    'completionTokens': completionTokens,
  };

  static AiSummaryHistoryEntry? tryParse(Object? json) {
    if (json is! Map) return null;
    final bvid = json['bvid'];
    final cacheKey = json['cacheKey'];
    if (bvid is! String || bvid.isEmpty) return null;
    if (cacheKey is! String || cacheKey.isEmpty) return null;
    return AiSummaryHistoryEntry(
      bvid: bvid,
      cid: (json['cid'] as num?)?.toInt() ?? 0,
      title: json['title'] as String? ?? '',
      upName: json['upName'] as String? ?? '',
      cover: json['cover'] as String? ?? '',
      model: json['model'] as String? ?? '',
      style: json['style'] as String? ?? '',
      createdAt: (json['createdAt'] as num?)?.toInt() ?? 0,
      cacheKey: cacheKey,
      promptTokens: (json['promptTokens'] as num?)?.toInt() ?? 0,
      completionTokens: (json['completionTokens'] as num?)?.toInt() ?? 0,
    );
  }
}

class AiSummaryStorageStats {
  const AiSummaryStorageStats({
    required this.count,
    required this.metaBytes,
    required this.contentBytes,
  });

  final int count;
  final int metaBytes;
  final int contentBytes;

  int get totalBytes => metaBytes + contentBytes;

  String get sizeText {
    final bytes = totalBytes;
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    return '${(bytes / 1024 / 1024).toStringAsFixed(2)} MB';
  }
}

/// AI 总结历史索引。
///
/// 每条记录独立存一个 key（`aiSummaryMeta_<bvid>_<cid>`），不设条数上限；
/// 总结正文由 [AiSummaryCache] 按 `cacheKey` 单独保存。
/// 旧版本的单条 JSON 列表会在首次使用时自动迁移。
abstract final class AiSummaryHistory {
  static List<AiSummaryHistoryEntry>? _cache;

  static String entryKey(String bvid, int cid) =>
      '${AiSummaryCache.metaPrefix}${bvid}_$cid';

  static String _id(AiSummaryHistoryEntry entry) =>
      '${entry.bvid}_${entry.cid}';

  static List<AiSummaryHistoryEntry> load() {
    final cached = _cache;
    if (cached != null) return cached;

    final map = <String, AiSummaryHistoryEntry>{};
    for (final key in GStorage.localCache.keys) {
      if (!key.toString().startsWith(AiSummaryCache.metaPrefix)) continue;
      final raw = GStorage.localCache.get(key);
      if (raw is! String) continue;
      final entry = _decode(raw);
      if (entry != null) map[_id(entry)] = entry;
    }

    // 迁移尚未完成时，同时读取旧索引，避免数据“消失”
    final legacy = GStorage.localCache.get(AiSummaryCache.legacyIndexKey);
    if (legacy is String) {
      for (final entry in _decodeLegacy(legacy)) {
        final id = _id(entry);
        final old = map[id];
        if (old == null || entry.createdAt > old.createdAt) {
          map[id] = entry;
        }
      }
    }

    final list = map.values.toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return _cache = list;
  }

  /// 把旧版单条 JSON 列表拆分为独立记录，可重复调用。
  static Future<void> ensureMigrated() async {
    final raw = GStorage.localCache.get(AiSummaryCache.legacyIndexKey);
    if (raw is! String) return;
    final legacy = _decodeLegacy(raw);
    for (final entry in legacy) {
      final key = entryKey(entry.bvid, entry.cid);
      final existingRaw = GStorage.localCache.get(key);
      final existing = existingRaw is String ? _decode(existingRaw) : null;
      if (existing == null || entry.createdAt > existing.createdAt) {
        await GStorage.localCache.put(key, jsonEncode(entry.toJson()));
      }
    }
    await GStorage.localCache.delete(AiSummaryCache.legacyIndexKey);
    _cache = null;
  }

  static Future<void> put(AiSummaryHistoryEntry entry) async {
    await ensureMigrated();
    await GStorage.localCache.put(
      entryKey(entry.bvid, entry.cid),
      jsonEncode(entry.toJson()),
    );
    _cache = null;
  }

  static Future<void> remove(String bvid, int cid) async {
    await ensureMigrated();
    await GStorage.localCache.delete(entryKey(bvid, cid));
    _cache = null;
  }

  static Future<void> clear() async {
    final keys = GStorage.localCache.keys
        .where((key) => key.toString().startsWith(AiSummaryCache.metaPrefix))
        .toList();
    for (final key in keys) {
      await GStorage.localCache.delete(key);
    }
    await GStorage.localCache.delete(AiSummaryCache.legacyIndexKey);
    _cache = null;
  }

  /// 同时清除索引、正文与旧版索引，并失效内存缓存。
  static Future<void> clearAll() async {
    await AiSummaryCache.clearAll();
    _cache = null;
  }

  static int count() => load().length;

  static int totalTokens() =>
      load().fold(0, (sum, entry) => sum + entry.totalTokens);

  static AiSummaryStorageStats stats() {
    var metaBytes = 0;
    var contentBytes = 0;
    for (final key in GStorage.localCache.keys) {
      final name = key.toString();
      final isMeta = name.startsWith(AiSummaryCache.metaPrefix);
      final isContent = name.startsWith(AiSummaryCache.contentPrefix);
      final isLegacy = name == AiSummaryCache.legacyIndexKey;
      if (!isMeta && !isContent && !isLegacy) continue;
      final raw = GStorage.localCache.get(key);
      if (raw is! String) continue;
      final bytes = utf8.encode(raw).length;
      if (isContent) {
        contentBytes += bytes;
      } else {
        metaBytes += bytes;
      }
    }
    return AiSummaryStorageStats(
      count: load().length,
      metaBytes: metaBytes,
      contentBytes: contentBytes,
    );
  }

  static AiSummaryHistoryEntry? _decode(String raw) {
    try {
      return AiSummaryHistoryEntry.tryParse(jsonDecode(raw));
    } catch (_) {
      return null;
    }
  }

  static List<AiSummaryHistoryEntry> _decodeLegacy(String raw) {
    try {
      final list = jsonDecode(raw);
      if (list is! List) return const [];
      return [for (final item in list) ?AiSummaryHistoryEntry.tryParse(item)];
    } catch (_) {
      return const [];
    }
  }
}
