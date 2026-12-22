import 'package:PiliPlus/bili_feed/core/bili_feed_batch_allocator.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('allocateFeedQuotas', () {
    test('单规则时拿走全部 15 条配额', () {
      final plan = allocateFeedQuotas(n: 1, maxTotal: 15, remainderOffset: 0);
      expect(plan.quotas, [15]);
      expect(plan.nextOffset, 0);
    });

    test('5 条规则均分为 3 条', () {
      final plan = allocateFeedQuotas(n: 5, maxTotal: 15, remainderOffset: 0);
      expect(plan.quotas, [3, 3, 3, 3, 3]);
      expect(plan.nextOffset, 0);
    });

    test('4 条规则余数按游标轮转', () {
      final first = allocateFeedQuotas(
        n: 4,
        maxTotal: 15,
        remainderOffset: 0,
      );
      expect(first.quotas, [4, 4, 4, 3]);
      expect(first.nextOffset, 3);

      final second = allocateFeedQuotas(
        n: 4,
        maxTotal: 15,
        remainderOffset: first.nextOffset,
      );
      expect(second.quotas, [4, 4, 3, 4]);
      expect(second.nextOffset, 2);
    });

    test('15 条规则各 1 条', () {
      final plan = allocateFeedQuotas(
        n: 15,
        maxTotal: 15,
        remainderOffset: 0,
      );
      expect(plan.quotas, List<int>.filled(15, 1));
      expect(plan.nextOffset, 0);
    });

    test('超过 15 条规则时只轮转挑选 15 条，杜绝请求风暴', () {
      final plan = allocateFeedQuotas(
        n: 18,
        maxTotal: 15,
        remainderOffset: 0,
      );
      expect(plan.quotas, hasLength(18));
      expect(plan.quotas.reduce((a, b) => a + b), 15);
      expect(plan.quotas.where((e) => e == 1), hasLength(15));
      expect(plan.quotas.where((e) => e == 0), hasLength(3));
      expect(plan.quotas.sublist(0, 15), List<int>.filled(15, 1));
      expect(plan.quotas.sublist(15), [0, 0, 0]);
      expect(plan.nextOffset, 15);
    });

    test('20 条规则连续 4 批游标轮转可均匀覆盖所有规则', () {
      final counts = List<int>.filled(20, 0);
      var offset = 0;
      for (var batch = 0; batch < 4; batch++) {
        final plan = allocateFeedQuotas(
          n: 20,
          maxTotal: 15,
          remainderOffset: offset,
        );
        expect(plan.quotas.reduce((a, b) => a + b), 15);
        for (var i = 0; i < 20; i++) {
          counts[i] += plan.quotas[i];
        }
        offset = plan.nextOffset;
      }
      expect(offset, 0);
      expect(counts, List<int>.filled(20, 3));
    });

    test('零规则或非法上限时返回空配额且不推进游标', () {
      final empty = allocateFeedQuotas(
        n: 0,
        maxTotal: 15,
        remainderOffset: 7,
      );
      expect(empty.quotas, isEmpty);
      expect(empty.nextOffset, 7);

      final invalid = allocateFeedQuotas(
        n: 3,
        maxTotal: 0,
        remainderOffset: 2,
      );
      expect(invalid.quotas, [0, 0, 0]);
      expect(invalid.nextOffset, 2);
    });

    test('指定 maxActiveRules=5 时，20 条规则每批仅激活 5 条各分 3 条且 4 批均匀覆盖全部规则', () {
      final counts = List<int>.filled(20, 0);
      var offset = 0;
      for (var batch = 0; batch < 4; batch++) {
        final plan = allocateFeedQuotas(
          n: 20,
          maxTotal: 15,
          remainderOffset: offset,
          maxActiveRules: 5,
        );
        expect(plan.quotas.where((e) => e > 0), hasLength(5));
        expect(plan.quotas.reduce((a, b) => a + b), 15);
        for (var i = 0; i < 20; i++) {
          counts[i] += plan.quotas[i];
        }
        offset = plan.nextOffset;
      }
      expect(offset, 0);
      expect(counts, List<int>.filled(20, 3));
    });

    test('指定 maxActiveRules=5 时，规则数不超过 5 条仍按原逻辑全部均分', () {
      final plan = allocateFeedQuotas(
        n: 4,
        maxTotal: 15,
        remainderOffset: 0,
        maxActiveRules: 5,
      );
      expect(plan.quotas, [4, 4, 4, 3]);
      expect(plan.nextOffset, 3);
    });
  });
}
