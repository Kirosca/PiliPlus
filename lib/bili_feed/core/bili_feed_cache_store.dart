import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:PiliPlus/bili_feed/model/bili_feed_video_item.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// 单个选推频道的完整本地缓存快照（已展示列表 + 各规则未展示库存 buffer）
class BiliFeedChannelCachePayload {
  final List<BiliFeedVideoItemModel> items;
  final Map<String, List<BiliFeedVideoItemModel>> buffers;

  /// 落盘时对应的频道配置指纹（语法开关 + 内容筛选 + 排序方式），旧版缓存为 null
  final String? configFingerprint;

  const BiliFeedChannelCachePayload({
    required this.items,
    required this.buffers,
    this.configFingerprint,
  });

  bool get isEmpty => items.isEmpty && buffers.isEmpty;
}

class _PendingChannelSave {
  final List<Map<String, dynamic>> itemsJson;
  final Map<String, List<Map<String, dynamic>>> buffersJson;
  final String? configFingerprint;

  const _PendingChannelSave({
    required this.itemsJson,
    required this.buffersJson,
    this.configFingerprint,
  });
}

/// 选推频道独立文件缓存仓库
///
/// - 每个频道对应一个独立的 JSON 文件（`<supportDir>/bili_feed_cache/<channelId>.json`），
///   按需懒加载，不占用 App 冷启动时的 Hive 内存。
/// - 同时保存「已展示的完整视频列表」与「各规则尚未展示的库存 buffer」，
///   重启 App 或切换频道后优先消耗本地库存，大幅减少对 B 站搜索接口的重复请求与风控概率。
/// - 写盘采用防抖合并 + 临时文件原子替换，并支持退后台/销毁时立即 flush。
class BiliFeedCacheStore {
  BiliFeedCacheStore._();

  static final BiliFeedCacheStore instance = BiliFeedCacheStore._();

  static const int _schemaVersion = 1;
  static const int _maxBufferPerRule = 200;
  static const Duration _saveDebounce = Duration(milliseconds: 450);

  /// 仅供单元测试注入缓存根目录；未设置时使用 `getApplicationSupportDirectory()`
  @visibleForTesting
  Future<Directory?> Function()? debugDirectoryProvider;

  final Map<String, Timer> _debounceTimers = {};
  final Map<String, _PendingChannelSave> _pendingSaves = {};
  final Map<String, Future<void>> _writeQueues = {};
  Future<void>? _clearAllFuture;
  int _tmpFileSeq = 0;

  /// 仅供单元测试检查在途写队列是否已完全回收
  @visibleForTesting
  int get debugWriteQueueLength => _writeQueues.length;

  /// 仅供单元测试验证频道 ID 对应的安全文件名（不含扩展名）
  @visibleForTesting
  String debugSafeFileName(String channelId) => _safeFileName(channelId);

  /// 清理测试状态
  @visibleForTesting
  void resetForTest() {
    for (final timer in _debounceTimers.values) {
      timer.cancel();
    }
    _debounceTimers.clear();
    _pendingSaves.clear();
    _writeQueues.clear();
    _clearAllFuture = null;
    _tmpFileSeq = 0;
    debugDirectoryProvider = null;
  }

  Future<Directory?> _resolveCacheDir({bool create = false}) async {
    try {
      final baseDir = debugDirectoryProvider != null
          ? await debugDirectoryProvider!()
          : await getApplicationSupportDirectory();
      if (baseDir == null) return null;
      final dir = Directory(p.join(baseDir.path, 'bili_feed_cache'));
      if (create && !dir.existsSync()) {
        await dir.create(recursive: true);
      }
      return dir;
    } catch (_) {
      // 无平台通道的纯 Dart 测试环境安静降级，不抛出 MissingPluginException
      return null;
    }
  }

  static String _fnv1a32Hex(String input) {
    var hash = 0x811c9dc5;
    for (final byte in utf8.encode(input)) {
      hash ^= byte;
      hash = (hash * 0x01000193) & 0xffffffff;
    }
    return hash.toRadixString(16).padLeft(8, '0');
  }

