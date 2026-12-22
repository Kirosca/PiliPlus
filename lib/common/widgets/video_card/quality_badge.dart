import 'dart:io';

import 'package:PiliPlus/bili_feed/core/bili_quality_scoring.dart';
import 'package:PiliPlus/utils/duration_utils.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:material_ui/material_ui.dart';

/// 12 类品质品级配色定义（与 JS 原版 CSS 保持一致）
class _QualityBadgePalette {
  final Color start;
  final Color end;
  final Color border;
  final Color textColor;

  const _QualityBadgePalette({
    required this.start,
    required this.end,
    required this.border,
    this.textColor = Colors.white,
  });
}

const Map<String, _QualityBadgePalette> _palettes = {
  'q-hall-of-fame': _QualityBadgePalette(
    start: Color.fromRGBO(255, 170, 0, 0.95),
    end: Color.fromRGBO(255, 102, 0, 0.95),
    border: Color.fromRGBO(255, 235, 180, 0.70),
  ),
  'q-viral-short': _QualityBadgePalette(
    start: Color.fromRGBO(6, 182, 212, 0.95),
    end: Color.fromRGBO(16, 185, 129, 0.95),
    border: Color.fromRGBO(165, 243, 252, 0.70),
  ),
  'q-hardcore': _QualityBadgePalette(
    start: Color.fromRGBO(245, 158, 11, 0.92),
    end: Color.fromRGBO(217, 119, 6, 0.92),
    border: Color.fromRGBO(255, 215, 0, 0.50),
  ),
  'q-high-reputation': _QualityBadgePalette(
    start: Color.fromRGBO(0, 174, 236, 0.92),
    end: Color.fromRGBO(0, 120, 215, 0.92),
    border: Color.fromRGBO(180, 230, 255, 0.50),
  ),
  'q-hidden-gem': _QualityBadgePalette(
    start: Color.fromRGBO(147, 51, 234, 0.92),
    end: Color.fromRGBO(99, 102, 241, 0.92),
    border: Color.fromRGBO(220, 180, 255, 0.50),
  ),
  'q-balanced-masterpiece': _QualityBadgePalette(
    start: Color.fromRGBO(71, 85, 105, 0.95),
    end: Color.fromRGBO(30, 41, 59, 0.98),
    border: Color.fromRGBO(226, 232, 240, 0.75),
  ),
  'q-opinion-storm': _QualityBadgePalette(
    start: Color.fromRGBO(236, 72, 153, 0.95),
    end: Color.fromRGBO(168, 85, 247, 0.95),
    border: Color.fromRGBO(251, 207, 232, 0.70),
  ),
  'q-heated-debate': _QualityBadgePalette(
    start: Color.fromRGBO(37, 99, 235, 0.95),
    end: Color.fromRGBO(79, 70, 229, 0.95),
    border: Color.fromRGBO(191, 219, 254, 0.70),
  ),
  'q-danmaku-carnival': _QualityBadgePalette(
    start: Color.fromRGBO(255, 68, 102, 0.92),
    end: Color.fromRGBO(255, 120, 40, 0.92),
    border: Color.fromRGBO(255, 200, 210, 0.50),
  ),
  'q-warning': _QualityBadgePalette(
    start: Color.fromRGBO(220, 38, 38, 0.92),
    end: Color.fromRGBO(153, 27, 27, 0.92),
    border: Color.fromRGBO(254, 202, 202, 0.50),
  ),
  'q-routine': _QualityBadgePalette(
    start: Color.fromRGBO(16, 110, 75, 0.88),
    end: Color.fromRGBO(10, 70, 50, 0.92),
    border: Color.fromRGBO(74, 222, 128, 0.35),
  ),
  'q-low-sample': _QualityBadgePalette(
    start: Color.fromRGBO(30, 41, 59, 0.82),
    end: Color.fromRGBO(30, 41, 59, 0.82),
    border: Color.fromRGBO(148, 163, 184, 0.25),
    textColor: Color.fromRGBO(203, 213, 225, 0.95),
  ),
};

/// 视频封面左上角品质评分胶囊徽章
///
/// - 展示品级 emoji + 名称 + 综合参考分（样本较少时隐藏分数）
/// - 点击或长按弹出三层评分拆解明细弹窗
class QualityBadge extends StatelessWidget {
  final QualityEvaluationResult result;

  /// 是否使用更紧凑的尺寸（用于横向小封面卡片）
  final bool compact;

  const QualityBadge({
    super.key,
    required this.result,
    this.compact = false,
  });

  /// 便捷构造：从已有评估结果创建徽章，统一应用「仅精选」可见范围过滤
  static Widget? fromResult(
    QualityEvaluationResult? evaluated, {
    bool compact = false,
  }) {
    if (evaluated == null) return null;
    if (!Pref.qualityBadgeFullMode &&
        !isCuratedQualityClass(evaluated.quadrant.className)) {
      return null;
    }
    return QualityBadge(result: evaluated, compact: compact);
  }

