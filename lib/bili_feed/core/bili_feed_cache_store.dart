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

  /// 清理测试状态
  @visibleForTesting
  void resetForTest() {
    for (final timer in _debounceTimers.values) {
      timer.cancel();
    }
    _debounceTimers.clear();
    _pendingSaves.clear();
    _writeQueues.clear();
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

  String _safeFileName(String channelId) {
    final sanitized = channelId.replaceAll(RegExp(r'[^a-zA-Z0-9_\-]'), '_');
    return sanitized.isEmpty ? 'default' : sanitized;
  }

  Future<File?> _resolveChannelFile(
    String channelId, {
    bool createDir = false,
  }) async {
    final dir = await _resolveCacheDir(create: createDir);
    if (dir == null) return null;
    return File(p.join(dir.path, '${_safeFileName(channelId)}.json'));
  }

  /// 异步读取指定频道的完整独立缓存（列表 + 库存 buffer）
  Future<BiliFeedChannelCachePayload?> load(String channelId) async {
    try {
      // 若内存里有尚未落盘的最新待写快照，直接优先返回，避免读到旧盘数据
      final pending = _pendingSaves[channelId];
      if (pending != null) {
        return _decodePayloadMap({
          'version': _schemaVersion,
          if (pending.configFingerprint != null)
            'configFingerprint': pending.configFingerprint,
          'items': pending.itemsJson,
          'buffers': pending.buffersJson,
        });
      }

      final file = await _resolveChannelFile(channelId);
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
    _pendingSaves[channelId] = _buildPendingSave(
      items: items,
      buffers: buffers,
      maxItems: maxItems,
      configFingerprint: configFingerprint,
    );
    _debounceTimers[channelId]?.cancel();
    _debounceTimers[channelId] = Timer(_saveDebounce, () {
      _debounceTimers.remove(channelId);
      unawaited(flushChannel(channelId));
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
    _debounceTimers.remove(channelId)?.cancel();
    _pendingSaves[channelId] = _buildPendingSave(
      items: items,
      buffers: buffers,
      maxItems: maxItems,
      configFingerprint: configFingerprint,
    );
    return flushChannel(channelId);
  }

  /// 立即落盘指定频道待写入的缓存数据
  Future<void> flushChannel(String channelId) {
    _debounceTimers.remove(channelId)?.cancel();
    final pending = _pendingSaves.remove(channelId);
    if (pending == null) {
      return _writeQueues[channelId] ?? Future<void>.value();
    }

    final prev = _writeQueues[channelId] ?? Future<void>.value();
    final next = prev.then((_) => _writeAtomic(channelId, pending));
    _writeQueues[channelId] = next.whenComplete(() {
      if (identical(_writeQueues[channelId], next)) {
        _writeQueues.remove(channelId);
      }
    });
    return next;
  }

  /// 立即落盘所有频道待写入的缓存数据（用于 App 退后台/生命周期暂停）
  Future<void> flushAll() async {
    final ids = <String>{
      ..._pendingSaves.keys,
      ..._debounceTimers.keys,
      ..._writeQueues.keys,
    };
    if (ids.isEmpty) return;
    await Future.wait(ids.map(flushChannel));
  }

  Future<void> _writeAtomic(
    String channelId,
    _PendingChannelSave payload,
  ) async {
    try {
      final file = await _resolveChannelFile(channelId, createDir: true);
      if (file == null) return;
      final encoded = jsonEncode({
        'version': _schemaVersion,
        if (payload.configFingerprint != null)
          'configFingerprint': payload.configFingerprint,
        'items': payload.itemsJson,
        'buffers': payload.buffersJson,
      });
      final tmpFile = File('${file.path}.tmp');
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
    } catch (_) {}
  }

  /// 删除指定频道的独立缓存文件并取消待写任务
  Future<void> delete(String channelId) {
    _debounceTimers.remove(channelId)?.cancel();
    _pendingSaves.remove(channelId);

    final prev = _writeQueues[channelId] ?? Future<void>.value();
    final next = prev.then((_) async {
      try {
        final file = await _resolveChannelFile(channelId);
        if (file == null) return;
        if (file.existsSync()) {
          await file.delete();
        }
        final tmpFile = File('${file.path}.tmp');
        if (tmpFile.existsSync()) {
          await tmpFile.delete();
        }
      } catch (_) {}
    });
    _writeQueues[channelId] = next.whenComplete(() {
      if (identical(_writeQueues[channelId], next)) {
        _writeQueues.remove(channelId);
      }
    });
    return next;
  }
}
