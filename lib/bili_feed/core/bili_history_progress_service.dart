import 'dart:async';
import 'dart:convert';

import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/http/user.dart';
import 'package:PiliPlus/models_new/history/data.dart';
import 'package:PiliPlus/utils/accounts.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:get/get.dart';

/// 单条观看历史进度记录
class HistoryProgressEntry {
  final int progress;
  final int duration;
  final int viewAt;

  const HistoryProgressEntry({
    required this.progress,
    required this.duration,
    required this.viewAt,
  });

  Map<String, dynamic> toJson() => {
    'p': progress,
    'd': duration,
    't': viewAt,
  };

  factory HistoryProgressEntry.fromJson(Map<String, dynamic> json) =>
      HistoryProgressEntry(
        progress: json['p'] is int ? json['p'] as int : 0,
        duration: json['d'] is int ? json['d'] as int : 0,
        viewAt: json['t'] is int ? json['t'] as int : 0,
      );
}

typedef HistoryPageFetcher =
    Future<LoadingState<HistoryData>> Function({
      int? max,
      int? viewAt,
      int ps,
    });

class _BvidSubscription {
  final ValueNotifier<int> notifier = ValueNotifier<int>(0);
  int refCount = 0;
}

/// 全站通用视频卡片观看历史进度服务
///
/// - 按账号 `mid` 隔离持久化本地缓存（最多保留最近 1500 条）
/// - 首次冷同步温和拉取最近 ~600 条（20 页 × 30 条，350ms 间隔），遇 412/网络错误立即熔断
/// - 后续启动增量同步命中本地 `latestViewAt` 即提前停止（通常仅 1 次请求）
/// - 播放器心跳上报时即时写入本地映射，返回列表秒级刷新
class BiliHistoryProgressService {
  BiliHistoryProgressService._();

  static final BiliHistoryProgressService instance =
      BiliHistoryProgressService._();

  static const int maxCachedEntries = 1500;
  static const int maxInitialSyncPages = 20;
  static const int pageSize = 30;
  static const Duration defaultPageDelay = Duration(milliseconds: 350);
  static const Duration defaultSaveThrottle = Duration(seconds: 30);
  static const String _cacheKeyPrefix = 'bili_history_progress_';

  /// 供 `CoverHistoryProgressBar` 局部响应式监听
  static final RxInt version = 0.obs;

  /// 安全触发 UI 刷新：若当前处于 Flutter 构建/销毁（widget tree locked）阶段，
  /// 则延迟到本帧结束后再递增版本号，避免 `dispose()` 中调用 `setState` 抛异常被吞。
  static void _notifyVersionChanged() {
    try {
      final binding = SchedulerBinding.instance;
      if (binding.schedulerPhase != SchedulerPhase.idle) {
        binding.addPostFrameCallback((_) {
          version.value++;
        });
        return;
      }
    } catch (_) {
      // 纯 Dart 单测未初始化 SchedulerBinding 时直接同步递增
    }
    version.value++;
  }

  final Map<String, HistoryProgressEntry> _entries = {};
  final Map<String, _BvidSubscription> _bvidSubscriptions = {};
  int? _loadedMid;
  int _latestViewAt = 0;
  bool _isSyncing = false;
  int? _syncingMid;
  int _syncGeneration = 0;
  bool _abortRequested = false;
  Timer? _saveTimer;
  int? _dirtyMid;

  /// 仅供单元测试覆盖分页拉取、账号 mid、翻页间隔与写盘节流间隔
  @visibleForTesting
  HistoryPageFetcher? debugFetchPage;

  @visibleForTesting
  int? Function()? debugMidProvider;

  @visibleForTesting
  Duration? debugPageDelay;

  @visibleForTesting
  Duration? debugSaveThrottle;

  @visibleForTesting
  bool? debugEnabledOverride;

  bool get isEnabled => debugEnabledOverride ?? Pref.showHistoryProgress;

  int get cachedCount => _entries.length;

  int get latestViewAt => _latestViewAt;

  @visibleForTesting
  int get activeBvidNotifierCount => _bvidSubscriptions.length;