  /// 便捷构造：若输入数据不完整、评估返回 null 或被「仅精选」过滤，直接返回 null
  static Widget? fromData(
    QualityVideoData data, {
    bool compact = false,
  }) {
    return fromResult(evaluateVideoQuality(data), compact: compact);
  }

  /// 强制 BMP 符号类 emoji（如 ⭐ U+2B50、⚡ U+26A1）带上变体选择符 U+FE0F，
  /// 确保全平台（Android / iOS / macOS / Windows）统一使用各系统原生的全尺寸彩色 Emoji。
  static String _normalizeEmojiForDisplay(String emoji) {
    if (emoji.isEmpty || emoji.contains('\uFE0F')) return emoji;
    if (emoji.runes.length == 1) {
      final cp = emoji.runes.first;
      if (cp >= 0x2600 && cp <= 0x2BFF) {
        return '$emoji\uFE0F';
      }
    }
    return emoji;
  }

  static String? get _nativeEmojiFontFamily {
    if (Platform.isWindows) return 'Segoe UI Emoji';
    if (Platform.isIOS || Platform.isMacOS) return 'Apple Color Emoji';
    return null;
  }

  /// 通用带前置 emoji 标签渲染（供品质胶囊、明细弹窗、搜索品质筛选药丸栏统一复用）
  static Widget buildLabelText(
    String fullLabel, {
    required TextStyle baseStyle,
    String? suffix,
    int? maxLines,
    TextOverflow? overflow,
  }) {
    final spaceIdx = fullLabel.indexOf(' ');
    if (spaceIdx <= 0) {
      return Text(
        suffix != null ? '$fullLabel$suffix' : fullLabel,
        maxLines: maxLines,
        overflow: overflow,
        style: baseStyle,
      );
    }
    final emoji = fullLabel.substring(0, spaceIdx);
    final rest = fullLabel.substring(spaceIdx);
    final baseFontSize = baseStyle.fontSize ?? 14.0;
    final nativeEmojiFont = _nativeEmojiFontFamily;
    return Text.rich(
      TextSpan(
        style: baseStyle,
        children: [
          TextSpan(
            text: _normalizeEmojiForDisplay(emoji),
            style: baseStyle.copyWith(
              fontFamily: nativeEmojiFont,
              fontFamilyFallback:
                  nativeEmojiFont != null ? [nativeEmojiFont] : null,
              fontSize: baseFontSize + (Platform.isWindows ? 1.0 : 0.0),
            ),
          ),
          TextSpan(text: suffix != null ? '$rest$suffix' : rest),
        ],
      ),
      maxLines: maxLines,
      overflow: overflow,
    );
  }

  static Widget _buildTagText(
    QualityQuadrant quadrant, {
    required TextStyle baseStyle,
    int? maxLines,
    TextOverflow? overflow,
  }) {
    return buildLabelText(
      quadrant.tag,
      baseStyle: baseStyle,
      maxLines: maxLines,
      overflow: overflow,
    );
  }

