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
    );
  }
}

/// AI 总结历史索引。
///
/// 只在 `localCache` 保存一条 JSON 列表，按 `bvid + cid` 去重，保留最近一次生成。
/// 具体的总结正文仍由 [AiSummaryCache] 按 `cacheKey` 保存。
abstract final class AiSummaryHistory {
  static const int maxEntries = 200;

  static List<AiSummaryHistoryEntry> load() {
    final raw = GStorage.localCache.get(AiSummaryCache.historyKey);
    if (raw is! String) return const [];
    try {
      final list = jsonDecode(raw);
      if (list is! List) return const [];
      return [
        for (final item in list) ?AiSummaryHistoryEntry.tryParse(item),
      ];
    } catch (_) {
      return const [];
    }
  }

  static Future<void> put(AiSummaryHistoryEntry entry) async {
    final existing = load();
    // 同一视频重新生成（更换模型/风格）时，清理旧缓存内容
    for (final item in existing) {
      if (item.bvid == entry.bvid &&
          item.cid == entry.cid &&
          item.cacheKey != entry.cacheKey) {
        await AiSummaryCache.deleteKey(item.cacheKey);
      }
    }
    final merged = merge(existing, entry);
    await GStorage.localCache.put(
      AiSummaryCache.historyKey,
      jsonEncode([for (final item in merged) item.toJson()]),
    );
  }

  /// 新记录置顶，同 `bvid + cid` 的旧记录被替换，并裁剪到上限。
  static List<AiSummaryHistoryEntry> merge(
    List<AiSummaryHistoryEntry> existing,
    AiSummaryHistoryEntry entry,
  ) {
    final result = <AiSummaryHistoryEntry>[
      entry,
      for (final item in existing)
        if (item.bvid != entry.bvid || item.cid != entry.cid) item,
    ];
    if (result.length > maxEntries) {
      result.removeRange(maxEntries, result.length);
    }
    return result;
  }

  static Future<void> remove(String bvid, int cid) async {
    final result = [
      for (final item in load())
        if (item.bvid != bvid || item.cid != cid) item,
    ];
    await GStorage.localCache.put(
      AiSummaryCache.historyKey,
      jsonEncode([for (final item in result) item.toJson()]),
    );
  }

  static Future<void> clear() =>
      GStorage.localCache.delete(AiSummaryCache.historyKey);

  static int count() => load().length;
}
