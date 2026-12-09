import 'dart:convert';

import 'package:PiliPlus/utils/storage.dart';

class AiSummaryCacheEntry {
  const AiSummaryCacheEntry({
    required this.content,
    required this.model,
    required this.createdAt,
    this.promptTokens = 0,
    this.completionTokens = 0,
  });

  final String content;
  final String model;
  final int createdAt;
  final int promptTokens;
  final int completionTokens;

  int get totalTokens => promptTokens + completionTokens;
}

abstract final class AiSummaryCache {
  static const String contentPrefix = 'aiSummaryV1_';

  /// 历史记录元数据前缀（一条一个 key）
  static const String metaPrefix = 'aiSummaryMeta_';

  /// 旧版本的单条历史索引 key，仅用于迁移
  static const String legacyIndexKey = 'aiSummaryIndex';

  static const String prefix = contentPrefix;

  static String buildKey({
    required String bvid,
    required int cid,
    required String model,
    required String style,
    required Set<String> formats,
    String promptExtra = '',
  }) {
    final sortedFormats = formats.toList()..sort();
    final formatKey = sortedFormats.join('+');
    final extra = promptExtra.trim();
    final extraSuffix = extra.isEmpty ? '' : '_p${_hash(extra)}';
    return '$prefix${bvid}_${cid}_${model.replaceAll('/', '_')}_${style}_$formatKey$extraSuffix';
  }

  /// 稳定的轻量哈希（FNV-1a），用于把自定义提示词纳入缓存键。
  static String _hash(String value) {
    var hash = 0x811c9dc5;
    for (final unit in value.codeUnits) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0xffffffff;
    }
    return hash.toRadixString(16);
  }

  static AiSummaryCacheEntry? read({
    required String bvid,
    required int cid,
    required String model,
    required String style,
    required Set<String> formats,
    String promptExtra = '',
  }) => readByKey(
    buildKey(
      bvid: bvid,
      cid: cid,
      model: model,
      style: style,
      formats: formats,
      promptExtra: promptExtra,
    ),
  );

  static AiSummaryCacheEntry? readByKey(String key) {
    final raw = GStorage.localCache.get(key);
    if (raw is! String) return null;
    try {
      final map = jsonDecode(raw);
      if (map is! Map) return null;
      final content = map['content'];
      if (content is! String || content.isEmpty) return null;
      return AiSummaryCacheEntry(
        content: content,
        model: map['model'] as String? ?? '',
        createdAt: (map['createdAt'] as num?)?.toInt() ?? 0,
        promptTokens: (map['promptTokens'] as num?)?.toInt() ?? 0,
        completionTokens: (map['completionTokens'] as num?)?.toInt() ?? 0,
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
    int promptTokens = 0,
    int completionTokens = 0,
    String promptExtra = '',
  }) {
    final key = buildKey(
      bvid: bvid,
      cid: cid,
      model: model,
      style: style,
      formats: formats,
      promptExtra: promptExtra,
    );
    return GStorage.localCache.put(
      key,
      jsonEncode({
        'content': content,
        'model': model,
        'createdAt': createdAt,
        'promptTokens': promptTokens,
        'completionTokens': completionTokens,
      }),
    );
  }

  /// 按已存在的 cacheKey 原样写入正文，用于从远端恢复。
  static Future<void> writeRaw({
    required String cacheKey,
    required String content,
    required String model,
    required int createdAt,
    int promptTokens = 0,
    int completionTokens = 0,
  }) {
    return GStorage.localCache.put(
      cacheKey,
      jsonEncode({
        'content': content,
        'model': model,
        'createdAt': createdAt,
        'promptTokens': promptTokens,
        'completionTokens': completionTokens,
      }),
    );
  }

  static Future<void> clearAll() async {
    final keys = GStorage.localCache.keys.where((key) {
      final name = key.toString();
      return name.startsWith(contentPrefix) ||
          name.startsWith(metaPrefix) ||
          name == legacyIndexKey;
    }).toList();
    for (final key in keys) {
      await GStorage.localCache.delete(key);
    }
  }

  static Future<void> deleteKey(String key) => GStorage.localCache.delete(key);
}
