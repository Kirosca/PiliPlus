import 'dart:math' as math;

import 'package:PiliPlus/bili_feed/model/bili_feed_video_item.dart';
import 'package:PiliPlus/models/common/search/video_search_type.dart';

/// 按频道排序方式就地整理单批选推视频（纯函数，便于单元测试）。
///
/// - `batch.length <= 1` 时直接返回；
/// - [ArchiveFilterType.totalrank]（默认综合排序）时使用 [random] 随机打散交织；
/// - 其余排序方式按对应指标执行**稳定降序排序**：
///   - [ArchiveFilterType.click] -> `item.stat.view`
///   - [ArchiveFilterType.pubdate] -> `item.pubdate`
///   - [ArchiveFilterType.dm] -> `item.stat.danmu`
///   - [ArchiveFilterType.stow] -> `BiliFeedStat.favorite`
///   - [ArchiveFilterType.scores] -> `BiliFeedStat.reply`
/// - 缺失指标（`null`）按 `-1` 处理，排在有效数值之后；
/// - 主指标相同时依次按 `pubdate ?? -1` 降序、原始索引升序兜底（保证稳定性）。
void sortFeedBatch(
  List<BiliFeedVideoItemModel> batch,
  ArchiveFilterType sortOrder, {
  math.Random? random,
}) {
  if (batch.length <= 1) return;

  if (sortOrder == ArchiveFilterType.totalrank) {
    batch.shuffle(random ?? math.Random());
    return;
  }

  final indexed =
      List<
        ({BiliFeedVideoItemModel item, int metric, int pubdate, int index})
      >.generate(
        batch.length,
        (index) {
          final item = batch[index];
          return (
            item: item,
            metric: _extractSortMetric(item, sortOrder) ?? -1,
            pubdate: item.pubdate ?? -1,
            index: index,
          );
        },
        growable: false,
      )..sort((a, b) {
        final primary = b.metric.compareTo(a.metric);
        if (primary != 0) return primary;
        final secondary = b.pubdate.compareTo(a.pubdate);
        if (secondary != 0) return secondary;
        return a.index.compareTo(b.index);
      });

  for (int i = 0; i < indexed.length; i++) {
    batch[i] = indexed[i].item;
  }
}

int? _extractSortMetric(
  BiliFeedVideoItemModel item,
  ArchiveFilterType sortOrder,
) {
  final stat = item.stat;
  return switch (sortOrder) {
    ArchiveFilterType.totalrank => null,
    ArchiveFilterType.click => stat.view,
    ArchiveFilterType.pubdate => item.pubdate,
    ArchiveFilterType.dm => stat.danmu,
    ArchiveFilterType.stow => stat is BiliFeedStat ? stat.favorite : null,
    ArchiveFilterType.scores => stat is BiliFeedStat ? stat.reply : null,
  };
}