  /// 为指定 `bvid` 获取细粒度进度监听（须与 [releaseBvidNotifier] 成对调用）
  ValueNotifier<int>? acquireBvidNotifier(String? bvid) {
    final key = _normalizeBvid(bvid);
    if (key.isEmpty) return null;
    final sub = _bvidSubscriptions.putIfAbsent(key, _BvidSubscription.new);
    sub.refCount++;
    return sub.notifier;
  }

  /// 释放指定 `bvid` 的细粒度进度监听，引用计数归零时销毁并移除
  void releaseBvidNotifier(String? bvid) {
    final key = _normalizeBvid(bvid);
    if (key.isEmpty) return;
    final sub = _bvidSubscriptions[key];
    if (sub == null) return;
    sub.refCount--;
    if (sub.refCount <= 0) {
      _bvidSubscriptions.remove(key);
      sub.notifier.dispose();
    }
  }

  void _notifyBvidChanged(String key) {
    final sub = _bvidSubscriptions[key];
    if (sub == null) return;
    final notifier = sub.notifier;
    try {
      final binding = SchedulerBinding.instance;
      if (binding.schedulerPhase != SchedulerPhase.idle) {
        binding.addPostFrameCallback((_) {
          if (_bvidSubscriptions[key]?.notifier == notifier) {
            notifier.value++;
          }
        });
        return;
      }
    } catch (_) {
      // 纯 Dart 单测未初始化 SchedulerBinding 时直接同步递增
    }
    notifier.value++;
  }

  static String _normalizeBvid(String? bvid) =>
      (bvid ?? '').trim().toLowerCase();

  int? _currentMid() {
    if (debugMidProvider != null) return debugMidProvider!();
    try {
      final acc = Accounts.history;
      if (!acc.isLogin || acc.mid <= 0) return null;
      return acc.mid;
    } catch (_) {
      return null;
    }
  }

  /// 将 B 站历史进度秒数归一化为 `[0.02, 1.0]` 比例（未观看返回 `null`）
  static double? computeProgressRatio({
    required int progress,
    required int duration,
  }) {
    if (progress == -1) return 1.0;
    if (progress <= 0 || duration <= 0) return null;
    final ratio = progress / duration;
    if (ratio >= 0.95) return 1.0;
    return ratio.clamp(0.02, 1.0);
  }

  /// 查询指定 `bvid` 的观看历史条目（开关关闭或无记录时返回 `null`）
  HistoryProgressEntry? entryFor(String? bvid) {
    if (!isEnabled) return null;
    final key = _normalizeBvid(bvid);
    if (key.isEmpty) return null;
    final mid = _currentMid();
    if (mid == null) return null;
    if (_loadedMid != mid) {
      _loadCacheForMid(mid);
    }
    return _entries[key];
  }

  /// 查询指定 `bvid` 的封面进度条比例（开关关闭或无记录时返回 `null`）
  double? progressRatioFor(String? bvid, {int? fallbackDuration}) {
    final entry = entryFor(bvid);
    if (entry == null) return null;
    final duration = entry.duration > 0
        ? entry.duration
        : (fallbackDuration ?? 0);
    return computeProgressRatio(progress: entry.progress, duration: duration);
  }

