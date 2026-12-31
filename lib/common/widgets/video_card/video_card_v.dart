import 'package:PiliPlus/bili_feed/widget/cover_history_progress_bar.dart';
import 'package:PiliPlus/common/style.dart';
import 'package:PiliPlus/common/widgets/badge.dart';
import 'package:PiliPlus/common/widgets/image/image_save.dart';
import 'package:PiliPlus/common/widgets/image/network_img_layer.dart';
import 'package:PiliPlus/common/widgets/stat/stat.dart';
import 'package:PiliPlus/common/widgets/video_popup_menu.dart';
import 'package:PiliPlus/http/search.dart';
import 'package:PiliPlus/models/home/rcmd/result.dart';
import 'package:PiliPlus/models/model_rec_video_item.dart';
import 'package:PiliPlus/models_new/video/video_detail/dimension.dart';
import 'package:PiliPlus/utils/app_scheme.dart';
import 'package:PiliPlus/utils/date_utils.dart';
import 'package:PiliPlus/utils/extension/dimension_ext.dart';
import 'package:PiliPlus/utils/id_utils.dart';
import 'package:PiliPlus/utils/page_utils.dart';
import 'package:PiliPlus/utils/platform_utils.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

// 视频卡片 - 垂直布局
class VideoCardV extends StatelessWidget {
  final BaseRcmdVideoItemModel videoItem;
  final VoidCallback? onRemove;
  final Widget? qualityBadge;
  final Duration? imageFadeInDuration;
  final ValueGetter<Widget?>? imagePlaceholder;

  const VideoCardV({
    super.key,
    required this.videoItem,
    this.onRemove,
    this.qualityBadge,
    this.imageFadeInDuration,
    this.imagePlaceholder,
  });

  Future<void> onPushDetail() async {
    switch (videoItem.goto) {
      case 'bangumi':
        PageUtils.viewPgc(epId: videoItem.param!);
        break;
      case 'av':
        var bvid = videoItem.bvid ?? IdUtils.av2bv(videoItem.aid!);
        var cid = videoItem.cid;
        Dimension? dimension;
        if (videoItem is RcmdVideoItemAppModel) {
          dimension = videoItem.uri?.dimension;
        }
        if (cid == null) {
          if (await SearchHttp.ab2cWithDimension(aid: videoItem.aid, bvid: bvid)
              case final res?) {
            cid = res.cid;
            dimension ??= res.dimension;
          }
        }
        if (cid != null) {
          PageUtils.toVideoPage(
            aid: videoItem.aid,
            bvid: bvid,
            cid: cid,
            cover: videoItem.cover,
            title: videoItem.title,
            dimension: dimension,
          );
        }
        break;
      // 动态
      case 'picture':
        try {
          PiliScheme.routePushFromUrl(videoItem.uri!);
        } catch (err) {
          SmartDialog.showToast(err.toString());
        }
        break;
      default:
        if (videoItem.uri?.isNotEmpty == true) {
          PiliScheme.routePushFromUrl(videoItem.uri!);
        }
    }
  }

