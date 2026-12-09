import 'package:PiliPlus/common/constants.dart';
import 'package:PiliPlus/services/ai/ai_frame.dart';
import 'package:PiliPlus/utils/duration_utils.dart';
import 'package:material_ui/material_ui.dart';

/// 根据时间戳展示 B 站视频快照中的一帧，加载失败时自动隐藏。
///
/// 雪碧图交给 Flutter 的 ImageCache 管理（自动回收），不自行长期持有解码结果。
class AiFrameImage extends StatefulWidget {
  const AiFrameImage({
    super.key,
    required this.bvid,
    required this.cid,
    required this.seconds,
    this.onSeek,
  });

  final String bvid;
  final int cid;
  final int seconds;
  final ValueChanged<int>? onSeek;

  @override
  State<AiFrameImage> createState() => _AiFrameImageState();
}

class _AiFrameImageState extends State<AiFrameImage> {
  AiFrame? _frame;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(AiFrameImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.bvid != widget.bvid ||
        oldWidget.cid != widget.cid ||
        oldWidget.seconds != widget.seconds) {
      _frame = null;
      _loading = true;
      _load();
    }
  }

  Future<void> _load() async {
    final data = await AiVideoShotService.load(widget.bvid, widget.cid);
    if (!mounted) return;
    final frame = data == null
        ? null
        : AiVideoShotService.frameAt(data, widget.seconds);
    setState(() {
      _frame = frame;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final frame = _frame;
    if (_loading || frame == null) return const SizedBox.shrink();

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final height = frame.cellWidth > 0 && frame.cellHeight > 0
            ? width * frame.cellHeight / frame.cellWidth
            : width * 9 / 16;
        final scale = frame.cellWidth > 0 ? width / frame.cellWidth : 1.0;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: SizedBox(
                width: width,
                height: height,
                child: Stack(
                  clipBehavior: Clip.hardEdge,
                  children: [
                    ColoredBox(
                      color: theme.colorScheme.surfaceContainerHighest
                          .withValues(alpha: 0.4),
                      child: const SizedBox.expand(),
                    ),
                    Positioned(
                      left: -frame.x * frame.cellWidth * scale,
                      top: -frame.y * frame.cellHeight * scale,
                      width: frame.spriteWidth * scale,
                      height: frame.spriteHeight * scale,
                      child: Image.network(
                        frame.url,
                        fit: BoxFit.fill,
                        headers: Constants.baseHeaders,
                        gaplessPlayback: true,
                        errorBuilder: (_, _, _) => const SizedBox.shrink(),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                Icon(
                  Icons.image_outlined,
                  size: 12,
                  color: theme.colorScheme.outline,
                ),
                const SizedBox(width: 4),
                Text(
                  '画面 ${DurationUtils.formatDuration(widget.seconds)}',
                  style: TextStyle(
                    fontSize: 11,
                    color: theme.colorScheme.outline,
                  ),
                ),
                const Spacer(),
                if (widget.onSeek != null)
                  InkWell(
                    onTap: () => widget.onSeek!(widget.seconds),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Text(
                        '跳到此处',
                        style: TextStyle(
                          fontSize: 11,
                          color: theme.colorScheme.primary,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        );
      },
    );
  }
}
