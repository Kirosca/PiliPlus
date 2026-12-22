import 'dart:async';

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
class BiliFeedRequestScheduler {
  static final BiliFeedRequestScheduler instance =
      BiliFeedRequestScheduler._();

  final Duration betweenChannelsDelay;

  BiliFeedRequestScheduler._()
      : betweenChannelsDelay = const Duration(milliseconds: 180);

  /// 供单元测试创建独立调度器实例
  BiliFeedRequestScheduler.forTest({
    this.betweenChannelsDelay = Duration.zero,
  });

  final Map<String, _ScheduledChannelTask<dynamic>> _pendingByChannel = {};
  final Map<String, int> _cancelGenerations = {};
  String? _activeChannelId;
  bool _isRunning = false;
  int _seqCounter = 0;

  /// 当前排队中的频道数量（便于测试与诊断）
  int get pendingCount => _pendingByChannel.length;

  /// 是否有任务正在执行
  bool get isRunning => _isRunning;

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

        if (hasExecutedAny && betweenChannelsDelay > Duration.zero) {
          await Future.delayed(betweenChannelsDelay);
          if (isCancelled(next.channelId, next.cancelGeneration)) {
            next.completeAll(null);
            continue;
          }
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
