/// 选推单批配额分配（纯函数，便于单元测试）。
///
/// 单批最多 [maxTotal] 条：
/// - 规则数 `n <= maxTotal` 时按 `maxTotal ~/ n` 均分，余数从 [remainderOffset]
///   开始轮转分摊，避免每次都是前几条规则多拿 1 条；
/// - 规则数 `n > maxTotal` 时按游标轮转挑选 [maxTotal] 条规则各 1 条，
///   避免为所有规则都分配 1 条导致请求风暴。
///
/// 返回本批次各规则配额及下一次使用的轮转游标。
({List<int> quotas, int nextOffset}) allocateFeedQuotas({
  required int n,
  required int maxTotal,
  required int remainderOffset,
}) {
  final quotas = List<int>.filled(n, 0);
  if (n <= 0 || maxTotal <= 0) {
    return (quotas: quotas, nextOffset: remainderOffset);
  }

  if (n <= maxTotal) {
    final int baseQuota = maxTotal ~/ n;
    final int remainder = maxTotal % n;
    for (int i = 0; i < n; i++) {
      quotas[i] = baseQuota;
    }
    int nextOffset = remainderOffset;
    if (remainder > 0) {
      final int start = remainderOffset % n;
      for (int r = 0; r < remainder; r++) {
        quotas[(start + r) % n] += 1;
      }
      nextOffset = (start + remainder) % n;
    }
    return (quotas: quotas, nextOffset: nextOffset);
  }

  final int start = remainderOffset % n;
  for (int r = 0; r < maxTotal; r++) {
    quotas[(start + r) % n] = 1;
  }
  return (quotas: quotas, nextOffset: (start + maxTotal) % n);
}
