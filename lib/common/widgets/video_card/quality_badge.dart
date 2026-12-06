import 'package:PiliPlus/bili_feed/core/bili_quality_scoring.dart';
import 'package:material_ui/material_ui.dart';

class _QualityBadgeStyle {
  final List<Color> gradient;
  final Color borderColor;
  final Color textColor;

  const _QualityBadgeStyle({
    required this.gradient,
    required this.borderColor,
    this.textColor = Colors.white,
  });
}

/// 12 类品级配色表（1:1 对齐 bilibili-quality-scoring.js 胶囊样式）
const Map<String, _QualityBadgeStyle> _badgeStyles = {
  'q-hall-of-fame': _QualityBadgeStyle(
    gradient: [Color(0xF2FFAA00), Color(0xF2FF6600)],
    borderColor: Color(0xB3FFEBB4),
  ),
  'q-viral-short': _QualityBadgeStyle(
    gradient: [Color(0xF206B6D4), Color(0xF210B981)],
    borderColor: Color(0xB3A5F3FC),
  ),
  'q-hardcore': _QualityBadgeStyle(
    gradient: [Color(0xEBF59E0B), Color(0xEBD97706)],
    borderColor: Color(0x80FFD700),
  ),
  'q-high-reputation': _QualityBadgeStyle(
    gradient: [Color(0xEB00AEEC), Color(0xEB0078D7)],
    borderColor: Color(0x80B4E6FF),
  ),
  'q-hidden-gem': _QualityBadgeStyle(
    gradient: [Color(0xEB9333EA), Color(0xEB6366F1)],
    borderColor: Color(0x80DCB4FF),
  ),
  'q-balanced-masterpiece': _QualityBadgeStyle(
    gradient: [Color(0xF2475569), Color(0xFA1E293B)],
    borderColor: Color(0xBFE2E8F0),
  ),
  'q-opinion-storm': _QualityBadgeStyle(
    gradient: [Color(0xF2EC4899), Color(0xF2A855F7)],
    borderColor: Color(0xB3FBCFE8),
  ),
  'q-heated-debate': _QualityBadgeStyle(
    gradient: [Color(0xF22563EB), Color(0xF24F46E5)],
    borderColor: Color(0xB3BFDBFE),
  ),
  'q-danmaku-carnival': _QualityBadgeStyle(
    gradient: [Color(0xEBFF4466), Color(0xEBFF7828)],
    borderColor: Color(0x80FFC8D2),
  ),
  'q-warning': _QualityBadgeStyle(
    gradient: [Color(0xEBDC2626), Color(0xEB991B1B)],
    borderColor: Color(0x80FECACA),
  ),
  'q-routine': _QualityBadgeStyle(
    gradient: [Color(0xE0106E4B), Color(0xEB0A4632)],
    borderColor: Color(0x594ADE80),
  ),
  'q-low-sample': _QualityBadgeStyle(
    gradient: [Color(0xD11E293B), Color(0xD11E293B)],
    borderColor: Color(0x4094A3B8),
    textColor: Color(0xF294A3B8),
  ),
};

const _defaultBadgeStyle = _QualityBadgeStyle(
  gradient: [Color(0xE0106E4B), Color(0xEB0A4632)],
  borderColor: Color(0x594ADE80),
);

/// 视频封面左上角品质评分胶囊徽章
///
/// 展示「品级 emoji + 名称 + 综合参考分」，点击或长按弹出完整评分明细。
class QualityBadge extends StatelessWidget {
  final QualityEvaluationResult result;

  const QualityBadge({
    super.key,
    required this.result,
  });

  /// 便捷构造：仅当数据完整且评分成功时返回徽章，否则返回 `null`
  static Widget? fromVideoData(QualityVideoData data) {
    final res = evaluateVideoQuality(data);
    if (res == null) return null;
    return QualityBadge(result: res);
  }

  static String _formatCount(int value) {
    if (value >= 100000000) {
      return '${(value / 100000000).toStringAsFixed(1)}亿';
    }
    if (value >= 10000) {
      return '${(value / 10000).toStringAsFixed(1)}万';
    }
    return value.toString();
  }

