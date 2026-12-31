/// 选推单批配额分配（纯函数，便于单元测试）。
///
/// 单批最多 [maxTotal] 条；当传入 [maxActiveRules]（如 5）且规则数 `n > maxActiveRules` 时，
/// 本批次只激活 [maxActiveRules] 条规则均分 [maxTotal] 条配额，
/// 避免规则过多时单批并发/串行轰炸大量搜索接口触发风控，同时保证跨批次公平覆盖全部规则。
///
/// 若传入 [rulePages] / [ruleExhausted] / [ruleErrorStreaks]：
/// - 优先选择尚未到底、连续报错次数更少且 `currentPage` 最浅的规则，同级时再按 [remainderOffset] 轮转；
/// - 当未到底规则数少于本批活跃上限时，自动将配额全部分摊给存活规则，避免将名额浪费在已到底规则上；
/// - 彻底杜绝 App 重启或远端 Tab 回收导致 `_remainderOffset` 归零后「前几条规则翻到 20~30 页、后几条停在第 1 页」的进度失衡。
///
/// 返回本批次各规则配额及下一次使用的轮转游标。
({List<int> quotas, int nextOffset}) allocateFeedQuotas({
  required int n,
  required int maxTotal,
  required int remainderOffset,
  int? maxActiveRules,
  List<int>? rulePages,
  List<bool>? ruleExhausted,
  List<int>? ruleErrorStreaks,
}) {
  final quotas = List<int>.filled(n, 0);
  if (n <= 0 || maxTotal <= 0) {
    return (quotas: quotas, nextOffset: remainderOffset);
  }

  final int start = remainderOffset % n;
  final bool hasRulePages = rulePages != null && rulePages.length == n;
  final bool hasRuleExhausted =
      ruleExhausted != null && ruleExhausted.length == n;
  final bool hasRuleErrorStreaks =
      ruleErrorStreaks != null && ruleErrorStreaks.length == n;
  final bool hasPriorityMeta =
      hasRulePages || hasRuleExhausted || hasRuleErrorStreaks;

  final int liveCount = hasRuleExhausted
      ? ruleExhausted.where((e) => !e).length
      : n;
  if (hasRuleExhausted && liveCount == 0) {
    return (quotas: quotas, nextOffset: remainderOffset);
  }

  List<int> selectActiveIndices(int activeCount) {
    if (!hasPriorityMeta) {
      return [for (int r = 0; r < activeCount; r++) (start + r) % n];
    }
    final candidates = List<int>.generate(n, (i) => i)
      ..sort((a, b) {
        if (hasRuleExhausted) {
          final aEx = ruleExhausted[a] ? 1 : 0;
          final bEx = ruleExhausted[b] ? 1 : 0;
          if (aEx != bEx) return aEx.compareTo(bEx);
        }
        if (hasRuleErrorStreaks) {
          final cmp = ruleErrorStreaks[a].compareTo(ruleErrorStreaks[b]);
          if (cmp != 0) return cmp;
        }
        if (hasRulePages) {
          final cmp = rulePages[a].compareTo(rulePages[b]);
          if (cmp != 0) return cmp;
        }
        final aRel = (a - start + n) % n;
        final bRel = (b - start + n) % n;
        return aRel.compareTo(bRel);
      });
    return candidates.sublist(0, activeCount);
  }

  // 规则数超过单批活跃上限（或存活规则少于总规则）时，将 maxTotal 精准分摊给活跃存活规则
  final bool capByActiveLimit =
      maxActiveRules != null && maxActiveRules > 0 && n > maxActiveRules;
  final bool capByLiveCount = hasRuleExhausted && liveCount < n;
  if (capByActiveLimit || capByLiveCount) {
    int activeCount = n;
    if (capByActiveLimit && maxActiveRules < activeCount) {
      activeCount = maxActiveRules;
    }
    if (liveCount < activeCount) {
      activeCount = liveCount;
    }
    if (maxTotal < activeCount) {
      activeCount = maxTotal;
    }
    final int baseQuota = maxTotal ~/ activeCount;
    final int remainder = maxTotal % activeCount;
    final selected = selectActiveIndices(activeCount);
    for (int r = 0; r < activeCount; r++) {
      final int idx = selected[r];
      quotas[idx] = baseQuota + (r < remainder ? 1 : 0);
    }
    final int nextOffset = !hasPriorityMeta
        ? (start + activeCount) % n
        : (selected.last + 1) % n;
    return (quotas: quotas, nextOffset: nextOffset);
  }

  if (n <= maxTotal) {
    final int baseQuota = maxTotal ~/ n;
    final int remainder = maxTotal % n;
    for (int i = 0; i < n; i++) {
      quotas[i] = baseQuota;
    }
    int nextOffset = remainderOffset;
    if (remainder > 0) {
      final bonusIndices = selectActiveIndices(remainder);
      for (final idx in bonusIndices) {
        quotas[idx] += 1;
      }
      nextOffset = !hasPriorityMeta
          ? (start + remainder) % n
          : (bonusIndices.last + 1) % n;
    }
    return (quotas: quotas, nextOffset: nextOffset);
  }

  final selected = selectActiveIndices(maxTotal);
  for (final idx in selected) {
    quotas[idx] = 1;
  }
  final int nextOffset = !hasPriorityMeta
      ? (start + maxTotal) % n
      : (selected.last + 1) % n;
  return (quotas: quotas, nextOffset: nextOffset);
}
