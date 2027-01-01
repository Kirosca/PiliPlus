import 'dart:async';
import 'dart:math' as math;

/// 选推频道请求类型（刷新优先级高于加载更多）
enum BiliFeedRequestType {
  loadMore,
  refresh,
}

/// 选推请求所属接口风控域：
/// - [search]：Web 搜索 WBI 接口（关键词频道）
/// - [upSpace]：UP 主空间投稿 gRPC 接口（UP 主精选频道）
/// 两个网关相互独立，按域分桶统计滑动窗口与熔断冷却，互不误伤。
enum BiliFeedRequestDomain {
  search,
  upSpace,
}

class _DomainRiskState {
  final List<DateTime> recentRequestTimestamps = <DateTime>[];
  DateTime? lastNetworkRequestAt;
  DateTime? lastNetworkRequestCompletedAt;
  String? lastNetworkRequestChannelId;
  DateTime? cooldownUntil;
  Duration maxActiveCooldown = Duration.zero;
  DateTime? lastCooldownToastAt;
  int consecutiveRiskControlTrips = 0;

  void reset() {
    recentRequestTimestamps.clear();
    lastNetworkRequestAt = null;
    lastNetworkRequestCompletedAt = null;
    lastNetworkRequestChannelId = null;
    cooldownUntil = null;
    maxActiveCooldown = Duration.zero;
    lastCooldownToastAt = null;
    consecutiveRiskControlTrips = 0;
  }
}

class _SleepHandle {
  final BiliFeedRequestDomain domain;
  final void Function() cancel;

  const _SleepHandle({
    required this.domain,
    required this.cancel,
  });
}

class _ScheduledChannelTask<T> {
  final String channelId;
  int channelOrder;
  BiliFeedRequestType type;
  BiliFeedRequestDomain domain;
  final int enqueuedSeq;
  int cancelGeneration;
  Future<T> Function(bool Function() isCancelled) runner;
  final List<Completer<T?>> completers = [];

