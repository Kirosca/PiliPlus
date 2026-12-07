import 'dart:convert';

/// 外部评分规则支持的 Schema 版本
const int qualityScoringSupportedSchemaVersion = 1;

/// 徽章配色配置（纯数据，不依赖 Flutter UI）
class BiliQualityBadgeStyleConfig {
  final List<num> start;
  final List<num> end;
  final List<num> border;
  final List<num> textColor;
  final bool showScore;

  const BiliQualityBadgeStyleConfig({
    required this.start,
    required this.end,
    required this.border,
    required this.textColor,
    required this.showScore,
  });

  static BiliQualityBadgeStyleConfig? tryParse(Object? raw) {
    if (raw is! Map) return null;
    List<num>? parseRgba(Object? v) {
      if (v is! List || v.length < 4) return null;
      final out = <num>[];
      for (int i = 0; i < 4; i++) {
        final item = v[i];
        if (item is! num) return null;
        out.add(item);
      }
      return out;
    }

    final start = parseRgba(raw['start']);
    final end = parseRgba(raw['end']);
    final border = parseRgba(raw['border']);
    final textColor = parseRgba(raw['textColor']) ?? const [255, 255, 255, 1.0];
    if (start == null || end == null || border == null) return null;
    return BiliQualityBadgeStyleConfig(
      start: start,
      end: end,
      border: border,
      textColor: textColor,
      showScore: raw['showScore'] != false,
    );
  }
}

/// 象限分类规则条目
class BiliQualityQuadrantRule {
  final String className;
  final String tag;
  final String desc;
  final bool isDefault;
  final Map<String, dynamic>? when;

  const BiliQualityQuadrantRule({
    required this.className,
    required this.tag,
    required this.desc,
    this.isDefault = false,
    this.when,
  });

  static BiliQualityQuadrantRule? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final className = raw['className']?.toString() ?? '';
    final tag = raw['tag']?.toString() ?? '';
    final desc = raw['desc']?.toString() ?? '';
    if (className.isEmpty || tag.isEmpty) return null;
    final isDefault = raw['default'] == true;
    final when = raw['when'] is Map
        ? Map<String, dynamic>.from(raw['when'] as Map)
        : null;
    if (!isDefault && when == null) return null;
    return BiliQualityQuadrantRule(
      className: className,
      tag: tag,
      desc: desc,
      isDefault: isDefault,
      when: when,
    );
  }
}

/// 单条加减分规则
class BiliQualityBonusBranch {
  final String label;
  final int delta;
  final Map<String, dynamic> when;

  const BiliQualityBonusBranch({
    required this.label,
    required this.delta,
    required this.when,
  });

  static BiliQualityBonusBranch? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final label = raw['label']?.toString() ?? '';
    final delta = (raw['delta'] is num) ? (raw['delta'] as num).round() : null;
    final when = raw['when'] is Map
        ? Map<String, dynamic>.from(raw['when'] as Map)
        : null;
    if (label.isEmpty || delta == null || when == null) return null;
    return BiliQualityBonusBranch(label: label, delta: delta, when: when);
  }
}

/// 加减分规则组（支持独立项与互斥 firstMatch 组）
class BiliQualityBonusRuleItem {
  final BiliQualityBonusBranch? single;
  final List<BiliQualityBonusBranch>? firstMatch;

  const BiliQualityBonusRuleItem.single(this.single) : firstMatch = null;
  const BiliQualityBonusRuleItem.firstMatch(this.firstMatch) : single = null;

  static BiliQualityBonusRuleItem? tryParse(Object? raw) {
    if (raw is! Map) return null;
    if (raw['firstMatch'] is List) {
      final branches = <BiliQualityBonusBranch>[];
      for (final item in (raw['firstMatch'] as List)) {
        final parsed = BiliQualityBonusBranch.tryParse(item);
        if (parsed != null) branches.add(parsed);
      }
      if (branches.isEmpty) return null;
      return BiliQualityBonusRuleItem.firstMatch(branches);
    }
    final single = BiliQualityBonusBranch.tryParse(raw);
    if (single == null) return null;
    return BiliQualityBonusRuleItem.single(single);
  }
}

/// 外部评分规则完整配置对象
class BiliQualityRulesConfig {
  final int schemaVersion;
  final String rulesVersion;
  final String updatedAt;
  final RegExp hardcoreBoostZoneRe;
  final RegExp entertainmentZoneRe;
  final RegExp tutorialIntentRe;
  final RegExp seriesIntentRe;
  final Map<String, dynamic> metrics;
  final Map<String, dynamic> scoring;
  final List<BiliQualityBonusRuleItem> bonuses;
  final Map<String, dynamic> quadrantParams;
  final List<BiliQualityQuadrantRule> quadrantRules;
  final Map<String, BiliQualityBadgeStyleConfig> badgeStyles;

  const BiliQualityRulesConfig({
    required this.schemaVersion,
    required this.rulesVersion,
    required this.updatedAt,
    required this.hardcoreBoostZoneRe,
    required this.entertainmentZoneRe,
    required this.tutorialIntentRe,
    required this.seriesIntentRe,
    required this.metrics,
    required this.scoring,
    required this.bonuses,
    required this.quadrantParams,
    required this.quadrantRules,
    required this.badgeStyles,
  });

  static RegExp _compileRegex(
    Object? pattern,
    RegExp fallback, {
    bool caseSensitive = true,
  }) {
    if (pattern is! String || pattern.isEmpty) return fallback;
    try {
      return RegExp(pattern, caseSensitive: caseSensitive);
    } catch (_) {
      return fallback;
    }
  }