  /// 复用封面同款彩色渐变胶囊样式（供「评分体系」说明页等场景展示品级徽章）
  static Widget buildPill(
    String className,
    String label, {
    double fontSize = 10.5,
  }) {
    final palette = _palettes[className] ?? _palettes['q-routine']!;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6.5, vertical: 2.5),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [palette.start, palette.end],
        ),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: palette.border, width: 0.75),
        boxShadow: const [
          BoxShadow(
            color: Color.fromRGBO(0, 0, 0, 0.28),
            blurRadius: 6,
            offset: Offset(0, 1.5),
          ),
        ],
      ),
      child: buildLabelText(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        baseStyle: TextStyle(
          color: palette.textColor,
          fontSize: fontSize,
          fontWeight: FontWeight.w700,
          height: 1.15,
          letterSpacing: 0.15,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final quadrant = result.quadrant;
    final palette =
        _palettes[quadrant.className] ?? _palettes['q-routine']!;
    final showScore = result.showScore && Pref.qualityBadgeShowScore;
    final fontSize = compact ? 9.5 : 10.5;
    final scoreFontSize = compact ? 9.0 : 10.0;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _showDetailDialog(context),
      onLongPress: () => _showDetailDialog(context),
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: compact ? 5 : 6.5,
          vertical: compact ? 2 : 2.5,
        ),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [palette.start, palette.end],
          ),
          borderRadius: BorderRadius.circular(9),
          border: Border.all(color: palette.border, width: 0.75),
          boxShadow: const [
            BoxShadow(
              color: Color.fromRGBO(0, 0, 0, 0.28),
              blurRadius: 6,
              offset: Offset(0, 1.5),
            ),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: _buildTagText(
                quadrant,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                baseStyle: TextStyle(
                  color: palette.textColor,
                  fontSize: fontSize,
                  fontWeight: FontWeight.w700,
                  height: 1.15,
                  letterSpacing: 0.15,
                ),
              ),
            ),
            if (showScore) ...[
              const SizedBox(width: 3),
              Text(
                '· ${result.scoreDetail.score}',
                maxLines: 1,
                style: TextStyle(
                  color: palette.textColor.withValues(alpha: 0.92),
                  fontSize: scoreFontSize,
                  fontWeight: FontWeight.w600,
                  height: 1.15,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  static String _formatNum(int num) {
    if (num >= 100000000) {
      return '${(num / 100000000).toStringAsFixed(1)}亿';
    }
    if (num >= 10000) {
      return '${(num / 10000).toStringAsFixed(1)}万';
    }
    return num.toString();
  }

  static String _formatDate(int pubdate) {
    final dt = DateTime.fromMillisecondsSinceEpoch(pubdate * 1000);
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '${dt.year}-$m-$d';
  }

  void _showDetailDialog(BuildContext context) {
    final colorScheme = ColorScheme.of(context);
    final quadrant = result.quadrant;
    final metrics = result.metrics;
    final detail = result.scoreDetail;
    final data = result.data;
    final trackWeights = formatTrackWeights(quadrant.className);

    final bonusSummary = detail.bonusTotal != 0
        ? (detail.bonusTotal > 0
            ? ' + 词条 ${detail.bonusTotal}'
            : ' - 词条 ${detail.bonusTotal.abs()}')
        : '';

    showDialog<void>(
      context: context,
      builder: (dialogCtx) {
        return AlertDialog(
          titlePadding: const EdgeInsets.fromLTRB(20, 18, 20, 8),
          contentPadding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
          title: Row(
            children: [
              Expanded(
                child: _buildTagText(
                  quadrant,
                  baseStyle: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (result.showScore)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: colorScheme.primaryContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    '${detail.score} 分',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: colorScheme.onPrimaryContainer,
                    ),
                  ),
                ),
            ],
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  quadrant.desc,
                  style: TextStyle(
                    fontSize: 13,
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 10),
                if (result.showScore) ...[
                  Text(
                    '综合参考分：${detail.score}（底分 ${detail.base} + 表现 ${detail.floatScore}$bonusSummary）',
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '赛道权重：$trackWeights',
                    style: TextStyle(
                      fontSize: 12,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                  if (detail.bonuses.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: detail.bonuses.map((b) {
                        final isPos = b.delta >= 0;
                        return Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2.5,
                          ),
                          decoration: BoxDecoration(
                            color: isPos
                                ? colorScheme.secondaryContainer
                                : colorScheme.errorContainer,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            '${b.label} ${isPos ? '+${b.delta}' : '${b.delta}'}',
                            style: TextStyle(
                              fontSize: 11,
                              color: isPos
                                  ? colorScheme.onSecondaryContainer
                                  : colorScheme.onErrorContainer,
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                  ],
                  const Divider(height: 18),
                ],
                if (data.typename != null && data.typename!.isNotEmpty)
                  _infoLine('📂 分区', data.typename!),
                _infoLine('▶️ 播放量', _formatNum(metrics.play)),
                _infoLine(
                  '👍 赞播比',
                  '${(metrics.likeRatio * 100).toStringAsFixed(1)}%（${_formatNum(metrics.like)}）',
                ),
                _infoLine(
                  '⭐ 藏播比',
                  '${(metrics.favRatio * 100).toStringAsFixed(1)}%（${_formatNum(metrics.favorites)}）',
                ),
                _infoLine(
                  '💬 弹幕数',
                  metrics.durationMinutes > 0
                      ? '${_formatNum(metrics.danmaku)}（${metrics.danmakuDensity.toStringAsFixed(1)} 条/分）'
                      : _formatNum(metrics.danmaku),
                ),
                _infoLine(
                  '📝 评论数',
                  '${_formatNum(metrics.review)}（评播比 ${(metrics.reviewRatio * 100).toStringAsFixed(2)}%）',
                ),
                if (data.duration != null && data.duration! > 0)
                  _infoLine(
                    '⏱️ 视频时长',
                    DurationUtils.formatDuration(data.duration!),
                  ),
                if (metrics.pubdate > 0)
                  _infoLine('📅 发布时间', _formatDate(metrics.pubdate)),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogCtx).pop(),
              child: const Text('关闭'),
            ),
          ],
        );
      },
    );
  }

  Widget _infoLine(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '$label：',
            style: const TextStyle(fontSize: 12.5),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
