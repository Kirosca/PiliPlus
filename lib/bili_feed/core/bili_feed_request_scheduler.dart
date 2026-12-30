import 'dart:async';
import 'dart:math' as math;

/// 选推频道请求类型（刷新优先级高于加载更多）
enum BiliFeedRequestType {
  loadMore,
  refresh,
}

class _ScheduledChannelTask<T> {
  final String channelId;
  int channelOrder;
  BiliFeedRequestType type;
  final int enqueuedSeq;
  int cancelGeneration;
  Future<T> Function(bool Function() isCancelled) runner;
  final List<Completer<T?>> completers = [];

  _ScheduledChannelTask({
    required this.channelId,
    required this.channelOrder,
    required this.type,
    required this.enqueuedSeq,
    required this.cancelGeneration,
    required this.runner,
    required Completer<T?> initialCompleter,
  }) {
    completers.add(initialCompleter);
  }

  void completeAll(T? value) {
    for (final c in completers) {
      if (!c.isCompleted) {
        c.complete(value);
      }
    }
  }

  void completeErrorAll(Object error, StackTrace stackTrace) {
    for (final c in completers) {
      if (!c.isCompleted) {
        c.completeError(error, stackTrace);
      }
    }
  }
}

/// 选推多频道有序请求调度器
///
/// - 全局单并发：同一时间最多执行 1 个频道的拉取任务，避免多频道并发触发风控
/// - 优先级：刷新优先于加载更多；同优先级按频道 `order` 升序执行
/// - 请求合并：同一频道已在排队时合并重复请求，若新请求为刷新则升级为刷新
/// - 安全取消：频道被禁用、删除或控制器销毁时，移除排队任务并标记在途任务取消
/// - 滑动窗口自适应节流：短时间跨频道累计请求越多，自动拉大请求间隔
/// - 全局风控熔断冷却：任意频道撞到风控后立即清空其他排队频道并进入全局冷却期
class BiliFeedRequestScheduler {
  static final BiliFeedRequestScheduler instance =
      BiliFeedRequestScheduler._();

  static const Duration _slidingWindow = Duration(seconds: 60);
  static const Duration _cooldownToastInterval = Duration(seconds: 4);

  final Duration betweenChannelsDelay;
  final Duration riskControlCooldown;
  final bool enableAdaptiveThrottle;
  final DateTime Function() _now;

  BiliFeedRequestScheduler._()
    : betweenChannelsDelay = const Duration(milliseconds: 400),
      riskControlCooldown = const Duration(seconds: 30),
      enableAdaptiveThrottle = true,
      _now = DateTime.now;

  /// 供单元测试创建独立调度器实例
  BiliFeedRequestScheduler.forTest({
    this.betweenChannelsDelay = Duration.zero,
    this.riskControlCooldown = Duration.zero,
    this.enableAdaptiveThrottle = false,
    DateTime Function()? nowProvider,
  }) : _now = nowProvider ?? DateTime.now;

  final Map<String, _ScheduledChannelTask<dynamic>> _pendingByChannel = {};
  final Map<String, int> _cancelGenerations = {};
  final List<DateTime> _recentRequestTimestamps = <DateTime>[];
  final math.Random _random = math.Random();
  DateTime? _cooldownUntil;
  DateTime? _lastCooldownToastAt;
  String? _activeChannelId;
  bool _isRunning = false;
  int _seqCounter = 0;

  /// 当前排队中的频道数量（便于测试与诊断）
  int get pendingCount => _pendingByChannel.length;

  /// 是否有任务正在执行
  bool get isRunning => _isRunning;

  void _pruneRequestWindow() {
    if (_recentRequestTimestamps.isEmpty) return;
    final cutoff = _now().subtract(_slidingWindow);
    _recentRequestTimestamps.removeWhere((t) => !t.isAfter(cutoff));
  }

  /// 记录一次真实网络搜索请求，用于跨频道滑动窗口自适应降速
  void recordNetworkRequest() {
    _pruneRequestWindow();
    _recentRequestTimestamps.add(_now());
  }

  /// 最近 60 秒内跨频道累计发起的搜索请求次数
  int get recentRequestCount {
    _pruneRequestWindow();
    return _recentRequestTimestamps.length;
  }