  static BiliQualityRulesConfig? tryParseJson(
    String rawJson, {
    required RegExp fallbackHardcoreRe,
    required RegExp fallbackEntRe,
    required RegExp fallbackTutorialRe,
    required RegExp fallbackSeriesRe,
  }) {
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is! Map) return null;
      return tryParseMap(
        Map<String, dynamic>.from(decoded),
        fallbackHardcoreRe: fallbackHardcoreRe,
        fallbackEntRe: fallbackEntRe,
        fallbackTutorialRe: fallbackTutorialRe,
        fallbackSeriesRe: fallbackSeriesRe,
      );
    } catch (_) {
      return null;
    }
  }

  static BiliQualityRulesConfig? tryParseMap(
    Map<String, dynamic> raw, {
    required RegExp fallbackHardcoreRe,
    required RegExp fallbackEntRe,
    required RegExp fallbackTutorialRe,
    required RegExp fallbackSeriesRe,
  }) {
    final schemaVersion = raw['schemaVersion'];
    if (schemaVersion != qualityScoringSupportedSchemaVersion) return null;
    if (raw['scoring'] is! Map || raw['quadrantRules'] is! List) return null;

    final qRules = <BiliQualityQuadrantRule>[];
    for (final item in (raw['quadrantRules'] as List)) {
      final parsed = BiliQualityQuadrantRule.tryParse(item);
      if (parsed != null) qRules.add(parsed);
    }
    if (qRules.isEmpty) return null;

    final bonusItems = <BiliQualityBonusRuleItem>[];
    if (raw['bonuses'] is List) {
      for (final item in (raw['bonuses'] as List)) {
        final parsed = BiliQualityBonusRuleItem.tryParse(item);
        if (parsed != null) bonusItems.add(parsed);
      }
    }

    final badgeStyles = <String, BiliQualityBadgeStyleConfig>{};
    if (raw['badgeStyles'] is Map) {
      (raw['badgeStyles'] as Map).forEach((k, v) {
        final style = BiliQualityBadgeStyleConfig.tryParse(v);
        if (style != null) badgeStyles[k.toString()] = style;
      });
    }

    final zones = raw['zones'] is Map
        ? Map<String, dynamic>.from(raw['zones'] as Map)
        : const <String, dynamic>{};

    return BiliQualityRulesConfig(
      schemaVersion: schemaVersion as int,
      rulesVersion: raw['rulesVersion']?.toString() ?? 'unknown',
      updatedAt: raw['updatedAt']?.toString() ?? '',
      hardcoreBoostZoneRe: _compileRegex(
        zones['hardcoreBoost'],
        fallbackHardcoreRe,
      ),
      entertainmentZoneRe: _compileRegex(
        zones['entertainment'],
        fallbackEntRe,
        caseSensitive: false,
      ),
      tutorialIntentRe: _compileRegex(
        zones['tutorialIntent'],
        fallbackTutorialRe,
      ),
      seriesIntentRe: _compileRegex(
        zones['seriesIntent'],
        fallbackSeriesRe,
      ),
      metrics: raw['metrics'] is Map
          ? Map<String, dynamic>.from(raw['metrics'] as Map)
          : const <String, dynamic>{},
      scoring: Map<String, dynamic>.from(raw['scoring'] as Map),
      bonuses: bonusItems,
      quadrantParams: raw['quadrantParams'] is Map
          ? Map<String, dynamic>.from(raw['quadrantParams'] as Map)
          : const <String, dynamic>{},
      quadrantRules: qRules,
      badgeStyles: badgeStyles,
    );
  }
}

Object? _resolveRuleValue(Object? val, Map<String, Object?> ctx) {
  if (val is Map) {
    final ref = val['ref'];
    if (ref is String) return ctx[ref];
    final mul = val['mul'];
    if (mul is List && mul.length == 2) {
      final aRaw = mul[0] is String ? ctx[mul[0]] : mul[0];
      final bRaw = mul[1] is String ? ctx[mul[1]] : mul[1];
      final a = aRaw is num ? aRaw.toDouble() : 0.0;
      final b = bRaw is num ? bRaw.toDouble() : 0.0;
      return a * b;
    }
  }
  return val;
}

/// 声明式规则条件求值器（与 JS `evaluateRuleExpr` 1:1 对齐）
bool evaluateQualityRuleExpr(
  Map<String, dynamic>? expr,
  Map<String, Object?> ctx,
) {
  if (expr == null) return false;
  final allList = expr['all'];
  if (allList is List) {
    for (final item in allList) {
      if (item is! Map ||
          !evaluateQualityRuleExpr(Map<String, dynamic>.from(item), ctx)) {
        return false;
      }
    }
    return true;
  }
  final anyList = expr['any'];
  if (anyList is List) {
    for (final item in anyList) {
      if (item is Map &&
          evaluateQualityRuleExpr(Map<String, dynamic>.from(item), ctx)) {
        return true;
      }
    }
    return false;
  }
  final notExpr = expr['not'];
  if (notExpr is Map) {
    return !evaluateQualityRuleExpr(Map<String, dynamic>.from(notExpr), ctx);
  }
  final metric = expr['metric']?.toString();
  final op = expr['op']?.toString();
  if (metric == null || op == null) return false;
  final left = ctx[metric];
  final right = _resolveRuleValue(expr['value'], ctx);
  switch (op) {
    case '>=':
      return (left is num && right is num) && left.toDouble() >= right.toDouble();
    case '>':
      return (left is num && right is num) && left.toDouble() > right.toDouble();
    case '<=':
      return (left is num && right is num) && left.toDouble() <= right.toDouble();
    case '<':
      return (left is num && right is num) && left.toDouble() < right.toDouble();
    case '==':
      if (left is num && right is num) return left.toDouble() == right.toDouble();
      return left == right;
    case '!=':
      if (left is num && right is num) return left.toDouble() != right.toDouble();
      return left != right;
    default:
      return false;
  }
}
