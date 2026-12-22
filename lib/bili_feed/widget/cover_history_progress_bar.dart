import 'package:PiliPlus/bili_feed/core/bili_history_progress_service.dart';
import 'package:PiliPlus/common/widgets/badge.dart';
import 'package:PiliPlus/common/widgets/progress_bar/video_progress_indicator.dart';
import 'package:PiliPlus/models/common/badge_type.dart';
import 'package:PiliPlus/utils/duration_utils.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

/// 通用视频卡片封面观看历史进度叠层（完全复用原版历史记录页样式）
///
/// - 有观看记录且开关开启时：复用原版 [HistoryItem] 的右下角 `已看完` / `进度/总时长` 角标 + 底部 4px [VideoProgressIndicator]
/// - 无观看记录或开关关闭时：回退为原版右下角总时长 [PBadge]
/// - 仅局部订阅全局 [BiliHistoryProgressService.version] 与当前 `bvid` 的细粒度 notifier，不引起其他卡片重建
class CoverHistoryProgressBar extends StatefulWidget {
  final String? bvid;
  final int duration;
  final double badgeRight;
  final PBadgeSize badgeSize;
  final double radius;

  const CoverHistoryProgressBar({
    super.key,
    required this.bvid,
    this.duration = 0,
    this.badgeRight = 6.0,
    this.badgeSize = PBadgeSize.medium,
    this.radius = 10,
  });

  @override
  State<CoverHistoryProgressBar> createState() =>
      _CoverHistoryProgressBarState();
}

class _CoverHistoryProgressBarState extends State<CoverHistoryProgressBar> {
  ValueNotifier<int>? _bvidNotifier;

  @override
  void initState() {
    super.initState();
    _bvidNotifier = BiliHistoryProgressService.instance.acquireBvidNotifier(
      widget.bvid,
    );
  }

  @override
  void didUpdateWidget(covariant CoverHistoryProgressBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.bvid != widget.bvid) {
      BiliHistoryProgressService.instance.releaseBvidNotifier(oldWidget.bvid);
      _bvidNotifier = BiliHistoryProgressService.instance.acquireBvidNotifier(
        widget.bvid,
      );
    }
  }

  @override
  void dispose() {
    BiliHistoryProgressService.instance.releaseBvidNotifier(widget.bvid);
    _bvidNotifier = null;
    super.dispose();
  }

  Widget _buildContent(BuildContext context) {
    final colorScheme = ColorScheme.of(context);
    final service = BiliHistoryProgressService.instance;
    final entry = service.entryFor(widget.bvid);
    final ratio = entry != null
        ? BiliHistoryProgressService.computeProgressRatio(
            progress: entry.progress,
            duration: entry.duration > 0 ? entry.duration : widget.duration,
          )
        : null;

    if (entry != null && ratio != null) {
      final resolvedDuration = entry.duration > 0
          ? entry.duration
          : widget.duration;
      final displayProgress = resolvedDuration > 0
          ? entry.progress.clamp(0, resolvedDuration)
          : entry.progress;
      return Stack(
        clipBehavior: Clip.none,
        children: [
          if (resolvedDuration > 0 || entry.progress == -1)
            PBadge(
              text: entry.progress == -1
                  ? '已看完'
                  : '${DurationUtils.formatDuration(displayProgress)}/${DurationUtils.formatDuration(resolvedDuration)}',
              right: widget.badgeRight,
              bottom: 8,
              size: widget.badgeSize,
              type: PBadgeType.gray,
            ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: VideoProgressIndicator(
              color: colorScheme.primary,
              backgroundColor: colorScheme.secondaryContainer,
              radius: widget.radius,
              progress: ratio,
            ),
          ),
        ],
      );
    }

    if (widget.duration > 0) {
      return Stack(
        clipBehavior: Clip.none,
        children: [
          PBadge(
            text: DurationUtils.formatDuration(widget.duration),
            right: widget.badgeRight,
            bottom: 6,
            size: widget.badgeSize,
            type: PBadgeType.gray,
          ),
        ],
      );
    }

    return const SizedBox.shrink();
  }

  @override
  Widget build(BuildContext context) {
    final notifier = _bvidNotifier;
    return Obx(() {
      BiliHistoryProgressService.version.value;
      if (notifier == null) {
        return _buildContent(context);
      }
      return ValueListenableBuilder<int>(
        valueListenable: notifier,
        builder: (context, _, _) => _buildContent(context),
      );
    });
  }
}