  String _safeFileName(String channelId) {
    if (channelId.isEmpty) return 'default';
    final sanitized = channelId.replaceAll(RegExp(r'[^a-zA-Z0-9_\-]'), '_');
    if (sanitized == channelId) return sanitized;
    final hash = _fnv1a32Hex(channelId);
    final prefix = sanitized.isEmpty ? 'ch' : sanitized;
    return '${prefix}_$hash';
  }

  Future<File?> _resolveFileByKey(
    String safeKey, {
    bool createDir = false,
  }) async {
    final dir = await _resolveCacheDir(create: createDir);
    if (dir == null) return null;
    return File(p.join(dir.path, '$safeKey.json'));
  }

  BiliFeedChannelCachePayload _decodePending(_PendingChannelSave pending) {
    return _decodePayloadMap({
      'version': _schemaVersion,
      if (pending.configFingerprint != null)
        'configFingerprint': pending.configFingerprint,
      'items': pending.itemsJson,
      'buffers': pending.buffersJson,
    });
  }

  /// 异步读取指定频道的完整独立缓存（列表 + 库存 buffer）
  Future<BiliFeedChannelCachePayload?> load(String channelId) async {
    try {
      final key = _safeFileName(channelId);
      while (true) {
        // 若内存里有尚未落盘的最新待写快照，直接优先返回，避免读到旧盘数据
        final pending = _pendingSaves[key];
        if (pending != null) {
          return _decodePending(pending);
        }
        // 等待在途的全局清空或单频道写盘/删除完成，避免读到旧盘或删半截的文件
        final clearFuture = _clearAllFuture;
        if (clearFuture != null) {
          await clearFuture;
          continue;
        }
        final inFlight = _writeQueues[key];
        if (inFlight != null) {
          await inFlight;
          continue;
        }
        break;
      }

      final file = await _resolveFileByKey(key);
      if (file == null || !file.existsSync()) return null;

      final rawText = await file.readAsString();
      if (rawText.isEmpty) return null;
      final decoded = jsonDecode(rawText);
      if (decoded is! Map) return null;
      return _decodePayloadMap(Map<String, dynamic>.from(decoded));
    } catch (_) {
      return null;
    }
  }

  BiliFeedChannelCachePayload _decodePayloadMap(Map<String, dynamic> map) {
    final items = <BiliFeedVideoItemModel>[];
    final rawItems = map['items'];
    if (rawItems is List) {
      for (final entry in rawItems) {
        if (entry is Map) {
          try {
            items.add(
              BiliFeedVideoItemModel.fromJson(
                Map<String, dynamic>.from(entry),
              ),
            );
          } catch (_) {}
        }
      }
    }

    final buffers = <String, List<BiliFeedVideoItemModel>>{};
    final rawBuffers = map['buffers'];
    if (rawBuffers is Map) {
      for (final entry in rawBuffers.entries) {
        final ruleId = entry.key.toString();
        final list = entry.value;
        if (ruleId.isEmpty || list is! List || list.isEmpty) continue;
        final parsed = <BiliFeedVideoItemModel>[];
        for (final rawItem in list) {
          if (rawItem is Map) {
            try {
              parsed.add(
                BiliFeedVideoItemModel.fromJson(
                  Map<String, dynamic>.from(rawItem),
                ),
              );
            } catch (_) {}
          }
        }
        if (parsed.isNotEmpty) {
          buffers[ruleId] = parsed;
        }
      }
    }

    return BiliFeedChannelCachePayload(
      items: items,
      buffers: buffers,
      configFingerprint: map['configFingerprint'] is String
          ? map['configFingerprint'] as String
          : null,
    );
  }

  _PendingChannelSave _buildPendingSave({
    required List<BiliFeedVideoItemModel> items,
    required Map<String, List<BiliFeedVideoItemModel>> buffers,
    int? maxItems,
    String? configFingerprint,
  }) {
    final iterable = (maxItems != null && maxItems > 0 && items.length > maxItems)
        ? items.take(maxItems)
        : items;
    final itemsJson = iterable.map((e) => e.toJson()).toList(growable: false);

    final buffersJson = <String, List<Map<String, dynamic>>>{};
    for (final entry in buffers.entries) {
      if (entry.value.isEmpty) continue;
      buffersJson[entry.key] = entry.value
          .take(_maxBufferPerRule)
          .map((e) => e.toJson())
          .toList(growable: false);
    }

    return _PendingChannelSave(
      itemsJson: itemsJson,
      buffersJson: buffersJson,
      configFingerprint: configFingerprint,
    );
  }