  static String _formatPubDate(int pubdate) {
    if (pubdate <= 0) return '';
    final dt = DateTime.fromMillisecondsSinceEpoch(pubdate * 1000);
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '${dt.year}-$m-$d';
  }

  void _showDetailDialog(BuildContext context) {
    final quadrant = result.quadrant;
    final metrics = result.metrics;
    final detail = result.scoreDetail;
    final colorScheme = Theme.of(context).colorScheme;
    final trackWeights = formatTrackWeights(quadrant.className);

    final bonusSummary = detail.bonusTotal != 0
        ? (detail.bonusTotal > 0
            ? ' + 词条 ${detail.bonusTotal}'
            : ' - 词条 ${detail.bonusTotal.abs()}')
        : '';

    showDialog(
      context: context,
      builder: (dialogCtx) {
        return AlertDialog(
          titlePadding: const EdgeInsets.fromLTRB(20, 18, 20, 8),
          contentPadding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
          title: Row(
            children: [
              Expanded(
                child: Text(
                  quadrant.tag,
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (result.showScore)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: colorScheme.primaryContainer,
                    borderRadius: BorderRadius.circular(10),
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
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  quadrant.desc,
                  style: TextStyle(
                    fontSize: 13,
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
                const Divider(height: 18),
                if (result.showScore) ...[
                  Text(
                    '综合参考分：${detail.score}（底分 ${detail.base} + 表现 ${detail.floatScore}$bonusSummary）',
                    style: const TextStyle(
                      fontSize: 13,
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
                ],
                if (detail.bonuses.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: detail.bonuses.map((b) {
                      final isPos = b.delta >= 0;
                      final bg = isPos
                          ? Colors.green.withValues(alpha: 0.14)
                          : colorScheme.errorContainer;
                      final fg = isPos
                          ? Colors.green.shade700
                          : colorScheme.onErrorContainer;
                      final sign = isPos ? '+${b.delta}' : '${b.delta}';
                      return Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: bg,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          '${b.label} $sign',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: fg,
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ],
                const Divider(height: 18),
                if (result.data.typename?.isNotEmpty == true)
                  _metricRow('分区', result.data.typename!),
                _metricRow('播放量', _formatCount(metrics.play)),
                _metricRow(
                  '赞播比',
                  '${(metrics.likeRatio * 100).toStringAsFixed(1)}%（${_formatCount(metrics.like)}）',
                ),
                _metricRow(
                  '藏播比',
                  '${(metrics.favRatio * 100).toStringAsFixed(1)}%（${_formatCount(metrics.favorites)}）',
                ),
                _metricRow(
                  '藏赞比',
                  '${(metrics.favLikeRatio * 100).toStringAsFixed(1)}%',
                ),
                _metricRow(
                  '评播比',
                  '${(metrics.reviewRatio * 100).toStringAsFixed(2)}%（${_formatCount(metrics.review)}）',
                ),
                if (metrics.danmaku > 0)
                  _metricRow(
                    '弹幕数',
                    metrics.durationMinutes > 0
                        ? '${_formatCount(metrics.danmaku)}（${metrics.danmakuDensity.toStringAsFixed(1)} 条/分）'
                        : _formatCount(metrics.danmaku),
                  ),
                if (metrics.pubdate > 0)
                  _metricRow('发布时间', _formatPubDate(metrics.pubdate)),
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

  Widget _metricRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 64,
            child: Text(
              label,
              style: const TextStyle(fontSize: 12, color: Colors.grey),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(fontSize: 12.5),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final style =
        _badgeStyles[result.quadrant.className] ?? _defaultBadgeStyle;
    final text = result.showScore
        ? '${result.quadrant.tag} · ${result.scoreDetail.score}'
        : result.quadrant.tag;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _showDetailDialog(context),
      onLongPress: () => _showDetailDialog(context),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: style.gradient,
          ),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: style.borderColor, width: 0.7),
          boxShadow: const [
            BoxShadow(
              color: Color(0x47000000),
              blurRadius: 6,
              offset: Offset(0, 1.5),
            ),
          ],
        ),
        child: Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: style.textColor,
            fontSize: 10,
            fontWeight: FontWeight.w700,
            height: 1.2,
            letterSpacing: 0.1,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ),
    );
  }
}