  void _loadCacheForMid(int mid) {
    if (_dirtyMid != null && _dirtyMid == _loadedMid && _loadedMid != mid) {
      flushCache();
    }
    _loadedMid = mid;
    _entries.clear();
    _latestViewAt = 0;
    try {
      final raw = GStorage.localCache.get('$_cacheKeyPrefix$mid');
      if (raw is String && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          final latest = decoded['latestViewAt'];
          if (latest is int && latest > 0) {
            _latestViewAt = latest;
          }
          final items = decoded['items'];
          if (items is Map) {
            items.forEach((k, v) {
              if (v is Map) {
                final map = v.map((ek, ev) => MapEntry(ek.toString(), ev));
                final entry = HistoryProgressEntry.fromJson(map);
                final key = _normalizeBvid(k.toString());
                if (key.isNotEmpty) {
                  _entries[key] = entry;
                }
              }
            });
          }
        }
      }
    } catch (_) {}
  }

  void _saveCacheForMid(int mid) {
    try {
      // 超出上限时按 viewAt 保留最新 maxCachedEntries 条
      if (_entries.length > maxCachedEntries) {
        final sorted = _entries.entries.toList()
          ..sort((a, b) => b.value.viewAt.compareTo(a.value.viewAt));
        _entries
          ..clear()
          ..addEntries(sorted.take(maxCachedEntries));
      }
      final payload = jsonEncode({
        'latestViewAt': _latestViewAt,
        'items': _entries.map((k, v) => MapEntry(k, v.toJson())),
      });
      GStorage.localCache.put('$_cacheKeyPrefix$mid', payload);
    } catch (_) {}
  }

  void _cancelSaveTimer() {
    _saveTimer?.cancel();
    _saveTimer = null;
  }

  void _scheduleSaveForMid(int mid) {
    _dirtyMid = mid;
    if (_saveTimer?.isActive == true) return;
    final throttle = debugSaveThrottle ?? defaultSaveThrottle;
    if (throttle <= Duration.zero) {
      flushCache();
      return;
    }
    _saveTimer = Timer(throttle, () {
      _saveTimer = null;
      flushCache();
    });
  }

  /// 立即将待落盘的本地进度缓存写入磁盘并取消节流 Timer
  void flushCache() {
    _cancelSaveTimer();
    final mid = _dirtyMid;
    if (mid == null) return;
    _dirtyMid = null;
    if (_loadedMid == mid) {
      _saveCacheForMid(mid);
    }
  }

  /// 启动或开启开关时加载本地缓存并温和执行增量同步
  Future<void> initAndSync() async {
    if (!isEnabled) return;
    final mid = _currentMid();
    if (mid == null) return;
    if (_loadedMid != mid) {
      _loadCacheForMid(mid);
      _notifyVersionChanged();
    }
    if (_isSyncing && _syncingMid == mid) return;

    final gen = ++_syncGeneration;
    _isSyncing = true;
    _syncingMid = mid;
    _abortRequested = false;
    final prevLatestViewAt = _latestViewAt;
    int? cursorMax;
    int? cursorViewAt;
    int newestSeenViewAt = prevLatestViewAt;
    bool anyUpdated = false;

    bool abortedByError = false;
    try {
      for (int page = 0; page < maxInitialSyncPages; page++) {
        if (_abortRequested ||
            gen != _syncGeneration ||
            !isEnabled ||
            _currentMid() != mid) {
          break;
        }
        if (page > 0) {
          final delay = debugPageDelay ?? defaultPageDelay;
          if (delay > Duration.zero) {
            await Future<void>.delayed(delay);
          }
          if (_abortRequested ||
              gen != _syncGeneration ||
              !isEnabled ||
              _currentMid() != mid) {
            break;
          }
        }

        final res = debugFetchPage != null
            ? await debugFetchPage!(
                max: cursorMax,
                viewAt: cursorViewAt,
                ps: pageSize,
              )
            : await UserHttp.historyList(
                type: 'archive',
                max: cursorMax,
                viewAt: cursorViewAt,
                ps: pageSize,
              );

        if (_abortRequested ||
            gen != _syncGeneration ||
            !isEnabled ||
            _currentMid() != mid) {
          break;
        }

        if (res case Success(:final response)) {
          final list = response.list;
          if (list == null || list.isEmpty) {
            break;
          }

          bool reachedPreviousWatermark = false;
          for (final item in list) {
            final itemViewAt = item.viewAt ?? 0;
            if (itemViewAt > newestSeenViewAt) {
              newestSeenViewAt = itemViewAt;
            }
            if (prevLatestViewAt > 0 && itemViewAt <= prevLatestViewAt) {
              reachedPreviousWatermark = true;
              break;
            }
            final bvid = _normalizeBvid(item.history.bvid);
            if (bvid.isEmpty) continue;
            final progress = item.progress ?? 0;
            final duration = item.duration ?? 0;
            if (progress == 0) continue;
            _entries[bvid] = HistoryProgressEntry(
              progress: progress,
              duration: duration,
              viewAt: itemViewAt,
            );
            anyUpdated = true;
          }

          if (reachedPreviousWatermark || list.length < pageSize) {
            break;
          }
          final last = list.last;
          cursorMax = last.history.oid;
          cursorViewAt = last.viewAt;
          if (cursorMax == null || cursorViewAt == null || cursorViewAt == 0) {
            break;
          }
        } else {
          // 遇到 412 / 风控 / 网络异常立即熔断停止翻页
          abortedByError = true;
          break;
        }
      }

      if (gen == _syncGeneration && _currentMid() == mid) {
        // 首次冷同步（prevLatestViewAt == 0）中途遭遇风控/异常熔断时，不推进水位，
        // 以便下次启动继续完成剩余历史回填，同时保留已拉取到的条目
        final shouldAdvanceWatermark =
            !(prevLatestViewAt == 0 && abortedByError);
        if (shouldAdvanceWatermark && newestSeenViewAt > _latestViewAt) {
          _latestViewAt = newestSeenViewAt;
        }
        if (anyUpdated ||
            (shouldAdvanceWatermark && newestSeenViewAt > prevLatestViewAt)) {
          _cancelSaveTimer();
          _dirtyMid = null;
          _saveCacheForMid(mid);
          _notifyVersionChanged();
        }
      }
    } finally {
      if (gen == _syncGeneration) {
        _isSyncing = false;
        _syncingMid = null;
      }
    }
  }

  /// 播放器心跳/预热/退场时即时写入本地观看进度，仅刷新目标 `bvid` 卡片
  void recordLocalProgress({
    required String? bvid,
    required int progress,
    int? duration,
    bool flushImmediately = false,
  }) {
    if (!isEnabled) return;
    final key = _normalizeBvid(bvid);
    if (key.isEmpty || progress == 0) return;
    final mid = _currentMid();
    if (mid == null) return;
    if (_loadedMid != mid) {
      _loadCacheForMid(mid);
    }
    final existing = _entries[key];
    final resolvedDuration = (duration != null && duration > 0)
        ? duration
        : (existing?.duration ?? 0);
    final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    _entries[key] = HistoryProgressEntry(
      progress: progress,
      duration: resolvedDuration,
      viewAt: nowSec,
    );
    if (flushImmediately || progress == -1) {
      _cancelSaveTimer();
      _dirtyMid = null;
      _saveCacheForMid(mid);
    } else {
      _scheduleSaveForMid(mid);
    }
    _notifyBvidChanged(key);
  }

  /// 响应账号登录、退出或心跳账号切换
  void onAccountChanged() {
    final mid = _currentMid();
    if (mid == _loadedMid) return;
    if (_dirtyMid != null && _dirtyMid == _loadedMid) {
      flushCache();
    } else {
      _cancelSaveTimer();
      _dirtyMid = null;
    }
    _abortRequested = true;
    _syncGeneration++;
    _isSyncing = false;
    _syncingMid = null;
    if (mid == null) {
      _loadedMid = null;
      _entries.clear();
      _latestViewAt = 0;
      _notifyVersionChanged();
      return;
    }
    _loadCacheForMid(mid);
    _notifyVersionChanged();
    if (isEnabled) {
      unawaited(initAndSync());
    }
  }

  /// 响应「定制设置」内开关变化
  void onToggleChanged(bool enabled) {
    if (!enabled) {
      _abortRequested = true;
      flushCache();
      _notifyVersionChanged();
    } else {
      _notifyVersionChanged();
      unawaited(initAndSync());
    }
  }

  @visibleForTesting
  void resetForTest() {
    _cancelSaveTimer();
    _dirtyMid = null;
    for (final sub in _bvidSubscriptions.values) {
      sub.notifier.dispose();
    }
    _bvidSubscriptions.clear();
    _entries.clear();
    _loadedMid = null;
    _latestViewAt = 0;
    _isSyncing = false;
    _syncingMid = null;
    _syncGeneration = 0;
    _abortRequested = false;
    debugFetchPage = null;
    debugMidProvider = null;
    debugPageDelay = null;
    debugSaveThrottle = null;
    debugEnabledOverride = null;
    version.value++;
  }
}