  @override
  Widget build(BuildContext context) {
    void onLongPress() => imageSaveDialog(
      title: videoItem.title,
      cover: videoItem.cover,
      bvid: videoItem.bvid,
    );
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Card(
          child: InkWell(
            onTap: onPushDetail,
            onLongPress: onLongPress,
            onSecondaryTap: PlatformUtils.isMobile ? null : onLongPress,
            borderRadius: const .all(.circular(12)),
            child: Column(
              crossAxisAlignment: .start,
              children: [
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    AspectRatio(
                      aspectRatio: Style.aspectRatio,
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          final width = constraints.maxWidth;
                          final height = constraints.maxHeight;
                          final fadeDuration =
                              imageFadeInDuration ??
                              const Duration(milliseconds: 120);
                          if (width.isFinite &&
                              width > 0 &&
                              height.isFinite &&
                              height > 0) {
                            return NetworkImgLayer(
                              src: videoItem.cover,
                              width: width,
                              height: height,
                              borderRadius: const .vertical(top: .circular(12)),
                              fadeInDuration: fadeDuration,
                              placeHolder: imagePlaceholder,
                            );
                          }
                          return NetworkImgLayer.adaptive(
                            src: videoItem.cover,
                            borderRadius: const .vertical(top: .circular(12)),
                            fadeInDuration: fadeDuration,
                            placeHolder: imagePlaceholder,
                          );
                        },
                      ),
                    ),
                    if (qualityBadge case final qBadge?)
                      Positioned(
                        top: 6,
                        left: 6,
                        right: 6,
                        child: Align(
                          alignment: .topLeft,
                          child: qBadge,
                        ),
                      ),
                    Positioned.fill(
                      child: CoverHistoryProgressBar(
                        bvid: videoItem.bvid,
                        duration: videoItem.duration,
                        badgeRight: 7,
                        badgeSize: .small,
                        radius: 0,
                      ),
                    ),
                  ],
                ),
                content(context),
              ],
            ),
          ),
        ),
        if (videoItem.goto == 'av')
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

  Widget content(BuildContext context) {
    final theme = Theme.of(context);
    return Expanded(
      child: Padding(
        padding: const .fromLTRB(6, 5, 6, 5),
        child: Column(
          crossAxisAlignment: .start,
          children: [
            Expanded(
              child: Text(
                videoItem.title,
                maxLines: 2,
                overflow: .ellipsis,
                style: const TextStyle(height: 1.38),
              ),
            ),
            videoStat(theme),
            Row(
              spacing: 2,
              children: [
                if (videoItem.goto == 'bangumi')
                  PBadge(
                    text: videoItem.pgcBadge,
                    isStack: false,
                    size: .small,
                    type: .line_primary,
                    fontSize: 9,
                  ),
                if (videoItem.rcmdReason != null)
                  PBadge(
                    text: videoItem.rcmdReason,
                    isStack: false,
                    size: .small,
                    type: .secondary,
                  ),
                if (videoItem.goto == 'picture')
                  const PBadge(
                    text: '动态',
                    isStack: false,
                    size: .small,
                    type: .line_primary,
                    fontSize: 9,
                  ),
                if (videoItem.isFollowed)
                  const PBadge(
                    text: '已关注',
                    isStack: false,
                    size: .small,
                    type: .secondary,
                  ),
                Expanded(
                  flex: 1,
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
                if (videoItem.goto == 'av') const SizedBox(width: 10),
              ],
            ),
          ],
        ),
      ),
    );
  }

  static final shortFormat = DateFormat('M-d');
  static final longFormat = DateFormat('yy-M-d');

  // 竖版卡片底栏微调：直接写像素数 Offset(左右, 上下)，负值=左/上，正值=右/下（底层自动按字体与缩放自适应）
  static const Offset _danmakuIconOffset = Offset.zero;
  static const Offset _danmakuTextOffset = Offset.zero;
  static const Offset _pubdateOffset = Offset(1, 0);

  Widget videoStat(ThemeData theme) {
    final statWidgets = <Widget>[
      StatWidget(
        type: .play,
        value: videoItem.stat.view,
      ),
      if (videoItem.goto != 'picture') ...[
        const SizedBox(width: 4),
        StatWidget(
          type: .danmaku,
          value: videoItem.stat.danmu,
          iconOffset: _danmakuIconOffset,
          textOffset: _danmakuTextOffset,
        ),
      ],
    ];
    if (videoItem is RcmdVideoItemModel ||
        (videoItem.pubdate != null && videoItem.pubdate != 0)) {
      final dateText = OpticallyCenteredText(
        DateFormatUtils.dateFormat(
          videoItem.pubdate,
          short: shortFormat,
          long: longFormat,
        ),
        maxLines: 1,
        offset: _pubdateOffset,
        alignBaselineToIconSize: StatWidget.defaultIconSize,
        style: TextStyle(
          fontSize: theme.textTheme.labelSmall!.fontSize,
          color: theme.colorScheme.outline.withValues(alpha: 0.8),
        ),
      );
      return LayoutBuilder(
        builder: (context, constraints) {
          final row = Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: statWidgets,
              ),
              Padding(
                padding: const EdgeInsets.only(left: 4, right: 2),
                child: dateText,
              ),
            ],
          );
          if (!constraints.maxWidth.isFinite || constraints.maxWidth <= 0) {
            return row;
          }
          return FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: ConstrainedBox(
              constraints: BoxConstraints(minWidth: constraints.maxWidth),
              child: row,
            ),
          );
        },
      );
    }
    return Row(children: statWidgets);
  }
}
