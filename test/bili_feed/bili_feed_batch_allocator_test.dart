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

    test('重启后游标归零时，按 rulePages 最浅优先激活后 5 条，保持 10 条规则页码差 <= 1', () {
      final pages = List<int>.filled(10, 1);

      // 模拟连续 20 次“重启后游标归零再只刷 1 批”的场景
      for (int restart = 0; restart < 20; restart++) {
        final plan = allocateFeedQuotas(
          n: 10,
          maxTotal: 15,
          remainderOffset: 0,
          maxActiveRules: 5,
          rulePages: pages,
        );
        expect(plan.quotas.where((q) => q > 0), hasLength(5));
        expect(plan.quotas.reduce((a, b) => a + b), 15);
        for (int i = 0; i < 10; i++) {
          if (plan.quotas[i] > 0) {
            pages[i]++;
          }
        }
        final minPage = pages.reduce((a, b) => a < b ? a : b);
        final maxPage = pages.reduce((a, b) => a > b ? a : b);
        expect(maxPage - minPage, lessThanOrEqualTo(1));
      }

      // 20 批后所有 10 条规则全部齐平在 11 页，绝不出现前 5 条 21 页、后 5 条 1 页
      expect(pages, List<int>.filled(10, 11));
    });

    test('已到底的浅页规则让位给未到底规则，避免浪费活跃名额', () {
      final plan = allocateFeedQuotas(
        n: 8,
        maxTotal: 15,
        remainderOffset: 0,
        maxActiveRules: 5,
        rulePages: [2, 2, 5, 5, 5, 5, 5, 3],
        ruleExhausted: [true, true, false, false, false, false, false, false],
      );
      // 索引 0、1 虽是第 2 页但已到底，不应占名额；索引 7（第 3 页）+ 索引 2~5（第 5 页）入选
      expect(plan.quotas[0], 0);
      expect(plan.quotas[1], 0);
      expect(plan.quotas[7], 3);
      expect(plan.quotas[2], 3);
      expect(plan.quotas[3], 3);
      expect(plan.quotas[4], 3);
      expect(plan.quotas[5], 3);
      expect(plan.quotas[6], 0);
    });

    test('同页码下（例如消费本地库存未翻页）仍按游标均匀轮转所有规则', () {
      final counts = List<int>.filled(10, 0);
      final samePages = List<int>.filled(10, 2);
      int offset = 0;
      for (int batch = 0; batch < 2; batch++) {
        final plan = allocateFeedQuotas(
          n: 10,
          maxTotal: 15,
          remainderOffset: offset,
          maxActiveRules: 5,
          rulePages: samePages,
        );
        for (int i = 0; i < 10; i++) {
          counts[i] += plan.quotas[i];
        }
        offset = plan.nextOffset;
      }
      expect(counts, List<int>.filled(10, 3));
      expect(offset, 0);
    });

    test('未到底存活规则少于 maxActiveRules 时，配额全部分摊给存活规则不浪费名额', () {
      final plan = allocateFeedQuotas(
        n: 8,
        maxTotal: 15,
        remainderOffset: 0,
        maxActiveRules: 5,
        rulePages: [2, 2, 2, 2, 2, 2, 3, 4],
        ruleExhausted: [true, true, true, true, true, true, false, false],
      );
      expect(plan.quotas.sublist(0, 6), List<int>.filled(6, 0));
      expect(plan.quotas[6], 8);
      expect(plan.quotas[7], 7);
      expect(plan.quotas.reduce((a, b) => a + b), 15);

      // 全部规则已到底时返回全 0 配额
      final allDone = allocateFeedQuotas(
        n: 4,
        maxTotal: 15,
        remainderOffset: 1,
        maxActiveRules: 5,
        ruleExhausted: [true, true, true, true],
      );
      expect(allDone.quotas, [0, 0, 0, 0]);
      expect(allDone.nextOffset, 1);
    });

    test('持续报错停留在第 1 页的规则自动降权，不饿死更深页码的健康规则', () {
      final plan = allocateFeedQuotas(
        n: 8,
        maxTotal: 15,
        remainderOffset: 0,
        maxActiveRules: 5,
        rulePages: [1, 1, 1, 5, 5, 5, 5, 5],
        ruleExhausted: List<bool>.filled(8, false),
        ruleErrorStreaks: [2, 3, 1, 0, 0, 0, 0, 0],
      );
      // 索引 0~2 虽停在第 1 页但连续报错，应让位给索引 3~7 五条健康规则
      expect(plan.quotas.sublist(0, 3), [0, 0, 0]);
      expect(plan.quotas.sublist(3), [3, 3, 3, 3, 3]);
    });
  });
}