  /// 根据最近 60 秒累计请求频次返回自适应节流间隔：
  /// - <= 8 次：350~500ms（日常看 1~2 个频道流畅秒开）
  /// - 9~18 次：1000~1600ms（连续翻看多频道自动降速）
  /// - > 18 次：1800~2800ms（强防风控拟人节奏）
  Duration nextAdaptiveRequestDelay({math.Random? random}) {
    if (!enableAdaptiveThrottle) return Duration.zero;
    final rng = random ?? _random;
    final count = recentRequestCount;
    if (count <= 8) {
      return Duration(milliseconds: 350 + rng.nextInt(151));
    }
    if (count <= 18) {
      return Duration(milliseconds: 1000 + rng.nextInt(601));
    }
    return Duration(milliseconds: 1800 + rng.nextInt(1001));
  }

  Duration _resolveBetweenChannelsDelay() {
    if (betweenChannelsDelay <= Duration.zero) return Duration.zero;
    if (!enableAdaptiveThrottle) return betweenChannelsDelay;
    final count = recentRequestCount;
    if (count <= 8) return betweenChannelsDelay;
    if (count <= 18) return const Duration(milliseconds: 1200);
    return const Duration(milliseconds: 2000);
  }

  /// 当前是否处于全局风控冷却期
  bool get isInRiskControlCooldown {
    final until = _cooldownUntil;
    if (until == null) return false;
    if (!_now().isBefore(until)) {
      _cooldownUntil = null;
      return false;
    }
    return true;
  }

  /// 全局风控冷却剩余时长
  Duration get remainingCooldown {
    final until = _cooldownUntil;
    if (until == null) return Duration.zero;
    final diff = until.difference(_now());
    if (diff <= Duration.zero) {
      _cooldownUntil = null;
      return Duration.zero;
    }
    return diff;
  }

  /// 面向用户的友好风控冷却提示文案
  String get cooldownHintMessage {
    final secs = remainingCooldown.inSeconds.clamp(1, 300);
    return '请求较频繁触发风控，已暂停加载（约 $secs 秒后重试）';
  }

  /// 控制冷却期 Toast 频次，避免用户连续切 Tab 时重复刷屏
  bool shouldShowCooldownToast() {
    final now = _now();
    final last = _lastCooldownToastAt;
    if (last != null && now.difference(last) < _cooldownToastInterval) {
      return false;
    }
    _lastCooldownToastAt = now;
    return true;
  }

  /// 任意频道命中风控后立即触发全局冷却，并清空其他所有排队中的频道任务
  void tripRiskControlCooldown({Duration? duration}) {
    final effective = duration ?? riskControlCooldown;
    if (effective > Duration.zero) {
      final candidate = _now().add(effective);
      if (_cooldownUntil == null || candidate.isAfter(_cooldownUntil!)) {
        _cooldownUntil = candidate;
      }
    }
    cancelPending();
  }

  /// 清空全部尚未执行的排队任务（不影响当前在途任务与冷却状态）
  void cancelPending() {
    if (_pendingByChannel.isEmpty) return;
    final pendingTasks = _pendingByChannel.values.toList();
    _pendingByChannel.clear();
    for (final task in pendingTasks) {
      _cancelGenerations[task.channelId] =
          _currentGeneration(task.channelId) + 1;
      task.completeAll(null);
    }
  }

  /// 重置风控冷却期与滑动窗口计数
  void resetRiskControlState() {
    _cooldownUntil = null;
    _lastCooldownToastAt = null;
    _recentRequestTimestamps.clear();
  }

  int _currentGeneration(String channelId) =>
      _cancelGenerations[channelId] ?? 0;

  /// 判断指定频道的某个世代任务是否已被取消
  bool isCancelled(String channelId, int generation) =>
      _currentGeneration(channelId) != generation;

