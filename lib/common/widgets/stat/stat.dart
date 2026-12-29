import 'package:PiliPlus/models/common/stat_type.dart';
import 'package:PiliPlus/utils/num_utils.dart';
import 'package:material_ui/material_ui.dart';

/// 按当前字体的真实 [LineMetrics] 自动计算垂直偏移，使数字/短文本的视觉中心
/// 与其布局盒中心对齐，从而在 [Row] 中跨平台、跨字体、跨缩放自适应居中对齐图标。
/// 可通过 [offset] 叠加微调，内部会自动随系统字体缩放自适应。
class OpticallyCenteredText extends StatelessWidget {
  final String data;
  final TextStyle? style;
  final int? maxLines;

  /// 基准字号下的视觉微调：Offset(左右, 上下)，负值=左/上，正值=右/下；
  /// 内部叠加在字体自动居中结果之上，并随系统字体缩放自动按比例缩放。
  final Offset offset;

  const OpticallyCenteredText(
    this.data, {
    super.key,
    this.style,
    this.maxLines,
    this.offset = Offset.zero,
  });

  static const double _opticalCenterRatio = 0.32;
  static final Map<Object, double> _offsetCache = {};

  static ({double autoDy, double textScale}) _resolveMetrics({
    required BuildContext context,
    required TextStyle? style,
    required bool hasNonAscii,
  }) {
    final defaultTextStyle = DefaultTextStyle.of(context);
    final defaultStyle = defaultTextStyle.style;
    final effectiveStyle = style == null
        ? defaultStyle
        : defaultStyle.merge(style);
    final textScaler = MediaQuery.textScalerOf(context);
    final locale = Localizations.maybeLocaleOf(context);
    final textHeightBehavior =
        defaultTextStyle.textHeightBehavior ??
        DefaultTextHeightBehavior.maybeOf(context);
    final fontSize = effectiveStyle.fontSize ?? 14.0;
    final scaledFontSize = textScaler.scale(fontSize);
    final textScale = fontSize > 0 ? scaledFontSize / fontSize : 1.0;

    final cacheKey = (
      _opticalCenterRatio,
      effectiveStyle.fontFamily,
      effectiveStyle.fontFamilyFallback?.join(','),
      effectiveStyle.fontWeight,
      effectiveStyle.fontSize,
      effectiveStyle.height,
      effectiveStyle.leadingDistribution,
      scaledFontSize,
      locale,
      textHeightBehavior,
      hasNonAscii,
    );
    final cached = _offsetCache[cacheKey];
    if (cached != null) {
      return (autoDy: cached, textScale: textScale);
    }

    final painter = TextPainter(
      text: TextSpan(
        text: hasNonAscii ? '0万' : '0',
        style: effectiveStyle,
      ),
      textDirection: Directionality.of(context),
      textScaler: textScaler,
      locale: locale,
      textHeightBehavior: textHeightBehavior,
      maxLines: 1,
    )..layout();
    final metrics = painter.computeLineMetrics();
    painter.dispose();

    double dy = 0.0;
    if (metrics.isNotEmpty) {
      final line = metrics.first;
      // 使用 line.ascent（真实顶边到基线距离），避免 line.baseline 受 line.height 取整误差干扰；
      // 数字视觉中点约位于基线上方 _opticalCenterRatio * fontSize 处
      final visualCenter = line.ascent - _opticalCenterRatio * scaledFontSize;
      final boxCenter = line.height / 2;
      dy = (boxCenter - visualCenter).clamp(
        -scaledFontSize * 0.25,
        scaledFontSize * 0.25,
      );
    }

    if (_offsetCache.length >= 64) {
      _offsetCache.clear();
    }
    _offsetCache[cacheKey] = dy;
    return (autoDy: dy, textScale: textScale);
  }

  @override
  Widget build(BuildContext context) {
    final textWidget = Text(
      data,
      maxLines: maxLines,
      style: style,
    );
    if (data.isEmpty) return textWidget;
    final hasNonAscii = data.codeUnits.any((c) => c > 0x7F);
    final metrics = _resolveMetrics(
      context: context,
      style: style,
      hasNonAscii: hasNonAscii,
    );
    final dx = offset.dx * metrics.textScale;
    final dy = metrics.autoDy + offset.dy * metrics.textScale;
    if (dx.abs() < 0.05 && dy.abs() < 0.05) return textWidget;
    return Transform.translate(
      offset: Offset(dx, dy),
      child: textWidget,
    );
  }
}

class StatWidget extends StatelessWidget {
  final StatType type;
  final dynamic value;
  final Color? color;
  final double iconSize;

  /// 图标在默认尺寸(13)下的微调：Offset(左右, 上下)，内部按 [iconSize] 自动缩放
  final Offset iconOffset;

  /// 数字在默认字号下的微调：Offset(左右, 上下)，内部随系统字体缩放自动适配
  final Offset textOffset;

  static const double _defaultIconSize = 13;

  const StatWidget({
    super.key,
    required this.type,
    required this.value,
    this.color,
    this.iconSize = _defaultIconSize,
    this.iconOffset = Offset.zero,
    this.textOffset = Offset.zero,
  });

  @override
  Widget build(BuildContext context) {
    Color color =
        this.color ??
        Theme.of(context).colorScheme.outline.withValues(alpha: 0.8);
    Widget iconWidget = Icon(
      type.iconData,
      semanticLabel: type.label,
      size: iconSize,
      color: color,
    );
    if (iconOffset != Offset.zero) {
      final iconScale = iconSize / _defaultIconSize;
      iconWidget = Transform.translate(
        offset: iconOffset * iconScale,
        child: iconWidget,
      );
    }
    return Row(
      spacing: 2,
      mainAxisSize: MainAxisSize.min,
      children: [
        iconWidget,
        OpticallyCenteredText(
          NumUtils.numFormat(value),
          style: TextStyle(fontSize: 12, color: color),
          offset: textOffset,
        ),
      ],
    );
  }
}
