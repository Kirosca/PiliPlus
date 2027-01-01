import 'dart:async';

import 'package:PiliPlus/bili_feed/core/bili_feed_request_scheduler.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('BiliFeedRequestScheduler', () {
    test('executes channels serially in ascending order', () async {
      final scheduler = BiliFeedRequestScheduler.forTest();
      final started = <String>[];
      int activeCount = 0;
      int maxConcurrent = 0;

      final gate = Completer<void>();

      // 第一个任务先占住执行槽，让后续任务在队列中按 order 排队
      final f0 = scheduler.schedule<String>(
        channelId: 'ch_init',
        channelOrder: 0,
        type: BiliFeedRequestType.loadMore,
        task: (_) async {
          activeCount++;
          if (activeCount > maxConcurrent) maxConcurrent = activeCount;
          started.add('ch_init');
          await gate.future;
          activeCount--;
          return 'init';
        },
      );

      // 故意乱序入队：order 3, 1, 2
      final f3 = scheduler.schedule<String>(
        channelId: 'ch_3',
        channelOrder: 3,
        type: BiliFeedRequestType.loadMore,
        task: (_) async {
          activeCount++;
          if (activeCount > maxConcurrent) maxConcurrent = activeCount;
          started.add('ch_3');
          await Future<void>.delayed(Duration.zero);
          activeCount--;
          return 'r3';
        },
      );
      final f1 = scheduler.schedule<String>(
        channelId: 'ch_1',
        channelOrder: 1,
        type: BiliFeedRequestType.loadMore,
        task: (_) async {
          activeCount++;
          if (activeCount > maxConcurrent) maxConcurrent = activeCount;
          started.add('ch_1');
          await Future<void>.delayed(Duration.zero);
          activeCount--;
          return 'r1';
        },
      );
      final f2 = scheduler.schedule<String>(
        channelId: 'ch_2',
        channelOrder: 2,
        type: BiliFeedRequestType.loadMore,
        task: (_) async {
          activeCount++;
          if (activeCount > maxConcurrent) maxConcurrent = activeCount;
          started.add('ch_2');
          await Future<void>.delayed(Duration.zero);
          activeCount--;
          return 'r2';
        },
      );

      gate.complete();
      final results = await Future.wait([f0, f1, f2, f3]);

      expect(results, ['init', 'r1', 'r2', 'r3']);
      expect(started, ['ch_init', 'ch_1', 'ch_2', 'ch_3']);
      expect(maxConcurrent, 1);
    });

    test('coalesces duplicate requests for the same channel and upgrades to refresh',
        () async {
      final scheduler = BiliFeedRequestScheduler.forTest();
      final gate = Completer<void>();
      int loadMoreCalls = 0;
      int refreshCalls = 0;

      final blocker = scheduler.schedule<String>(
        channelId: 'blocker',
        channelOrder: 0,
        type: BiliFeedRequestType.loadMore,
        task: (_) async {
          await gate.future;
          return 'blocked';
        },
      );

      final reqLoadMore = scheduler.schedule<String>(
        channelId: 'ch_a',
        channelOrder: 1,
        type: BiliFeedRequestType.loadMore,
        task: (_) async {
          loadMoreCalls++;
          return 'from_load_more';
        },
      );

      final reqRefresh = scheduler.schedule<String>(
        channelId: 'ch_a',
        channelOrder: 1,
        type: BiliFeedRequestType.refresh,
        task: (_) async {
          refreshCalls++;
          return 'from_refresh';
        },
      );

      expect(scheduler.pendingCount, 1);
      gate.complete();

      final results = await Future.wait([blocker, reqLoadMore, reqRefresh]);
      expect(results, ['blocked', 'from_refresh', 'from_refresh']);
      expect(loadMoreCalls, 0);
      expect(refreshCalls, 1);
    });

    test('prioritizes refresh over loadMore across channels', () async {
      final scheduler = BiliFeedRequestScheduler.forTest();
      final gate = Completer<void>();
      final order = <String>[];

      final blocker = scheduler.schedule<void>(
        channelId: 'blocker',
        channelOrder: 0,
        type: BiliFeedRequestType.loadMore,
        task: (_) async {
          order.add('blocker');
          await gate.future;
        },
      );

      final fLoadMore = scheduler.schedule<void>(
        channelId: 'ch_1',
        channelOrder: 1,
        type: BiliFeedRequestType.loadMore,
        task: (_) async {
          order.add('loadMore_1');
        },
      );

      final fRefresh = scheduler.schedule<void>(
        channelId: 'ch_5',
        channelOrder: 5,
        type: BiliFeedRequestType.refresh,
        task: (_) async {
          order.add('refresh_5');
        },
      );

      gate.complete();
      await Future.wait([blocker, fLoadMore, fRefresh]);

      expect(order, ['blocker', 'refresh_5', 'loadMore_1']);
    });

    test('cancels queued and in-flight channel tasks on delete/disable',
        () async {
      final scheduler = BiliFeedRequestScheduler.forTest();
      final inFlightGate = Completer<void>();
      bool queuedRan = false;
      bool sawCancelledInFlight = false;

      final fInFlight = scheduler.schedule<String>(
        channelId: 'ch_running',
        channelOrder: 0,
        type: BiliFeedRequestType.refresh,
        task: (isCancelled) async {
          await inFlightGate.future;
          sawCancelledInFlight = isCancelled();
          return 'stale_data';
        },
      );

      final fQueued = scheduler.schedule<String>(
        channelId: 'ch_deleted',
        channelOrder: 1,
        type: BiliFeedRequestType.loadMore,
        task: (_) async {
          queuedRan = true;
          return 'should_not_run';
        },
      );

      // 取消排队任务与在途任务
      scheduler
        ..cancelChannel('ch_deleted')
        ..cancelChannel('ch_running');
      inFlightGate.complete();

      final results = await Future.wait([fInFlight, fQueued]);
      expect(results[0], isNull);
      expect(results[1], isNull);
      expect(queuedRan, isFalse);
      expect(sawCancelledInFlight, isTrue);
    });

    test('cancelAll 也能取消首次执行的在途任务', () async {
      final scheduler = BiliFeedRequestScheduler.forTest();
      final started = Completer<void>();
      final gate = Completer<void>();
      bool sawCancelled = false;

      final fInFlight = scheduler.schedule<String>(
        channelId: 'ch_first_run',
        channelOrder: 0,
        type: BiliFeedRequestType.refresh,
        task: (isCancelled) async {
          started.complete();
          await gate.future;
          sawCancelled = isCancelled();
          return 'stale';
        },
      );

      await started.future;
      scheduler.cancelAll();
      gate.complete();

      expect(await fInFlight, isNull);
      expect(sawCancelled, isTrue);
    });

    test('同频道不同泛型排队覆写时先结束旧 Completer 避免永久挂起', () async {
      final scheduler = BiliFeedRequestScheduler.forTest();
      final blockerGate = Completer<void>();

      final blocker = scheduler.schedule<void>(
        channelId: 'ch_blocker',
        channelOrder: 0,
        type: BiliFeedRequestType.refresh,
        task: (_) async {
          await blockerGate.future;
        },
      );

      final fFirst = scheduler.schedule<int>(
        channelId: 'ch_same',
        channelOrder: 1,
        type: BiliFeedRequestType.loadMore,
        task: (_) async => 42,
      );

      final fSecond = scheduler.schedule<String>(
        channelId: 'ch_same',
        channelOrder: 1,
        type: BiliFeedRequestType.refresh,
        task: (_) async => 'ok',
      );

      // 旧泛型任务应在覆写时立刻以 null 结束
      expect(await fFirst, isNull);

      blockerGate.complete();
      await blocker;
      expect(await fSecond, 'ok');
    });

    test('全局风控熔断立即取消其他排队频道并拦截冷却期内的后续调度', () async {
      DateTime fakeNow = DateTime(2026, 12, 31, 0, 0, 0);
      final scheduler = BiliFeedRequestScheduler.forTest(
        riskControlCooldown: const Duration(seconds: 30),
        nowProvider: () => fakeNow,
      );
      final gate = Completer<void>();
      bool queuedExecuted = false;

      final fActive = scheduler.schedule<String>(
        channelId: 'ch_active',
        channelOrder: 0,
        type: BiliFeedRequestType.loadMore,
        task: (_) async {
          await gate.future;
          scheduler.tripRiskControlCooldown();
          return 'tripped';
        },
      );
      final fQueued = scheduler.schedule<String>(
        channelId: 'ch_queued',
        channelOrder: 1,
        type: BiliFeedRequestType.loadMore,
        task: (_) async {
          queuedExecuted = true;
          return 'should_not_run';
        },
      );

      gate.complete();
      expect(await fActive, 'tripped');
      expect(await fQueued, isNull);
      expect(queuedExecuted, isFalse);
      expect(scheduler.isInRiskControlCooldown, isTrue);
      expect(scheduler.remainingCooldown.inSeconds, 30);

      // 冷却期内新请求直接返回 null，不再入队
      bool duringCooldownRan = false;
      final fBlocked = await scheduler.schedule<String>(
        channelId: 'ch_blocked',
        channelOrder: 2,
        type: BiliFeedRequestType.refresh,
        task: (_) async {
          duringCooldownRan = true;
          return 'blocked';
        },
      );
      expect(fBlocked, isNull);
      expect(duringCooldownRan, isFalse);

      // 30 秒后冷却结束，恢复正常调度
      fakeNow = fakeNow.add(const Duration(seconds: 31));
      expect(scheduler.isInRiskControlCooldown, isFalse);
      final fRecovered = await scheduler.schedule<String>(
        channelId: 'ch_recovered',
        channelOrder: 3,
        type: BiliFeedRequestType.loadMore,
        task: (_) async => 'recovered',
      );
      expect(fRecovered, 'recovered');
    });

    test('滑动窗口自适应节流按 60 秒内累计请求次数平滑五档降速并在过期后回落', () {
      DateTime fakeNow = DateTime(2026, 12, 31, 0, 0, 0);
      final scheduler = BiliFeedRequestScheduler.forTest(
        enableAdaptiveThrottle: true,
        nowProvider: () => fakeNow,
      );

      // 1~4 次：260~380ms
      for (int i = 0; i < 3; i++) {
        scheduler.recordNetworkRequest();
      }
      final coldDelay = scheduler.nextAdaptiveRequestDelay();
      expect(coldDelay.inMilliseconds, inInclusiveRange(260, 380));

      // 5~8 次：400~550ms
      for (int i = 0; i < 3; i++) {
        scheduler.recordNetworkRequest();
      }
      expect(scheduler.recentRequestCount, 6);
      final lowDelay = scheduler.nextAdaptiveRequestDelay();
      expect(lowDelay.inMilliseconds, inInclusiveRange(400, 550));

      // 9~12 次：750~1100ms
      for (int i = 0; i < 4; i++) {
        scheduler.recordNetworkRequest();
      }
      expect(scheduler.recentRequestCount, 10);
      final transitionDelay = scheduler.nextAdaptiveRequestDelay();
      expect(transitionDelay.inMilliseconds, inInclusiveRange(750, 1100));

      // 13~18 次：1100~1600ms
      for (int i = 0; i < 5; i++) {
        scheduler.recordNetworkRequest();
      }
      expect(scheduler.recentRequestCount, 15);
      final midDelay = scheduler.nextAdaptiveRequestDelay();
      expect(midDelay.inMilliseconds, inInclusiveRange(1100, 1600));

      // > 18 次：1900~2900ms
      for (int i = 0; i < 8; i++) {
        scheduler.recordNetworkRequest();
      }
      expect(scheduler.recentRequestCount, 23);
      final highDelay = scheduler.nextAdaptiveRequestDelay();
      expect(highDelay.inMilliseconds, inInclusiveRange(1900, 2900));

      // 超过 60 秒后窗口清空，自动回落至冷态快档
      fakeNow = fakeNow.add(const Duration(seconds: 61));
      expect(scheduler.recentRequestCount, 0);
      final recoveredDelay = scheduler.nextAdaptiveRequestDelay();
      expect(recoveredDelay.inMilliseconds, inInclusiveRange(260, 380));
    });

    test('前台可见频道在多频道排队时优先于 order 更靠前的后台频道出队', () async {
      final scheduler = BiliFeedRequestScheduler.forTest();
      final gate = Completer<void>();
      final order = <String>[];

      final blocker = scheduler.schedule<void>(
        channelId: 'ch_blocker',
        channelOrder: 0,
        type: BiliFeedRequestType.loadMore,
        task: (_) async {
          order.add('blocker');
          await gate.future;
        },
      );

      final bgLowOrder = scheduler.schedule<void>(
        channelId: 'ch_a',
        channelOrder: 1,
        type: BiliFeedRequestType.loadMore,
        task: (_) async {
          order.add('ch_a');
        },
      );

      scheduler.setForegroundChannel('ch_b');
      final fgHighOrder = scheduler.schedule<void>(
        channelId: 'ch_b',
        channelOrder: 8,
        type: BiliFeedRequestType.loadMore,
        task: (_) async {
          order.add('ch_b');
        },
      );

      gate.complete();
      await Future.wait([blocker, bgLowOrder, fgHighOrder]);
      expect(order, ['blocker', 'ch_b', 'ch_a']);
    });

    test('切走频道取消任务时可 0ms 立即唤醒节流休眠并释放调度槽给新频道', () async {
      DateTime fakeNow = DateTime(2026, 12, 31, 0, 0, 0);
      final scheduler = BiliFeedRequestScheduler.forTest(
        enableAdaptiveThrottle: true,
        nowProvider: () => fakeNow,
      );
      // 模拟重节流档（> 18 次，正常休眠 1.8~2.8s）
      for (int i = 0; i < 20; i++) {
        scheduler.recordNetworkRequest(channelId: 'ch_a');
      }
      scheduler.markNetworkRequestCompleted(channelId: 'ch_a');

      final enteredSleep = Completer<void>();
      final sw = Stopwatch()..start();

      final fA = scheduler.schedule<String>(
        channelId: 'ch_a',
        channelOrder: 0,
        type: BiliFeedRequestType.loadMore,
        task: (isCancelled) async {
          enteredSleep.complete();
          final ok = await scheduler.waitBeforeNextRequest(
            channelId: 'ch_a',
            isCancelled: isCancelled,
          );
          return ok ? 'a_done' : 'a_cancelled';
        },
      );

      await enteredSleep.future;
      final fB = scheduler.schedule<String>(
        channelId: 'ch_b',
        channelOrder: 1,
        type: BiliFeedRequestType.loadMore,
        task: (_) async => 'b_done',
      );

      // 立即取消 A，应 0ms 打断长达 1.8~2.8s 的节流休眠，迅速执行 B
      scheduler.cancelChannel('ch_a');
      final results = await Future.wait([fA, fB]);
      sw.stop();

      expect(results, [null, 'b_done']);
      expect(sw.elapsedMilliseconds, lessThan(400));
    });

    test('距上次请求结束已自然流逝足够时间时，waitBeforeNextRequest 0ms 放行不白等', () async {
      DateTime fakeNow = DateTime(2026, 12, 31, 0, 0, 0);
      final scheduler = BiliFeedRequestScheduler.forTest(
        enableAdaptiveThrottle: true,
        nowProvider: () => fakeNow,
      );
      for (int i = 0; i < 12; i++) {
        scheduler.recordNetworkRequest(channelId: 'ch_a');
      }
      scheduler.markNetworkRequestCompleted(channelId: 'ch_a');

      // 用户在 A 频道阅读了 3 秒后再切到 B 频道（已超过 1.0~1.6s 节流间隔）
      fakeNow = fakeNow.add(const Duration(seconds: 3));
      final sw = Stopwatch()..start();
      final ok = await scheduler.waitBeforeNextRequest(
        channelId: 'ch_b',
        isCancelled: () => false,
      );
      sw.stop();

      expect(ok, isTrue);
      expect(sw.elapsedMilliseconds, lessThan(100));
    });

    test('系统时钟回拨时：waitBeforeNextRequest 不得死锁、风控冷却时长钳制在上限内', () async {
      DateTime fakeNow = DateTime(2026, 12, 31, 12, 0, 0);
      final scheduler = BiliFeedRequestScheduler.forTest(
        enableAdaptiveThrottle: true,
        riskControlCooldown: const Duration(seconds: 30),
        nowProvider: () => fakeNow,
      )
        ..recordNetworkRequest(channelId: 'ch_a')
        ..markNetworkRequestCompleted(channelId: 'ch_a');

      // 模拟 NTP / 手动调时导致系统时间倒退 2 小时
      fakeNow = fakeNow.subtract(const Duration(hours: 2));
      final sw = Stopwatch()..start();
      final ok = await scheduler.waitBeforeNextRequest(
        channelId: 'ch_a',
        isCancelled: () => false,
      );
      sw.stop();
      expect(ok, isTrue);
      // 应钳制 elapsed=0 后仅等待单档 350~500ms，而非 2 小时
      expect(sw.elapsedMilliseconds, lessThan(1500));

      // 风控冷却期间系统时钟再回拨 3 小时：剩余冷却仍钳制在 30 秒以内
      scheduler.tripRiskControlCooldown();
      fakeNow = fakeNow.subtract(const Duration(hours: 3));
      expect(scheduler.isInRiskControlCooldown, isTrue);
      expect(scheduler.remainingCooldown.inSeconds, lessThanOrEqualTo(30));
    });

    test('请求抛异常未调用 markNetworkRequestCompleted 时仍以最近 recordNetworkRequest 节流', () async {
      DateTime fakeNow = DateTime(2026, 12, 31, 12, 0, 0);
      // 第 1 次请求在 12:00:00 完成
      final scheduler = BiliFeedRequestScheduler.forTest(
        enableAdaptiveThrottle: true,
        nowProvider: () => fakeNow,
      )
        ..recordNetworkRequest(channelId: 'ch_a')
        ..markNetworkRequestCompleted(channelId: 'ch_a');

      // 10 分钟后发起第 2 次请求但抛异常未调用 markNetworkRequestCompleted
      fakeNow = fakeNow.add(const Duration(minutes: 10));
      scheduler.recordNetworkRequest(channelId: 'ch_a');

      // 立即发起第 3 次请求：必须取较新的 recordNetworkRequest 时间并执行节流等待，而非 0ms 放行
      final sw = Stopwatch()..start();
      final ok = await scheduler.waitBeforeNextRequest(
        channelId: 'ch_a',
        isCancelled: () => false,
      );
      sw.stop();
      expect(ok, isTrue);
      expect(sw.elapsedMilliseconds, greaterThanOrEqualTo(300));
    });

    test('cancelPending / 风控熔断不取消当前在途同频道任务（即使该频道另有排队任务）', () async {
      final scheduler = BiliFeedRequestScheduler.forTest(
        riskControlCooldown: const Duration(seconds: 30),
      );
      final started = Completer<void>();
      final gate = Completer<void>();
      bool activeSawCancelled = false;

      final fActive = scheduler.schedule<String>(
        channelId: 'ch_active',
        channelOrder: 0,
        type: BiliFeedRequestType.loadMore,
        task: (isCancelled) async {
          started.complete();
          await gate.future;
          activeSawCancelled = isCancelled();
          return 'partial_batch';
        },
      );

      await started.future;
      // 同频道在途时再次入队一个等待任务
      final fQueuedSame = scheduler.schedule<String>(
        channelId: 'ch_active',
        channelOrder: 0,
        type: BiliFeedRequestType.refresh,
        task: (_) async => 'queued_same',
      );
      final fQueuedOther = scheduler.schedule<String>(
        channelId: 'ch_other',
        channelOrder: 1,
        type: BiliFeedRequestType.loadMore,
        task: (_) async => 'queued_other',
      );

      scheduler.tripRiskControlCooldown();
      expect(await fQueuedSame, isNull);
      expect(await fQueuedOther, isNull);

      gate.complete();
      expect(await fActive, 'partial_batch');
      expect(activeSawCancelled, isFalse);
    });

    test('连续风控触发按 30s -> 60s -> 120s 阶梯退避，任意一次成功请求后归零', () {
      DateTime fakeNow = DateTime(2026, 12, 31, 0, 0, 0);
      // 第 1 次风控：1x = 30s
      final scheduler = BiliFeedRequestScheduler.forTest(
        riskControlCooldown: const Duration(seconds: 30),
        nowProvider: () => fakeNow,
      )..tripRiskControlCooldown();
      expect(scheduler.remainingCooldown.inSeconds, 30);
      expect(
        scheduler.consecutiveRiskControlTripsFor(BiliFeedRequestDomain.search),
        1,
      );

      // 冷却结束后再次立即撞风控：2x = 60s
      fakeNow = fakeNow.add(const Duration(seconds: 31));
      scheduler.tripRiskControlCooldown();
      expect(scheduler.remainingCooldown.inSeconds, 60);
      expect(
        scheduler.consecutiveRiskControlTripsFor(BiliFeedRequestDomain.search),
        2,
      );

      // 第 3 次连续撞风控：4x = 120s（封顶）
      fakeNow = fakeNow.add(const Duration(seconds: 61));
      scheduler.tripRiskControlCooldown();
      expect(scheduler.remainingCooldown.inSeconds, 120);

      // 第 4 次仍封顶 4x = 120s
      fakeNow = fakeNow.add(const Duration(seconds: 121));
      scheduler.tripRiskControlCooldown();
      expect(scheduler.remainingCooldown.inSeconds, 120);

      // 冷却恢复且完成 1 次成功请求后，再次撞风控回到 1x = 30s
      fakeNow = fakeNow.add(const Duration(seconds: 121));
      scheduler.markNetworkRequestSucceeded(
        domain: BiliFeedRequestDomain.search,
      );
      expect(
        scheduler.consecutiveRiskControlTripsFor(BiliFeedRequestDomain.search),
        0,
      );
      scheduler.tripRiskControlCooldown();
      expect(scheduler.remainingCooldown.inSeconds, 30);
    });

    test('搜索域与 UP 主空间域独立分桶：滑动窗口计数与风控冷却互不连坐', () async {
      DateTime fakeNow = DateTime(2026, 12, 31, 0, 0, 0);
      final scheduler = BiliFeedRequestScheduler.forTest(
        riskControlCooldown: const Duration(seconds: 30),
        enableAdaptiveThrottle: true,
        nowProvider: () => fakeNow,
      );

      // 搜索域刷满 20 次进入高档降速，不应影响 UP 空间域
      for (int i = 0; i < 20; i++) {
        scheduler.recordNetworkRequest(domain: BiliFeedRequestDomain.search);
      }
      expect(scheduler.recentRequestCountFor(BiliFeedRequestDomain.search), 20);
      expect(scheduler.recentRequestCountFor(BiliFeedRequestDomain.upSpace), 0);
      expect(
        scheduler
            .nextAdaptiveRequestDelay(domain: BiliFeedRequestDomain.search)
            .inMilliseconds,
        inInclusiveRange(1900, 2900),
      );
      expect(
        scheduler
            .nextAdaptiveRequestDelay(domain: BiliFeedRequestDomain.upSpace)
            .inMilliseconds,
        inInclusiveRange(260, 380),
      );

      // 搜索域熔断时仅取消搜索排队任务，UP 空间排队任务正常执行
      final gate = Completer<void>();
      final fActive = scheduler.schedule<String>(
        channelId: 'ch_search_active',
        channelOrder: 0,
        type: BiliFeedRequestType.loadMore,
        domain: BiliFeedRequestDomain.search,
        task: (_) async {
          await gate.future;
          scheduler.tripRiskControlCooldown(
            domain: BiliFeedRequestDomain.search,
          );
          return 'tripped';
        },
      );
      final fQueuedSearch = scheduler.schedule<String>(
        channelId: 'ch_search_queued',
        channelOrder: 1,
        type: BiliFeedRequestType.loadMore,
        domain: BiliFeedRequestDomain.search,
        task: (_) async => 'should_not_run',
      );
      final fQueuedUp = scheduler.schedule<String>(
        channelId: 'ch_up_queued',
        channelOrder: 2,
        type: BiliFeedRequestType.loadMore,
        domain: BiliFeedRequestDomain.upSpace,
        task: (_) async => 'up_ok',
      );

      gate.complete();
      expect(await fActive, 'tripped');
      expect(await fQueuedSearch, isNull);
      expect(await fQueuedUp, 'up_ok');
      expect(
        scheduler.isDomainInRiskControlCooldown(BiliFeedRequestDomain.search),
        isTrue,
      );
      expect(
        scheduler.isDomainInRiskControlCooldown(BiliFeedRequestDomain.upSpace),
        isFalse,
      );
    });
  });
}