  /// 防抖调度异步落盘（高频上拉/删除时自动合并写入，降低 I/O 开销）
  void scheduleSave({
    required String channelId,
    required List<BiliFeedVideoItemModel> items,
    required Map<String, List<BiliFeedVideoItemModel>> buffers,
    int? maxItems,
    String? configFingerprint,
  }) {
    final key = _safeFileName(channelId);
    _pendingSaves[key] = _buildPendingSave(
      items: items,
      buffers: buffers,
      maxItems: maxItems,
      configFingerprint: configFingerprint,
    );
    _debounceTimers[key]?.cancel();
    _debounceTimers[key] = Timer(_saveDebounce, () {
      _debounceTimers.remove(key);
      unawaited(_flushByKey(key));
    });
  }

  /// 立即将指定频道快照原子写入磁盘（供关键节点或单元测试使用）
  Future<void> saveNow({
    required String channelId,
    required List<BiliFeedVideoItemModel> items,
    required Map<String, List<BiliFeedVideoItemModel>> buffers,
    int? maxItems,
    String? configFingerprint,
  }) {
    final key = _safeFileName(channelId);
    _debounceTimers.remove(key)?.cancel();
    _pendingSaves[key] = _buildPendingSave(
      items: items,
      buffers: buffers,
      maxItems: maxItems,
      configFingerprint: configFingerprint,
    );
    return _flushByKey(key);
  }

  /// 立即落盘指定频道待写入的缓存数据
  Future<void> flushChannel(String channelId) =>
      _flushByKey(_safeFileName(channelId));

  Future<void> _flushByKey(String key) {
    _debounceTimers.remove(key)?.cancel();
    final pending = _pendingSaves.remove(key);
    if (pending == null) {
      return _writeQueues[key] ?? Future<void>.value();
    }

    final prev = _writeQueues[key] ?? Future<void>.value();
    late final Future<void> queued;
    queued = prev.then((_) => _writeAtomic(key, pending)).whenComplete(() {
      if (identical(_writeQueues[key], queued)) {
        _writeQueues.remove(key);
      }
    });
    _writeQueues[key] = queued;
    return queued;
  }

  /// 立即落盘所有频道待写入的缓存数据（用于 App 退后台/生命周期暂停）
  Future<void> flushAll() async {
    final keys = <String>{
      ..._pendingSaves.keys,
      ..._debounceTimers.keys,
      ..._writeQueues.keys,
    };
    if (keys.isEmpty) return;
    await Future.wait(keys.map(_flushByKey));
  }

  Future<void> _writeAtomic(
    String safeKey,
    _PendingChannelSave payload,
  ) async {
    File? tmpFile;
    try {
      final file = await _resolveFileByKey(safeKey, createDir: true);
      if (file == null) return;
      final encoded = jsonEncode({
        'version': _schemaVersion,
        if (payload.configFingerprint != null)
          'configFingerprint': payload.configFingerprint,
        'items': payload.itemsJson,
        'buffers': payload.buffersJson,
      });
      tmpFile = File(
        '${file.path}.${DateTime.now().microsecondsSinceEpoch}.${++_tmpFileSeq}.tmp',
      );
      await tmpFile.writeAsString(encoded, flush: true);
      if (file.existsSync()) {
        try {
          await tmpFile.rename(file.path);
          return;
        } catch (_) {
          // Windows 上若目标文件已存在，rename 可能失败，回退先删再重命名
          await file.delete();
        }
      }
      await tmpFile.rename(file.path);
    } catch (_) {
      try {
        if (tmpFile != null && tmpFile.existsSync()) {
          await tmpFile.delete();
        }
      } catch (_) {}
    }
  }

  /// 提取缓存文件名对应的 safeKey（支持 `<key>.json`、`<key>.json.tmp`、`<key>.json.<ts>.<seq>.tmp`）
  static String? _extractSafeKeyFromFileName(String fileName) {
    final idx = fileName.indexOf('.json');
    if (idx <= 0) return null;
    final rest = fileName.substring(idx);
    if (rest == '.json' || rest.endsWith('.tmp')) {
      return fileName.substring(0, idx);
    }
    return null;
  }

