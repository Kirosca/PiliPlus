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
      scheduler.cancelChannel('ch_deleted');
      scheduler.cancelChannel('ch_running');
      inFlightGate.complete();

      final results = await Future.wait([fInFlight, fQueued]);
      expect(results[0], isNull);
      expect(results[1], isNull);
      expect(queuedRan, isFalse);
      expect(sawCancelledInFlight, isTrue);
    });
  });
}
