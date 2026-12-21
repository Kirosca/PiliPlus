import 'package:PiliPlus/bili_feed/widget/cover_history_progress_bar.dart';
import 'package:PiliPlus/common/style.dart';
import 'package:PiliPlus/common/widgets/badge.dart';
import 'package:PiliPlus/common/widgets/image/image_save.dart';
import 'package:PiliPlus/common/widgets/image/network_img_layer.dart';
import 'package:PiliPlus/common/widgets/stat/stat.dart';
import 'package:PiliPlus/common/widgets/video_card/video_card_h.dart';
import 'package:PiliPlus/common/widgets/video_popup_menu.dart';
import 'package:PiliPlus/models/horizontal_video_model.dart';
import 'package:PiliPlus/utils/date_utils.dart';
import 'package:PiliPlus/utils/duration_utils.dart';
import 'package:PiliPlus/utils/platform_utils.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

/// 搜索结果页多列竖向视频卡片（对齐首页推荐/选推卡片样式，并保留搜索关键词高亮）
class SearchVideoCardV extends StatelessWidget {
  final HorizontalVideoModel videoItem;
  final VoidCallback? onRemove;
  final Widget? qualityBadge;

  const SearchVideoCardV({
    super.key,
    required this.videoItem,
    this.onRemove,
    this.qualityBadge,
  });

  static final _shortFormat = DateFormat('M-d');
  static final _longFormat = DateFormat('yy-M-d');

  void _onLongPress() => imageSaveDialog(
    bvid: videoItem.bvid,
    title: videoItem.title,
    cover: videoItem.cover,
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Stack(
      clipBehavior: .none,
      children: [
        Card(
          clipBehavior: .hardEdge,
          child: InkWell(
            onTap: () => pushVideoH(videoItem),
            onLongPress: _onLongPress,
            onSecondaryTap: PlatformUtils.isMobile ? null : _onLongPress,
            child: Column(
              crossAxisAlignment: .start,
              children: [
                AspectRatio(
                  aspectRatio: Style.aspectRatio,
                  child: LayoutBuilder(
                    builder: (context, boxConstraints) {
                      final maxWidth = boxConstraints.maxWidth;
                      final maxHeight = boxConstraints.maxHeight;
                      return Stack(
                        clipBehavior: .none,
                        children: [
                          NetworkImgLayer(
                            src: videoItem.cover,
                            width: maxWidth,
                            height: maxHeight,
                            type: .emote,
                          ),
                          if (qualityBadge case final qBadge?)
                            Positioned(
                              top: 6,
                              left: 6,
                              child: ConstrainedBox(
                                constraints: BoxConstraints(
                                  maxWidth: (maxWidth - 12)
                                      .clamp(0.0, double.infinity),
                                ),
                                child: qBadge,
                              ),
                            ),
                          if (videoItem.badge case final badge?)
                            PBadge(
                              text: badge,
                              top: 6,
                              right: 6,
                              size: .small,
                              type: switch (badge) {
                                '充电专属' => .error,
                                _ => .primary,
                              },
                            ),
                          if (videoItem.duration > 0)
                            PBadge(
                              bottom: 6,
                              right: 7,
                              size: .small,
                              type: .gray,
                              text: DurationUtils.formatDuration(
                                videoItem.duration,
                              ),
                            ),
                          Positioned(
                            left: 0,
                            right: 0,
                            bottom: 0,
                            child: CoverHistoryProgressBar(
                              bvid: videoItem.bvid,
                              duration: videoItem.duration,
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
                _buildContent(theme),
              ],
            ),
          ),
        ),
        Positioned(
          right: -5,
          bottom: -2,
          width: 29,
          height: 29,
          child: VideoPopupMenu(
            iconSize: 17,
            videoItem: videoItem,
            onRemove: onRemove,
          ),
        ),
      ],
    );
  }

  Widget _buildContent(ThemeData theme) {
    final pubdate = videoItem.pubdate;
    return Expanded(
      child: Padding(
        padding: const .fromLTRB(6, 5, 6, 5),
        child: Column(
          crossAxisAlignment: .start,
          children: [
            Expanded(
              child: videoItem.titleList?.isNotEmpty == true
                  ? Text.rich(
                      maxLines: 2,
                      overflow: .ellipsis,
                      TextSpan(
                        children: videoItem.titleList!
                            .map(
                              (e) => TextSpan(
                                text: e.text,
                                style: TextStyle(
                                  height: 1.38,
                                  color: e.isEm
                                      ? theme.colorScheme.primary
                                      : theme.colorScheme.onSurface,
                                ),
                              ),
                            )
                            .toList(),
                      ),
                    )
                  : Text(
                      videoItem.title,
                      maxLines: 2,
                      overflow: .ellipsis,
                      style: const TextStyle(height: 1.38),
                    ),
            ),
            if (videoItem.isLive != true)
              Row(
                children: [
                  Expanded(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          StatWidget(
                            type: .play,
                            value: videoItem.stat.view,
                          ),
                          const SizedBox(width: 4),
                          StatWidget(
                            type: .danmaku,
                            value: videoItem.stat.danmu,
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (pubdate != null && pubdate > 0) ...[
                    const SizedBox(width: 4),
                    Text(
                      DateFormatUtils.dateFormat(
                        pubdate,
                        short: _shortFormat,
                        long: _longFormat,
                      ),
                      maxLines: 1,
                      style: TextStyle(
                        fontSize: theme.textTheme.labelSmall!.fontSize,
                        color: theme.colorScheme.outline.withValues(alpha: 0.8),
                      ),
                    ),
                    const SizedBox(width: 2),
                  ],
                ],
              ),
            Row(
              children: [
                Expanded(
                  child: Text(
                    videoItem.owner.name.toString(),
                    maxLines: 1,
                    overflow: .ellipsis,
                    semanticsLabel: 'UP：${videoItem.owner.name}',
                    style: TextStyle(
                      height: 1.5,
                      fontSize: theme.textTheme.labelMedium!.fontSize,
                      color: theme.colorScheme.outline,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
