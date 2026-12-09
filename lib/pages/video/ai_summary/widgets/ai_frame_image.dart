import 'dart:typed_data';

import 'package:PiliPlus/common/constants.dart';
import 'package:PiliPlus/services/ai/ai_frame.dart';
import 'package:PiliPlus/utils/duration_utils.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:material_ui/material_ui.dart';

/// 根据时间戳展示 B 站视频快照中的一帧。
///
/// 快照本身分辨率较低；如果调用方提供 [onCaptureHd]，
/// 用户可以点击图片/「高清」按钮从播放器截取全分辨率画面。
class AiFrameImage extends StatefulWidget {
  const AiFrameImage({
    super.key,
    required this.bvid,
    required this.cid,
    required this.seconds,
    this.onSeek,
    this.onCaptureHd,
  });

  final String bvid;
  final int cid;
  final int seconds;
  final ValueChanged<int>? onSeek;
  final Future<Uint8List?> Function(int seconds)? onCaptureHd;

  @override
  State<AiFrameImage> createState() => _AiFrameImageState();
}

class _AiFrameImageState extends State<AiFrameImage> {
  AiFrame? _frame;
  Uint8List? _hd;
  bool _loading = true;
  bool _capturing = false;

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
      _hd = null;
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

  Future<void> _capture() async {
    final callback = widget.onCaptureHd;
    if (callback == null || _capturing) return;
    setState(() => _capturing = true);
    final bytes = await callback(widget.seconds);
    if (!mounted) return;
    setState(() {
      _capturing = false;
      _hd = bytes;
    });
    if (bytes == null) {
      SmartDialog.showToast('高清截图失败');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final frame = _frame;
    if (_loading || (frame == null && _hd == null)) {
      return const SizedBox.shrink();
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: _hd != null
                  ? Image.memory(
                      _hd!,
                      width: width,
                      fit: BoxFit.fitWidth,
                      gaplessPlayback: true,
                    )
                  : GestureDetector(
                      onTap: widget.onCaptureHd == null ? null : _capture,
                      child: SizedBox(
                        width: width,
                        height: width * frame!.cellHeight / frame.cellWidth,
                        child: _buildSprite(theme, frame, width),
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
                if (widget.onCaptureHd != null && _hd == null)
                  TextButton.icon(
                    style: TextButton.styleFrom(
                      minimumSize: Size.zero,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: _capturing ? null : _capture,
                    icon: _capturing
                        ? const SizedBox(
                            width: 12,
                            height: 12,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.hd_outlined, size: 14),
                    label: Text(
                      _capturing ? '截取中' : '高清',
                      style: const TextStyle(fontSize: 11),
                    ),
                  ),
                if (widget.onSeek != null)
                  InkWell(
                    onTap: () => widget.onSeek!(widget.seconds),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 4,
                      ),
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

  Widget _buildSprite(ThemeData theme, AiFrame frame, double width) {
    final scale = frame.cellWidth > 0 ? width / frame.cellWidth : 1.0;
    return Stack(
      clipBehavior: Clip.hardEdge,
      children: [
        ColoredBox(
          color: theme.colorScheme.surfaceContainerHighest.withValues(
            alpha: 0.4,
          ),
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
    );
  }
}
