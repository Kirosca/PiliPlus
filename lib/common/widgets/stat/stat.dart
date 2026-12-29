import 'package:PiliPlus/models/common/stat_type.dart';
import 'package:PiliPlus/utils/num_utils.dart';
import 'package:material_ui/material_ui.dart';

/// 按当前字体的真实 [LineMetrics] 自动计算垂直偏移，使数字/短文本的视觉中心
/// 与其布局盒中心对齐，从而在 [Row] 中跨平台、跨字体、跨缩放自适应居中对齐图标。
class OpticallyCenteredText extends StatelessWidget {
  final String data;
  final TextStyle? style;
  final int? maxLines;

  const OpticallyCenteredText(
    this.data, {
    super.key,
    this.style,
    this.maxLines,
  });

  static const double _opticalCenterRatio = 0.32;
  static final Map<Object, double> _offsetCache = {};

  static double _resolveVerticalOffset({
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
    if (cached != null) return cached;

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
    return dy;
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
    final dy = _resolveVerticalOffset(
      context: context,
      style: style,
      hasNonAscii: hasNonAscii,
    );
    if (dy.abs() < 0.05) return textWidget;
    return Transform.translate(
      offset: Offset(0, dy),
      child: textWidget,
    );
  }
}

class StatWidget extends StatelessWidget {
  final StatType type;
  final dynamic value;
  final Color? color;
  final double iconSize;
  final Offset iconOffset;
  final Offset textOffset;

  const StatWidget({
    super.key,
    required this.type,
    required this.value,
    this.color,
    this.iconSize = 13,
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
      iconWidget = Transform.translate(offset: iconOffset, child: iconWidget);
    }
    Widget textWidget = OpticallyCenteredText(
      NumUtils.numFormat(value),
      style: TextStyle(fontSize: 12, color: color),
    );
    if (textOffset != Offset.zero) {
      textWidget = Transform.translate(offset: textOffset, child: textWidget);
    }
    return Row(
      spacing: 2,
      mainAxisSize: MainAxisSize.min,
      children: [
        iconWidget,
        textWidget,
      ],
    );
  }
}
