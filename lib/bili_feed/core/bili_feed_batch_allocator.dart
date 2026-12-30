/// 选推单批配额分配（纯函数，便于单元测试）。
///
/// 单批最多 [maxTotal] 条；当传入 [maxActiveRules]（如 5）且规则数 `n > maxActiveRules` 时，
/// 本批次只激活 [maxActiveRules] 条规则均分 [maxTotal] 条配额，
/// 避免规则过多时单批并发/串行轰炸大量搜索接口触发风控，同时保证跨批次公平覆盖全部规则。
///
/// 若传入 [rulePages] / [ruleExhausted]：
/// - 优先选择尚未到底且 `currentPage` 最浅的规则，同页码时再按 [remainderOffset] 轮转；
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
}) {
  final quotas = List<int>.filled(n, 0);
  if (n <= 0 || maxTotal <= 0) {
    return (quotas: quotas, nextOffset: remainderOffset);
  }

  final int start = remainderOffset % n;
  final bool hasRulePages = rulePages != null && rulePages.length == n;
  final bool hasRuleExhausted =
      ruleExhausted != null && ruleExhausted.length == n;

  List<int> selectActiveIndices(int activeCount) {
    if (!hasRulePages && !hasRuleExhausted) {
      return [for (int r = 0; r < activeCount; r++) (start + r) % n];
    }
    final candidates = List<int>.generate(n, (i) => i)
      ..sort((a, b) {
        if (hasRuleExhausted) {
          final aEx = ruleExhausted[a] ? 1 : 0;
          final bEx = ruleExhausted[b] ? 1 : 0;
          if (aEx != bEx) return aEx.compareTo(bEx);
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

  // 规则数超过单批活跃上限时，只轮转激活 maxActiveRules 条规则来分摊 maxTotal 配额
  if (maxActiveRules != null && maxActiveRules > 0 && n > maxActiveRules) {
    final int activeCount = maxActiveRules < maxTotal
        ? maxActiveRules
        : maxTotal;
    final int baseQuota = maxTotal ~/ activeCount;
    final int remainder = maxTotal % activeCount;
    final selected = selectActiveIndices(activeCount);
    for (int r = 0; r < activeCount; r++) {
      final int idx = selected[r];
      quotas[idx] = baseQuota + (r < remainder ? 1 : 0);
    }
    final int nextOffset = (!hasRulePages && !hasRuleExhausted)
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
      nextOffset = (!hasRulePages && !hasRuleExhausted)
          ? (start + remainder) % n
          : (bonusIndices.last + 1) % n;
    }
    return (quotas: quotas, nextOffset: nextOffset);
  }

  final selected = selectActiveIndices(maxTotal);
  for (final idx in selected) {
    quotas[idx] = 1;
  }
  final int nextOffset = (!hasRulePages && !hasRuleExhausted)
      ? (start + maxTotal) % n
      : (selected.last + 1) % n;
  return (quotas: quotas, nextOffset: nextOffset);
}