  /// 删除指定频道的独立缓存文件并取消待写任务
  Future<void> delete(String channelId) {
    final key = _safeFileName(channelId);
    _debounceTimers.remove(key)?.cancel();
    _pendingSaves.remove(key);

    final prev = _writeQueues[key] ?? Future<void>.value();
    late final Future<void> queued;
    queued = prev
        .then((_) async {
          try {
            final dir = await _resolveCacheDir();
            if (dir == null || !dir.existsSync()) return;
            final file = File(p.join(dir.path, '$key.json'));
            if (file.existsSync()) {
              await file.delete();
            }
            // 同步清理可能残留的任意 `.tmp` 文件
            for (final entity in dir.listSync(followLinks: false)) {
              if (entity is! File) continue;
              final name = p.basename(entity.path);
              if (name.startsWith('$key.json.') && name.endsWith('.tmp')) {
                try {
                  await entity.delete();
                } catch (_) {}
              }
            }
          } catch (_) {}
        })
        .whenComplete(() {
          if (identical(_writeQueues[key], queued)) {
            _writeQueues.remove(key);
          }
        });
    _writeQueues[key] = queued;
    return queued;
  }

  /// 清空全部频道的待写缓存与独立磁盘缓存文件（供全量配置恢复/清理缓存时调用）
  Future<void> clearAll() {
    for (final timer in _debounceTimers.values) {
      timer.cancel();
    }
    _debounceTimers.clear();
    _pendingSaves.clear();

    final inFlight = List<Future<void>>.from(_writeQueues.values);
    final prevClear = _clearAllFuture;
    late final Future<void> clearing;
    clearing = Future<void>(() async {
      if (prevClear != null) {
        try {
          await prevClear;
        } catch (_) {}
      }
      if (inFlight.isNotEmpty) {
        try {
          await Future.wait(inFlight);
        } catch (_) {}
      }
      try {
        final dir = await _resolveCacheDir();
        if (dir == null || !dir.existsSync()) return;
        for (final entity in dir.listSync(followLinks: false)) {
          if (entity is! File) continue;
          final key = _extractSafeKeyFromFileName(p.basename(entity.path));
          if (key == null) continue;
          // 若清理期间有新写入任务到达，保留新写入的文件
          if (_pendingSaves.containsKey(key) || _writeQueues.containsKey(key)) {
            continue;
          }
          try {
            await entity.delete();
          } catch (_) {}
        }
      } catch (_) {}
    }).whenComplete(() {
      if (identical(_clearAllFuture, clearing)) {
        _clearAllFuture = null;
      }
    });
    _clearAllFuture = clearing;
    return clearing;
  }

  /// 清理不属于 [validChannelIds] 的所有孤儿磁盘缓存文件与待写任务
  Future<void> pruneExcept(Set<String> validChannelIds) async {
    final validKeys = validChannelIds.map(_safeFileName).toSet();
    final staleKeys = <String>{
      for (final k in _debounceTimers.keys)
        if (!validKeys.contains(k)) k,
      for (final k in _pendingSaves.keys)
        if (!validKeys.contains(k)) k,
      for (final k in _writeQueues.keys)
        if (!validKeys.contains(k)) k,
    };

    for (final k in staleKeys) {
      _debounceTimers.remove(k)?.cancel();
      _pendingSaves.remove(k);
    }

    final staleFutures = <Future<void>>[
      for (final k in staleKeys) ?_writeQueues[k],
    ];
    if (staleFutures.isNotEmpty) {
      try {
        await Future.wait(staleFutures);
      } catch (_) {}
    }

    try {
      final dir = await _resolveCacheDir();
      if (dir == null || !dir.existsSync()) return;
      for (final entity in dir.listSync(followLinks: false)) {
        if (entity is! File) continue;
        final key = _extractSafeKeyFromFileName(p.basename(entity.path));
        if (key == null || validKeys.contains(key)) continue;
        if (_pendingSaves.containsKey(key) || _writeQueues.containsKey(key)) {
          continue;
        }
        try {
          await entity.delete();
        } catch (_) {}
      }
    } catch (_) {}
  }
}