  /// 将一个频道的拉取任务入队调度
  ///
  /// 若任务在执行前或执行中被取消，返回 `null`。
  Future<T?> schedule<T>({
    required String channelId,
    required int channelOrder,
    required BiliFeedRequestType type,
    required Future<T> Function(bool Function() isCancelled) task,
  }) {
    if (isInRiskControlCooldown) {
      return Future<T?>.value(null);
    }
    final completer = Completer<T?>();
    final existing = _pendingByChannel[channelId];

    if (existing != null) {
      if (existing is _ScheduledChannelTask<T>) {
        // 同频道重复请求合并：刷新优先于加载更多
        existing
          ..channelOrder = channelOrder
          ..completers.add(completer);
        if (type == BiliFeedRequestType.refresh &&
            existing.type != BiliFeedRequestType.refresh) {
          existing
            ..type = BiliFeedRequestType.refresh
            ..runner = task;
        }
        return completer.future;
      }
      // 跨泛型任务覆写前先以 null 结束旧任务的所有等待方，避免旧 Future 永久挂起
      existing.completeAll(null);
    }

    final generation = _currentGeneration(channelId);
    final entry = _ScheduledChannelTask<T>(
      channelId: channelId,
      channelOrder: channelOrder,
      type: type,
      enqueuedSeq: ++_seqCounter,
      cancelGeneration: generation,
      runner: task,
      initialCompleter: completer,
    );
    _pendingByChannel[channelId] = entry;

    if (!_isRunning) {
      unawaited(_drainQueue());
    }
    return completer.future;
  }

  /// 取消指定频道的排队任务，并令该频道当前在途任务的取消检查生效
  void cancelChannel(String channelId) {
    _cancelGenerations[channelId] = _currentGeneration(channelId) + 1;
    final pending = _pendingByChannel.remove(channelId);
    pending?.completeAll(null);
  }

  /// 取消全部频道的排队与在途任务
  void cancelAll() {
    final ids = <String>{
      ..._pendingByChannel.keys,
      ..._cancelGenerations.keys,
      ?_activeChannelId,
    };
    for (final id in ids) {
      _cancelGenerations[id] = _currentGeneration(id) + 1;
    }
    final pendingTasks = _pendingByChannel.values.toList();
    _pendingByChannel.clear();
    for (final task in pendingTasks) {
      task.completeAll(null);
    }
    resetRiskControlState();
  }

  _ScheduledChannelTask<dynamic>? _pickNextTask() {
    if (_pendingByChannel.isEmpty) return null;
    final tasks = _pendingByChannel.values.toList()
      ..sort((a, b) {
        // 1. 刷新优先于加载更多
        final aRefresh = a.type == BiliFeedRequestType.refresh ? 0 : 1;
        final bRefresh = b.type == BiliFeedRequestType.refresh ? 0 : 1;
        if (aRefresh != bRefresh) return aRefresh.compareTo(bRefresh);
        // 2. 同优先级按频道排序 order 升序
        if (a.channelOrder != b.channelOrder) {
          return a.channelOrder.compareTo(b.channelOrder);
        }
        // 3. order 相同时按入队先后
        return a.enqueuedSeq.compareTo(b.enqueuedSeq);
      });
    final next = tasks.first;
    _pendingByChannel.remove(next.channelId);
    return next;
  }

  Future<void> _drainQueue() async {
    if (_isRunning) return;
    _isRunning = true;
    bool hasExecutedAny = false;

    try {
      while (true) {
        final next = _pickNextTask();
        if (next == null) break;

        if (isCancelled(next.channelId, next.cancelGeneration)) {
          next.completeAll(null);
          continue;
        }

        if (hasExecutedAny) {
          final delay = _resolveBetweenChannelsDelay();
          if (delay > Duration.zero) {
            await Future.delayed(delay);
            if (isCancelled(next.channelId, next.cancelGeneration) ||
                isInRiskControlCooldown) {
              next.completeAll(null);
              continue;
            }
          }
        }
        if (isInRiskControlCooldown) {
          next.completeAll(null);
          continue;
        }

        hasExecutedAny = true;
        final gen = next.cancelGeneration;
        final chId = next.channelId;
        _activeChannelId = chId;
        bool checkCancelled() => isCancelled(chId, gen);

        try {
          final result = await next.runner(checkCancelled);
          if (checkCancelled()) {
            next.completeAll(null);
          } else {
            next.completeAll(result);
          }
        } catch (e, st) {
          if (checkCancelled()) {
            next.completeAll(null);
          } else {
            next.completeErrorAll(e, st);
          }
        } finally {
          if (_activeChannelId == chId) {
            _activeChannelId = null;
          }
        }
      }
    } finally {
      _isRunning = false;
      // 若在 finally 边界有新任务入队，继续排空
      if (_pendingByChannel.isNotEmpty) {
        unawaited(_drainQueue());
      }
    }
  }
}
