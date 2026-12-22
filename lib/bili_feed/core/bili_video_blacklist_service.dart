import 'dart:convert';

import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:flutter/foundation.dart';
import 'package:get/get.dart';

/// 单视频拉黑记录条目
class BlacklistedVideoEntry {
  final String bvid;
  final String title;
  final String author;
  final int addedAt;

  const BlacklistedVideoEntry({
    required this.bvid,
    this.title = '',
    this.author = '',
    required this.addedAt,
  });

  Map<String, dynamic> toJson() => {
    'bvid': bvid,
    if (title.isNotEmpty) 'title': title,
    if (author.isNotEmpty) 'author': author,
    'addedAt': addedAt,
  };

  factory BlacklistedVideoEntry.fromJson(Map<String, dynamic> json) {
    return BlacklistedVideoEntry(
      bvid: (json['bvid'] ?? '').toString().trim(),
      title: (json['title'] ?? '').toString(),
      author: (json['author'] ?? '').toString(),
      addedAt: json['addedAt'] is int ? json['addedAt'] as int : 0,
    );
  }
}

/// 单视频黑名单服务（`blacklisted_bvids`）
///
/// 持久化至 `GStorage.setting`，内存维护小写 `bvid` Set 实现 O(1) 一票否决查询。
abstract final class BiliVideoBlacklistService {
  static const int maxEntries = 2000;

  static final List<BlacklistedVideoEntry> _entries = [];
  static final Set<String> _bvidSet = {};
  static bool _loaded = false;

  /// 供管理页及设置页响应式刷新计数与列表
  static final RxInt version = 0.obs;

  static String _normalize(String? bvid) => (bvid ?? '').trim().toLowerCase();

  /// 从 `GStorage.setting` 强制重新加载内存缓存并通知监听者（用于 WebDAV / 备份恢复）
  static void reload() {
    _loaded = false;
    _ensureLoaded();
    version.value++;
  }

  static void _ensureLoaded() {
    if (_loaded) return;
    _loaded = true;
    _entries.clear();
    _bvidSet.clear();
    try {
      final raw = GStorage.setting.get(SettingBoxKey.blacklistedBvids);
      if (raw is String && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          for (final item in decoded) {
            if (item is Map) {
              final map = item.map((k, v) => MapEntry(k.toString(), v));
              final entry = BlacklistedVideoEntry.fromJson(map);
              final key = _normalize(entry.bvid);
              if (key.isNotEmpty && _bvidSet.add(key)) {
                _entries.add(entry);
              }
            } else if (item is String) {
              final key = _normalize(item);
              if (key.isNotEmpty && _bvidSet.add(key)) {
                _entries.add(
                  BlacklistedVideoEntry(bvid: item.trim(), addedAt: 0),
                );
              }
            }
          }
        }
      }
    } catch (_) {
      // Hive 未初始化（如纯 Dart 单测）或数据异常时保持内存态安全运行
    }
  }

  static Future<void> _persist() async {
    try {
      final encoded = jsonEncode(_entries.map((e) => e.toJson()).toList());
      await GStorage.setting.put(SettingBoxKey.blacklistedBvids, encoded);
    } catch (_) {}
  }

  /// 当前已拉黑视频数量
  static int get count {
    _ensureLoaded();
    return _entries.length;
  }

  /// O(1) 判断视频是否在单视频黑名单中
  static bool isBlacklisted(String? bvid) {
    final key = _normalize(bvid);
    if (key.isEmpty) return false;
    _ensureLoaded();
    return _bvidSet.contains(key);
  }

  /// 获取全部黑名单条目（最新拉黑在前）
  static List<BlacklistedVideoEntry> getAll() {
    _ensureLoaded();
    return List.unmodifiable(_entries);
  }

  /// 拉黑单个视频（已存在时将其置顶并更新元信息）
  static Future<bool> add(
    String bvid, {
    String? title,
    String? author,
  }) async {
    final trimmed = bvid.trim();
    final key = _normalize(trimmed);
    if (key.isEmpty) return false;
    _ensureLoaded();

    final alreadyExists = _bvidSet.contains(key);
    if (alreadyExists) {
      _entries.removeWhere((e) => _normalize(e.bvid) == key);
    }
    _entries.insert(
      0,
      BlacklistedVideoEntry(
        bvid: trimmed,
        title: (title ?? '').trim(),
        author: (author ?? '').trim(),
        addedAt: DateTime.now().millisecondsSinceEpoch,
      ),
    );
    _bvidSet.add(key);

    if (_entries.length > maxEntries) {
      final evicted = _entries.sublist(maxEntries);
      _entries.removeRange(maxEntries, _entries.length);
      for (final item in evicted) {
        _bvidSet.remove(_normalize(item.bvid));
      }
    }

    await _persist();
    version.value++;
    return !alreadyExists;
  }

  /// 解除单个视频拉黑
  static Future<bool> remove(String bvid) async {
    final key = _normalize(bvid);
    if (key.isEmpty) return false;
    _ensureLoaded();
    if (!_bvidSet.remove(key)) return false;
    _entries.removeWhere((e) => _normalize(e.bvid) == key);
    await _persist();
    version.value++;
    return true;
  }

  /// 清空全部单视频黑名单
  static Future<void> clear() async {
    _ensureLoaded();
    _entries.clear();
    _bvidSet.clear();
    await _persist();
    version.value++;
  }

  @visibleForTesting
  static void resetForTest() {
    _entries.clear();
    _bvidSet.clear();
    _loaded = false;
    version.value++;
  }
}
