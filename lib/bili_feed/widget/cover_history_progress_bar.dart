import 'package:PiliPlus/bili_feed/core/bili_history_progress_service.dart';
import 'package:PiliPlus/common/widgets/progress_bar/video_progress_indicator.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

/// 通用视频卡片封面底部观看历史细进度条
///
/// 仅局部订阅 [BiliHistoryProgressService.version]，不引起外层视频卡片重建。
class CoverHistoryProgressBar extends StatelessWidget {
  final String? bvid;
  final int duration;

  const CoverHistoryProgressBar({
    super.key,
    required this.bvid,
    this.duration = 0,
  });

  @override
  Widget build(BuildContext context) {
    if (bvid == null || bvid!.isEmpty) {
      return const SizedBox.shrink();
    }
    final colorScheme = ColorScheme.of(context);
    return Obx(() {
      BiliHistoryProgressService.version.value;
      final ratio = BiliHistoryProgressService.instance.progressRatioFor(
        bvid,
        fallbackDuration: duration,
      );
      if (ratio == null) {
        return const SizedBox.shrink();
      }
      return VideoProgressIndicator(
        color: colorScheme.primary,
        backgroundColor: colorScheme.secondaryContainer.withValues(alpha: 0.7),
        height: 3,
        radius: 0,
        progress: ratio,
      );
    });
  }
}
