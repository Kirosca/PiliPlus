/// 选推单批配额分配（纯函数，便于单元测试）。
///
/// 单批最多 [maxTotal] 条；当传入 [maxActiveRules]（如 5）且规则数 `n > maxActiveRules` 时，
/// 本批次只从 [remainderOffset] 开始轮转激活 [maxActiveRules] 条规则均分 [maxTotal] 条配额，
/// 避免规则过多时单批并发/串行轰炸大量搜索接口触发风控，同时保证跨批次公平覆盖全部规则。
///
/// - 活跃规则数 `activeCount <= maxTotal` 时按 `maxTotal ~/ activeCount` 均分，余数按轮转分摊；
/// - 未限制 [maxActiveRules] 且 `n > maxTotal` 时按游标轮转挑选 [maxTotal] 条规则各 1 条。
///
/// 返回本批次各规则配额及下一次使用的轮转游标。
({List<int> quotas, int nextOffset}) allocateFeedQuotas({
  required int n,
  required int maxTotal,
  required int remainderOffset,
  int? maxActiveRules,
}) {
  final quotas = List<int>.filled(n, 0);
  if (n <= 0 || maxTotal <= 0) {
    return (quotas: quotas, nextOffset: remainderOffset);
  }

  final int start = remainderOffset % n;

  // 规则数超过单批活跃上限时，只轮转激活 maxActiveRules 条规则来分摊 maxTotal 配额
  if (maxActiveRules != null && maxActiveRules > 0 && n > maxActiveRules) {
    final int activeCount = maxActiveRules < maxTotal
        ? maxActiveRules
        : maxTotal;
    final int baseQuota = maxTotal ~/ activeCount;
    final int remainder = maxTotal % activeCount;
    for (int r = 0; r < activeCount; r++) {
      final int idx = (start + r) % n;
      quotas[idx] = baseQuota + (r < remainder ? 1 : 0);
    }
    return (quotas: quotas, nextOffset: (start + activeCount) % n);
  }

  if (n <= maxTotal) {
    final int baseQuota = maxTotal ~/ n;
    final int remainder = maxTotal % n;
    for (int i = 0; i < n; i++) {
      quotas[i] = baseQuota;
    }
    int nextOffset = remainderOffset;
    if (remainder > 0) {
      for (int r = 0; r < remainder; r++) {
        quotas[(start + r) % n] += 1;
      }
      nextOffset = (start + remainder) % n;
    }
    return (quotas: quotas, nextOffset: nextOffset);
  }

  for (int r = 0; r < maxTotal; r++) {
    quotas[(start + r) % n] = 1;
  }
  return (quotas: quotas, nextOffset: (start + maxTotal) % n);
}