  _ScheduledChannelTask({
    required this.channelId,
    required this.channelOrder,
    required this.type,
    required this.domain,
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
/// - 接口域隔离：搜索 WBI 与 UP 空间 gRPC 独立统计滑动窗口与熔断冷却，互不连坐
/// - 优先级：刷新优先于加载更多；同优先级前台可见优先，再按频道 `order` 升序
/// - 请求合并：同一频道已在排队时合并重复请求，若新请求为刷新则升级为刷新
/// - 安全取消：频道被禁用、删除或控制器销毁时，移除排队任务并标记在途任务取消
/// - 滑动窗口自适应节流：短时间同域累计请求越多，自动拉大请求间隔
/// - 阶梯风控熔断冷却：连续撞风控按 1x -> 2x -> 4x（30s -> 60s -> 120s）阶梯退避，
///   任意一次同域请求成功后自动归零重置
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
    : betweenChannelsDelay = const Duration(milliseconds: 320),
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
  final Map<String, Set<_SleepHandle>> _sleepCancellers = {};
  final Map<BiliFeedRequestDomain, _DomainRiskState> _domainStates = {
    for (final domain in BiliFeedRequestDomain.values)
      domain: _DomainRiskState(),
  };
  final math.Random _random = math.Random();
  String? _foregroundChannelId;
  String? _activeChannelId;
  bool _isRunning = false;
  int _seqCounter = 0;

  _DomainRiskState _stateFor(BiliFeedRequestDomain domain) =>
      _domainStates[domain]!;

  /// 当前排队中的频道数量（便于测试与诊断）
  int get pendingCount => _pendingByChannel.length;

  /// 是否有任务正在执行
  bool get isRunning => _isRunning;

  /// 当前前台可见的选推频道 ID（用于多频道排队时让当前可见页优先出队）
  String? get foregroundChannelId => _foregroundChannelId;

  /// 更新当前前台可见的选推频道 ID（切到非选推 Tab 时传 null）
  void setForegroundChannel(String? channelId) {
    _foregroundChannelId = channelId;
  }

  void _pruneRequestWindow(BiliFeedRequestDomain domain) {
    final timestamps = _stateFor(domain).recentRequestTimestamps;
    if (timestamps.isEmpty) return;
    final cutoff = _now().subtract(_slidingWindow);
    timestamps.removeWhere((t) => !t.isAfter(cutoff));
  }

  /// 记录一次真实网络请求，用于同域跨频道滑动窗口自适应降速
  void recordNetworkRequest({
    String? channelId,
    BiliFeedRequestDomain domain = BiliFeedRequestDomain.search,
  }) {
    final now = _now();
    final state = _stateFor(domain);
    _pruneRequestWindow(domain);
    state.recentRequestTimestamps.add(now);
    state.lastNetworkRequestAt = now;
    if (channelId != null) {
      state.lastNetworkRequestChannelId = channelId;
    }
  }

  /// 记录最近一次真实网络请求返回的时间，用于计算下次请求前的真实静默间隔
  void markNetworkRequestCompleted({
    String? channelId,
    BiliFeedRequestDomain domain = BiliFeedRequestDomain.search,
  }) {
    final state = _stateFor(domain)
      ..lastNetworkRequestCompletedAt = _now();
    if (channelId != null) {
      state.lastNetworkRequestChannelId = channelId;
    }
  }

  /// 标记指定接口域完成了一次成功的网络请求，重置该域的连续风控阶梯退避计数
  void markNetworkRequestSucceeded({
    BiliFeedRequestDomain domain = BiliFeedRequestDomain.search,
  }) {
    _stateFor(domain).consecutiveRiskControlTrips = 0;
  }

  /// 查询指定接口域当前的连续风控触发次数（用于测试与诊断）
  int consecutiveRiskControlTripsFor(BiliFeedRequestDomain domain) =>
      _stateFor(domain).consecutiveRiskControlTrips;

  /// 可被频道取消 / 同域风控熔断 0ms 立即唤醒的延迟等待
  Future<bool> cancellableDelay({
    required String channelId,
    required Duration duration,
    required bool Function() isCancelled,
    BiliFeedRequestDomain domain = BiliFeedRequestDomain.search,
  }) {
    if (duration <= Duration.zero) {
      return Future<bool>.value(
        !isCancelled() && !isDomainInRiskControlCooldown(domain),
      );
    }
    if (isCancelled() || isDomainInRiskControlCooldown(domain)) {
      return Future<bool>.value(false);
    }
    final completer = Completer<bool>();
    late final Timer timer;
    late final _SleepHandle handle;

    void finish(bool completedNormally) {
      final set = _sleepCancellers[channelId];
      set?.remove(handle);
      if (set != null && set.isEmpty) {
        _sleepCancellers.remove(channelId);
      }
      if (timer.isActive) {
        timer.cancel();
      }
      if (!completer.isCompleted) {
        completer.complete(completedNormally);
      }
    }

    handle = _SleepHandle(domain: domain, cancel: () => finish(false));
    timer = Timer(duration, () {
      finish(!isCancelled() && !isDomainInRiskControlCooldown(domain));
    });
    _sleepCancellers
        .putIfAbsent(channelId, () => <_SleepHandle>{})
        .add(handle);
    return completer.future;
  }

  void _wakeChannelSleeps(String channelId) {
    final set = _sleepCancellers.remove(channelId);
    if (set == null || set.isEmpty) return;
    for (final handle in List<_SleepHandle>.from(set)) {
      handle.cancel();
    }
  }

  void _wakeDomainSleeps(BiliFeedRequestDomain domain) {
    final allChannels = List<String>.from(_sleepCancellers.keys);
    for (final chId in allChannels) {
      final set = _sleepCancellers[chId];
      if (set == null || set.isEmpty) continue;
      final targets = set.where((h) => h.domain == domain).toList();
      for (final handle in targets) {
        handle.cancel();
      }
    }
  }

  void _wakeAllSleeps() {
    final allChannels = List<String>.from(_sleepCancellers.keys);
    for (final chId in allChannels) {
      _wakeChannelSleeps(chId);
    }
  }

  /// 发起下一次真实网络请求前的自适应节流等待：
  /// - 仅在真正要发下一次网络请求前补齐距上次同域请求结束还差的那一段间隔，杜绝批次末尾白等与跨频道双重休眠；
  /// - 若用户在阅读/浏览期间已自然经过足够时间，直接 0ms 放行；
  /// - 等待期间若频道被切走取消或同域命中风控熔断，0ms 立即唤醒释放调度槽。
  Future<bool> waitBeforeNextRequest({
    required String channelId,
    required bool Function() isCancelled,
    math.Random? random,
    BiliFeedRequestDomain domain = BiliFeedRequestDomain.search,
  }) async {
    if (isCancelled() || isDomainInRiskControlCooldown(domain)) return false;
    if (!enableAdaptiveThrottle) return true;
    final state = _stateFor(domain);
    final DateTime? lastRef;
    if (state.lastNetworkRequestCompletedAt != null &&
        state.lastNetworkRequestAt != null) {
      lastRef =
          state.lastNetworkRequestCompletedAt!.isAfter(
                state.lastNetworkRequestAt!,
              )
          ? state.lastNetworkRequestCompletedAt
          : state.lastNetworkRequestAt;
    } else {
      lastRef =
          state.lastNetworkRequestCompletedAt ?? state.lastNetworkRequestAt;
    }
    if (lastRef == null) return true;

    Duration requiredGap = nextAdaptiveRequestDelay(
      random: random,
      domain: domain,
    );
    if (state.lastNetworkRequestChannelId != null &&
        state.lastNetworkRequestChannelId != channelId &&
        betweenChannelsDelay > requiredGap) {
      requiredGap = betweenChannelsDelay;
    }

    final rawElapsed = _now().difference(lastRef);
    final elapsed = rawElapsed.isNegative ? Duration.zero : rawElapsed;
    final remaining = requiredGap - elapsed;
    if (remaining <= Duration.zero) {
      return !isCancelled() && !isDomainInRiskControlCooldown(domain);
    }
    return cancellableDelay(
      channelId: channelId,
      duration: remaining,
      isCancelled: isCancelled,
      domain: domain,
    );
  }

  /// 最近 60 秒内指定接口域跨频道累计发起的请求次数
  int recentRequestCountFor(BiliFeedRequestDomain domain) {
    _pruneRequestWindow(domain);
    return _stateFor(domain).recentRequestTimestamps.length;
  }

  /// 最近 60 秒内搜索域跨频道累计发起的请求次数
  int get recentRequestCount =>
      recentRequestCountFor(BiliFeedRequestDomain.search);

  /// 根据最近 60 秒同域累计请求频次返回自适应节流间隔（平滑均衡五档）：
  /// - <= 4 次：260~380ms（冷态轻刷流畅响应）
  /// - 5~8 次：400~550ms（常规切 Tab 稳态）
  /// - 9~12 次：750~1100ms（平滑过渡，消除陡然掉速）
  /// - 13~18 次：1100~1600ms（高频连刷自动降速）
  /// - > 18 次：1900~2900ms（高压强防风控拟人节奏）
  Duration nextAdaptiveRequestDelay({
    math.Random? random,
    BiliFeedRequestDomain domain = BiliFeedRequestDomain.search,
  }) {
    if (!enableAdaptiveThrottle) return Duration.zero;
    final rng = random ?? _random;
    final count = recentRequestCountFor(domain);
    if (count <= 4) {
      return Duration(milliseconds: 260 + rng.nextInt(121));
    }
    if (count <= 8) {
      return Duration(milliseconds: 400 + rng.nextInt(151));
    }
    if (count <= 12) {
      return Duration(milliseconds: 750 + rng.nextInt(351));
    }
    if (count <= 18) {
      return Duration(milliseconds: 1100 + rng.nextInt(501));
    }
    return Duration(milliseconds: 1900 + rng.nextInt(1001));
  }

  Duration _resolveBetweenChannelsDelay() {
    if (betweenChannelsDelay <= Duration.zero) return Duration.zero;
    // 开启自适应节流时，真实网络请求间隔已由 waitBeforeNextRequest 精确按已流逝时间补齐，
    // 不再在通道切换边界叠加第二次硬休眠，避免白等且保证纯本地缓存/库存命中 0ms 出图。
    if (enableAdaptiveThrottle) return Duration.zero;
    return betweenChannelsDelay;
  }

  /// 指定接口域当前是否处于风控冷却期
  bool isDomainInRiskControlCooldown(BiliFeedRequestDomain domain) =>
      remainingCooldownFor(domain) > Duration.zero;

  /// 搜索域当前是否处于风控冷却期（兼容既有调用）
  bool get isInRiskControlCooldown =>
      isDomainInRiskControlCooldown(BiliFeedRequestDomain.search);

  /// 指定接口域风控冷却剩余时长（系统时钟回拨时自动钳制在冷却上限内，防止死锁）
  Duration remainingCooldownFor(BiliFeedRequestDomain domain) {
    final state = _stateFor(domain);
    final until = state.cooldownUntil;
    if (until == null) return Duration.zero;
    final now = _now();
    final diff = until.difference(now);
    if (diff <= Duration.zero) {
      state
        ..cooldownUntil = null
        ..maxActiveCooldown = Duration.zero;
      return Duration.zero;
    }
    final cap = state.maxActiveCooldown > Duration.zero
        ? state.maxActiveCooldown
        : riskControlCooldown;
    if (cap > Duration.zero && diff > cap) {
      state.cooldownUntil = now.add(cap);
      return cap;
    }
    return diff;
  }

  /// 搜索域风控冷却剩余时长（兼容既有调用）
  Duration get remainingCooldown =>
      remainingCooldownFor(BiliFeedRequestDomain.search);

  /// 面向用户的友好风控冷却提示文案
  String cooldownHintMessageFor(BiliFeedRequestDomain domain) {
    final secs = remainingCooldownFor(domain).inSeconds.clamp(1, 300);
    return '请求较频繁触发风控，已暂停加载（约 $secs 秒后重试）';
  }

  /// 搜索域友好风控冷却提示文案（兼容既有调用）
  String get cooldownHintMessage =>
      cooldownHintMessageFor(BiliFeedRequestDomain.search);

  /// 控制冷却期 Toast 频次，避免用户连续切 Tab 时重复刷屏
  bool shouldShowCooldownToast({
    BiliFeedRequestDomain domain = BiliFeedRequestDomain.search,
  }) {
    final state = _stateFor(domain);
    final now = _now();
    final last = state.lastCooldownToastAt;
    if (last != null && now.difference(last) < _cooldownToastInterval) {
      return false;
    }
    state.lastCooldownToastAt = now;
    return true;
  }

  /// 任意频道命中风控后立即触发对应接口域冷却（连续触发按 1x -> 2x -> 4x 阶梯退避），
  /// 并清空同域其他所有排队中的频道任务（不影响另一独立接口域的任务）。
  void tripRiskControlCooldown({
    Duration? duration,
    BiliFeedRequestDomain domain = BiliFeedRequestDomain.search,
  }) {
    final state = _stateFor(domain);
    state.consecutiveRiskControlTrips++;
    final Duration effective;
    if (duration != null) {
      effective = duration;
    } else if (riskControlCooldown > Duration.zero) {
      final int multiplier = state.consecutiveRiskControlTrips <= 1
          ? 1
          : (state.consecutiveRiskControlTrips == 2 ? 2 : 4);
      effective = riskControlCooldown * multiplier;
    } else {
      effective = Duration.zero;
    }
    if (effective > Duration.zero) {
      final candidate = _now().add(effective);
      if (state.cooldownUntil == null ||
          candidate.isAfter(state.cooldownUntil!)) {
        state.cooldownUntil = candidate;
      }
      if (effective > state.maxActiveCooldown) {
        state.maxActiveCooldown = effective;
      }
    }
    _wakeDomainSleeps(domain);
    cancelPending(domain: domain);
  }

  /// 清空尚未执行的排队任务（指定 [domain] 时仅清空该域；传 null 时清空全部域）
  void cancelPending({BiliFeedRequestDomain? domain}) {
    if (_pendingByChannel.isEmpty) return;
    final pendingTasks = _pendingByChannel.values
        .where((task) => domain == null || task.domain == domain)
        .toList();
    for (final task in pendingTasks) {
      _pendingByChannel.remove(task.channelId);
      if (task.channelId != _activeChannelId) {
        _cancelGenerations[task.channelId] =
            _currentGeneration(task.channelId) + 1;
        _wakeChannelSleeps(task.channelId);
      }
      task.completeAll(null);
    }
  }

  /// 重置风控冷却期、阶梯退避计数与滑动窗口（指定 [domain] 时仅重置该域）
  void resetRiskControlState({BiliFeedRequestDomain? domain}) {
    if (domain != null) {
      _stateFor(domain).reset();
      return;
    }
    for (final state in _domainStates.values) {
      state.reset();
    }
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
    BiliFeedRequestDomain domain = BiliFeedRequestDomain.search,
    required Future<T> Function(bool Function() isCancelled) task,
  }) {
    if (isDomainInRiskControlCooldown(domain)) {
      return Future<T?>.value(null);
    }
    final completer = Completer<T?>();
    final existing = _pendingByChannel[channelId];

    if (existing != null) {
      if (existing is _ScheduledChannelTask<T>) {
        // 同频道重复请求合并：刷新优先于加载更多
        existing
          ..channelOrder = channelOrder
          ..domain = domain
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
      domain: domain,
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

  /// 取消指定频道的排队任务，并令该频道当前在途任务的取消检查与节流休眠立即生效
  void cancelChannel(String channelId) {
    _cancelGenerations[channelId] = _currentGeneration(channelId) + 1;
    _wakeChannelSleeps(channelId);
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
    _wakeAllSleeps();
    final pendingTasks = _pendingByChannel.values.toList();
    _pendingByChannel.clear();
    for (final task in pendingTasks) {
      task.completeAll(null);
    }
    _foregroundChannelId = null;
    resetRiskControlState();
  }

  _ScheduledChannelTask<dynamic>? _pickNextTask() {
    if (_pendingByChannel.isEmpty) return null;
    final fgId = _foregroundChannelId;
    final tasks = _pendingByChannel.values.toList()
      ..sort((a, b) {
        // 1. 刷新优先于加载更多
        final aRefresh = a.type == BiliFeedRequestType.refresh ? 0 : 1;
        final bRefresh = b.type == BiliFeedRequestType.refresh ? 0 : 1;
        if (aRefresh != bRefresh) return aRefresh.compareTo(bRefresh);
        // 2. 当前前台可见频道优先于后台频道
        if (fgId != null) {
          final aFg = a.channelId == fgId ? 0 : 1;
          final bFg = b.channelId == fgId ? 0 : 1;
          if (aFg != bFg) return aFg.compareTo(bFg);
        }
        // 3. 同优先级按频道排序 order 升序
        if (a.channelOrder != b.channelOrder) {
          return a.channelOrder.compareTo(b.channelOrder);
        }
        // 4. order 相同时按入队先后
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
            final ok = await cancellableDelay(
              channelId: next.channelId,
              duration: delay,
              domain: next.domain,
              isCancelled: () =>
                  isCancelled(next.channelId, next.cancelGeneration),
            );
            if (!ok ||
                isCancelled(next.channelId, next.cancelGeneration) ||
                isDomainInRiskControlCooldown(next.domain)) {
              next.completeAll(null);
              continue;
            }
          }
        }
        if (isDomainInRiskControlCooldown(next.domain)) {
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
