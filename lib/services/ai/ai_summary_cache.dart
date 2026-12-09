import 'dart:convert';

import 'package:PiliPlus/utils/storage.dart';

class AiSummaryCacheEntry {
  const AiSummaryCacheEntry({
    required this.content,
    required this.model,
    required this.createdAt,
  });

  final String content;
  final String model;
  final int createdAt;
}

abstract final class AiSummaryCache {
  static const String prefix = 'aiSummaryV1_';

  static String buildKey({
    required String bvid,
    required int cid,
    required String model,
    required String style,
    required Set<String> formats,
  }) {
    final sortedFormats = formats.toList()..sort();
    final formatKey = sortedFormats.join('+');
    return '$prefix${bvid}_${cid}_${model.replaceAll('/', '_')}_${style}_$formatKey';
  }

  static AiSummaryCacheEntry? read({
    required String bvid,
    required int cid,
    required String model,
    required String style,
    required Set<String> formats,
  }) {
    final key = buildKey(
      bvid: bvid,
      cid: cid,
      model: model,
      style: style,
      formats: formats,
    );
    final raw = GStorage.localCache.get(key);
    if (raw is! String) return null;
    try {
      final map = jsonDecode(raw);
      if (map is! Map) return null;
      final content = map['content'];
      if (content is! String || content.isEmpty) return null;
      return AiSummaryCacheEntry(
        content: content,
        model: map['model'] as String? ?? model,
        createdAt: map['createdAt'] as int? ?? 0,
      );
    } catch (_) {
      return null;
    }
  }

  static Future<void> write({
    required String bvid,
    required int cid,
    required String model,
    required String style,
    required Set<String> formats,
    required String content,
    required int createdAt,
  }) {
    final key = buildKey(
      bvid: bvid,
      cid: cid,
      model: model,
      style: style,
      formats: formats,
    );
    return GStorage.localCache.put(
      key,
      jsonEncode({
        'content': content,
        'model': model,
        'createdAt': createdAt,
      }),
    );
  }

  static Future<void> clearAll() async {
    final keys = GStorage.localCache.keys
        .where((key) => key.toString().startsWith(prefix))
        .toList();
    for (final key in keys) {
      await GStorage.localCache.delete(key);
    }
  }
}
