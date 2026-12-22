import 'package:PiliPlus/bili_feed/core/bili_quality_scoring.dart';

/// 外部规则热更新配置协议版本
const int qualityRulesSchemaVersion = 1;

/// 内置默认规则版本（与油猴脚本 quality-rules.json 同步）
const String builtinQualityRulesVersion = '2026.12.13.1';

/// 比较分段数字版本号（例如 `2026.12.22.1` vs `2026.12.13.1`）
/// 返回正数表示 [a] > [b]，0 表示相等，负数表示 [a] < [b]
int compareQualityRulesVersion(String a, String b) {
  final partsA = a
      .trim()
      .split('.')
      .map((s) => int.tryParse(s) ?? 0)
      .toList(growable: false);
  final partsB = b
      .trim()
      .split('.')
      .map((s) => int.tryParse(s) ?? 0)
      .toList(growable: false);
  final len = partsA.length > partsB.length ? partsA.length : partsB.length;
  for (int i = 0; i < len; i++) {
    final va = i < partsA.length ? partsA[i] : 0;
    final vb = i < partsB.length ? partsB[i] : 0;
    if (va != vb) return va.compareTo(vb);
  }
  return 0;
}

class QualityMetricsRule {
  final double durBaseMinutes;
  final double durFactorMin;
  final double durFactorMax;
  final double playFactorThreshold;
  final double playFactorStep;
  final double playFactorMax;

  const QualityMetricsRule({
    required this.durBaseMinutes,
    required this.durFactorMin,
    required this.durFactorMax,
    required this.playFactorThreshold,
    required this.playFactorStep,
    required this.playFactorMax,
  });

  static const builtin = QualityMetricsRule(
    durBaseMinutes: 5.0,
    durFactorMin: 0.4,
    durFactorMax: 2.0,
    playFactorThreshold: 50000,
    playFactorStep: 0.2,
    playFactorMax: 1.6,
  );
}

class QualityTracksRule {
  final HealthScoreTrack defaultTrack;
  final HealthScoreTrack hardcoreZoneDefault;
  final Map<String, HealthScoreTrack> byClass;

  const QualityTracksRule({
    required this.defaultTrack,
    required this.hardcoreZoneDefault,
    required this.byClass,
  });

  static const builtin = QualityTracksRule(
    defaultTrack: defaultHealthTrack,
    hardcoreZoneDefault: HealthScoreTrack(
      like: 0.45,
      fav: 0.50,
      dm: 0.05,
      review: 0,
      noDurPenalty: false,
    ),
    byClass: healthScoreTracks,
  );
}

class QualityZonesRule {
  final RegExp hardcoreBoost;
  final RegExp entertainment;
  final RegExp tutorialIntent;
  final RegExp seriesIntent;

  const QualityZonesRule({
    required this.hardcoreBoost,
    required this.entertainment,
    required this.tutorialIntent,
    required this.seriesIntent,
  });

  static final builtin = QualityZonesRule(
    hardcoreBoost: hardcoreBoostZoneRe,
    entertainment: entertainmentZoneRe,
    tutorialIntent: tutorialIntentRe,
    seriesIntent: seriesIntentRe,
  );
}

class QualityScoreModelRule {
  final double smoothPlayPrior;
  final double smoothLikePrior;
  final double smoothFavPrior;
  final double likeSatK;
  final double favSatK;
  final double dmSatK;
  final double reviewSatK;
  final int highBaseThreshold;
  final double highBaseGamma;
  final double lowBaseGamma;
  final int maxBonusTotal;

  const QualityScoreModelRule({
    required this.smoothPlayPrior,
    required this.smoothLikePrior,
    required this.smoothFavPrior,
    required this.likeSatK,
    required this.favSatK,
    required this.dmSatK,
    required this.reviewSatK,
    required this.highBaseThreshold,
    required this.highBaseGamma,
    required this.lowBaseGamma,
    required this.maxBonusTotal,
  });

  static const builtin = QualityScoreModelRule(
    smoothPlayPrior: 2000,
    smoothLikePrior: 40,
    smoothFavPrior: 20,
    likeSatK: 0.06,
    favSatK: 0.035,
    dmSatK: 18,
    reviewSatK: 0.006,
    highBaseThreshold: 50,
    highBaseGamma: 1.15,
    lowBaseGamma: 0.90,
    maxBonusTotal: 12,
  );
}

class QualityBonusItemRule {
  final int delta;
  final Map<String, double> params;

  const QualityBonusItemRule({
    required this.delta,
    this.params = const {},
  });

  double numParam(String key, double fallback) => params[key] ?? fallback;
}

class QualityBonusesRule {
  final Map<String, QualityBonusItemRule> items;

  const QualityBonusesRule(this.items);

  QualityBonusItemRule rule(String key) =>
      items[key] ?? builtin.items[key] ?? const QualityBonusItemRule(delta: 0);

  static const builtin = QualityBonusesRule({
    'tripleFull': QualityBonusItemRule(
      delta: 3,
      params: {'minLikeRatio': 0.1, 'minFavRatio': 0.05},
    ),
    'topReputation': QualityBonusItemRule(
      delta: 3,
      params: {'minLikeRatio': 0.15, 'minLike': 1000},
    ),
    'topFavRatio': QualityBonusItemRule(
      delta: 3,
      params: {'minFavRatio': 0.08, 'minFavorites': 300},
    ),
    'treasuredGuide': QualityBonusItemRule(
      delta: 4,
      params: {'minFavLikeRatio': 1.2, 'minFavorites': 500},
    ),
    'highPurity': QualityBonusItemRule(
      delta: 2,
      params: {'minFavLikeRatio': 0.9, 'minFavorites': 300},
    ),
    'phenomenal': QualityBonusItemRule(
      delta: 4,
      params: {
        'minPlay': 3000000,
        'minPlayLikeRatio': 0.05,
        'minPlayFavRatio': 0.025,
      },
    ),
    'millionStable': QualityBonusItemRule(
      delta: 3,
      params: {'minPlay': 1000000, 'minPlayLikeRatio': 0.05},
    ),
    'epicLength': QualityBonusItemRule(
      delta: 3,
      params: {'minDuration': 45, 'minNormLikeRatio': 0.04},
    ),
    'longHardcore': QualityBonusItemRule(
      delta: 2,
      params: {'minDuration': 20, 'minNormLikeRatio': 0.05},
    ),
    'shortPunchy': QualityBonusItemRule(
      delta: 2,
      params: {'maxDuration': 2, 'minLikeRatio': 0.1, 'minFavRatio': 0.04},
    ),
    'seriesCollection': QualityBonusItemRule(
      delta: 1,
      params: {'minDuration': 15, 'minFavLikeRatio': 0.5},
    ),
    'hexagonBalanced': QualityBonusItemRule(
      delta: 2,
      params: {
        'minLikeRatio': 0.05,
        'minFavRatio': 0.025,
        'minDanmakuDensity': 8,
        'minReviewRatio': 0.002,
      },
    ),
    'danmakuBurst': QualityBonusItemRule(
      delta: 2,
      params: {'minDanmakuDensity': 30, 'minDanmaku': 500},
    ),
    'quietEnjoy': QualityBonusItemRule(
      delta: 1,
      params: {
        'minDuration': 3,
        'maxDanmakuDensity': 0.5,
        'minLikeRatio': 0.06,
      },
    ),
    'hotComments': QualityBonusItemRule(
      delta: 3,
      params: {
        'minReview': 2000,
        'minLikeRatio': 0.04,
        'minReviewLikeRatio': 0.02,
        'maxReviewLikeRatio': 0.15,
      },
    ),
    'deepResonance': QualityBonusItemRule(
      delta: 2,
      params: {
        'minReview': 500,
        'minLikeRatio': 0.05,
        'minReviewLikeRatio': 0.02,
        'maxReviewLikeRatio': 0.12,
      },
    ),
    'threeYearClassic': QualityBonusItemRule(
      delta: 4,
      params: {
        'minAgeDays': 1095,
        'minPlayLikeRatio': 0.05,
        'minPlayFavRatio': 0.03,
      },
    ),
    'evergreen': QualityBonusItemRule(
      delta: 2,
      params: {
        'minAgeDays': 365,
        'minPlayLikeRatio': 0.05,
        'minPlayFavRatio': 0.03,
      },
    ),
    'newVideoCooldown': QualityBonusItemRule(
      delta: -3,
      params: {'maxAgeDays': 2, 'minBase': 50},
    ),
    'clickbaitAlert': QualityBonusItemRule(
      delta: -3,
      params: {
        'minPlay': 100000,
        'maxLikeRatio': 0.015,
        'maxFavRatio': 0.008,
      },
    ),
    'controversy': QualityBonusItemRule(
      delta: -2,
      params: {'minReviewLikeRatio': 0.2, 'minReview': 300},
    ),
    'longQuiet': QualityBonusItemRule(
      delta: -1,
      params: {'minDuration': 10, 'maxDanmaku': 10, 'minPlay': 10000},
    ),
    'hardcoreZoneBonus': QualityBonusItemRule(delta: 1),
    'entZoneAdjust': QualityBonusItemRule(delta: -2),
    'routineFlat': QualityBonusItemRule(
      delta: -4,
      params: {'maxLikeRatio': 0.02, 'maxFavRatio': 0.01},
    ),
  });
}

class QualityQuadrantsRule {
  final Map<String, double> values;

  const QualityQuadrantsRule(this.values);

  double get(String key) => values[key] ?? builtin.values[key] ?? 0.0;

  static const builtin = QualityQuadrantsRule({
    'hardcoreZoneMult': 0.85,
    'hardcoreZoneMinFavLike': 0.3,
    'entZoneMult': 1.15,
    'entZoneMinFavLike': 0.55,
    'defaultMinFavLike': 0.4,
    'debateRatioHardcore': 0.18,
    'debateRatioDefault': 0.1,
    'entDmDensityMult': 1.15,
    'danmakuHighDensity': 15,
    'danmakuHighCount': 300,
    'danmakuUltraCount': 3000,
    'danmakuUltraDensity': 8,
    'debateMinReview': 300,
    'debateMinReviewRatio': 0.0035,
    'debateHighReview': 1500,
    'debateHighReviewRatio': 0.002,
    'hardcoreMinDuration': 1.5,
    'hardcoreBranch1MinPlay': 5000,
    'hardcoreBranch1MinNormFav': 0.04,
    'hardcoreBranch1MinFav': 250,
    'hardcoreBranch2MinFav': 2000,
    'hardcoreBranch2MinNormFav': 0.025,
    'hardcoreBranch3MinPlay': 3000,
    'hardcoreBranch3MinFav': 120,
    'hardcoreBranch3MinFavLike': 0.75,
    'hardcoreBranch3MinNormFav': 0.025,
    'lowSampleMaxPlay': 3000,
    'lowSampleGemMinPlay': 1000,
    'lowSampleGemMinLike': 150,
    'lowSampleGemMinFav': 80,
    'lowSampleGemMinNormLike': 0.08,
    'lowSampleGemMinNormFav': 0.045,
    'warningShortMaxDuration': 15,
    'warningShortMaxLikeRatio': 0.012,
    'warningShortMaxFavRatio': 0.005,
    'warningLongMaxLikeRatio': 0.005,
    'warningLongMaxFavRatio': 0.002,
    'hallOfFameMinDuration': 1.5,
    'hallOfFameMinPlay': 20000,
    'hallOfFameMinNormLike': 0.07,
    'hallOfFameMinNormFav': 0.035,
    'hallOfFameMinLike': 1500,
    'hallOfFameMinFav': 800,
    'viralShortMaxDuration': 1.5,
    'viralShortB1MinPlay': 20000,
    'viralShortB1MinLike': 1500,
    'viralShortB1MinLikeRatio': 0.06,
    'viralShortB1MinFavRatio': 0.03,
    'viralShortB2MinPlay': 10000,
    'viralShortB2MinLike': 1000,
    'viralShortB2MinLikeRatio': 0.08,
    'viralShortB3MinLike': 30000,
    'viralShortB3MinLikeRatio': 0.03,
    'viralShortB3MinFavRatio': 0.015,
    'hiddenGemMaxPlay': 20000,
    'hiddenGemMinLike': 200,
    'hiddenGemMinFav': 80,
    'hiddenGemMinNormLike': 0.08,
    'hiddenGemMinNormFav': 0.045,
    'highRepB1MinPlay': 5000,
    'highRepB1MinNormLike': 0.07,
    'highRepB1MinLike': 400,
    'highRepB2MinLike': 5000,
    'highRepB2MinNormLike': 0.045,
    'balancedMinPlay': 10000,
    'balancedMinNormLike': 0.045,
    'balancedMinNormFav': 0.022,
    'balancedMinLike': 600,
    'balancedMinFav': 300,
  });
}

/// 当前全局生效的品质评分规则配置（默认指向内置默认，由热更新器在启动/手动检查时切换）
BiliQualityRulesConfig activeQualityRulesConfig =
    BiliQualityRulesConfig.builtinDefault;

/// 单条外部规则更新日志
class QualityRulesChangelogEntry {
  final String version;
  final String date;
  final List<String> changes;

  const QualityRulesChangelogEntry({
    required this.version,
    required this.date,
    required this.changes,
  });
}

/// 品质评分完整热更新配置对象（不可变，支持字段级校验与兜底回退）
class BiliQualityRulesConfig {
  final int schemaVersion;
  final String rulesVersion;
  final String updatedAt;
  final List<QualityRulesChangelogEntry> changelog;
  final QualityMetricsRule metrics;
  final QualityTracksRule tracks;
  final QualityZonesRule zones;
  final Map<String, ScoreTierBand> tierBands;
  final QualityScoreModelRule scoreModel;
  final QualityBonusesRule bonuses;
  final QualityQuadrantsRule quadrants;

  const BiliQualityRulesConfig({
    required this.schemaVersion,
    required this.rulesVersion,
    required this.updatedAt,
    required this.changelog,
    required this.metrics,
    required this.tracks,
    required this.zones,
    required this.tierBands,
    required this.scoreModel,
    required this.bonuses,
    required this.quadrants,
  });

  static const List<QualityRulesChangelogEntry> builtinChangelog = [
    QualityRulesChangelogEntry(
      version: builtinQualityRulesVersion,
      date: '2026-12-13',
      changes: [
        '初始化规则表',
      ],
    ),
  ];

  static final BiliQualityRulesConfig builtinDefault = BiliQualityRulesConfig(
    schemaVersion: qualityRulesSchemaVersion,
    rulesVersion: builtinQualityRulesVersion,
    updatedAt: '2026-12-13T21:45:00+08:00',
    changelog: builtinChangelog,
    metrics: QualityMetricsRule.builtin,
    tracks: QualityTracksRule.builtin,
    zones: QualityZonesRule.builtin,
    tierBands: scoreTierBands,
    scoreModel: QualityScoreModelRule.builtin,
    bonuses: QualityBonusesRule.builtin,
    quadrants: QualityQuadrantsRule.builtin,
  );

  /// 校验并解析远程 `quality-rules.json`，不满足协议或非法字段自动回退内置默认。
  /// 当 `schemaVersion` 不匹配或 `rulesVersion` 缺失时返回 `null`。
  static BiliQualityRulesConfig? tryParseWithFallback(
    Map<String, dynamic> raw,
  ) {
    final schema = _asInt(raw['schemaVersion']);
    if (schema != qualityRulesSchemaVersion) {
      return null;
    }
    final versionRaw = raw['rulesVersion'];
    if (versionRaw is! String || versionRaw.trim().isEmpty) {
      return null;
    }
    final rulesVersion = versionRaw.trim();
    final updatedAt = raw['updatedAt'] is String
        ? (raw['updatedAt'] as String).trim()
        : builtinDefault.updatedAt;

    return BiliQualityRulesConfig(
      schemaVersion: schema!,
      rulesVersion: rulesVersion,
      updatedAt: updatedAt,
      changelog: _parseChangelog(raw['changelog']),
      metrics: _parseMetrics(_asMap(raw['metrics'])),
      tracks: _parseTracks(_asMap(raw['tracks'])),
      zones: _parseZones(_asMap(raw['zones'])),
      tierBands: _parseTierBands(_asMap(raw['tierBands'])),
      scoreModel: _parseScoreModel(_asMap(raw['scoreModel'])),
      bonuses: _parseBonuses(_asMap(raw['bonuses'])),
      quadrants: _parseQuadrants(_asMap(raw['quadrants'])),
    );
  }

  static List<QualityRulesChangelogEntry> _parseChangelog(Object? raw) {
    if (raw is! List) return builtinChangelog;
    final parsed = <QualityRulesChangelogEntry>[];
    for (final item in raw) {
      final map = _asMap(item);
      if (map == null) continue;
      final version = map['version'] is String
          ? (map['version'] as String).trim()
          : '';
      if (version.isEmpty) continue;
      final date = map['date'] is String ? (map['date'] as String).trim() : '';
      final rawChanges = map['changes'];
      final changes = <String>[];
      if (rawChanges is List) {
        for (final c in rawChanges) {
          final text = c?.toString().trim() ?? '';
          if (text.isNotEmpty) changes.add(text);
        }
      }
      if (changes.isNotEmpty) {
        parsed.add(
          QualityRulesChangelogEntry(
            version: version,
            date: date,
            changes: List.unmodifiable(changes),
          ),
        );
      }
    }
    return parsed.isNotEmpty ? List.unmodifiable(parsed) : builtinChangelog;
  }

  static Map<String, dynamic>? _asMap(Object? val) {
    if (val is Map<String, dynamic>) return val;
    if (val is Map) {
      return val.map((k, v) => MapEntry(k.toString(), v));
    }
    return null;
  }

  static double? _asFiniteDouble(Object? val) {
    if (val is num) {
      final d = val.toDouble();
      if (d.isFinite) return d;
    }
    return null;
  }

  static int? _asInt(Object? val) {
    if (val is int) return val;
    if (val is double && val.isFinite && val == val.truncateToDouble()) {
      return val.toInt();
    }
    return null;
  }

  static double _posDouble(Object? val, double fallback) {
    final d = _asFiniteDouble(val);
    return (d != null && d > 0) ? d : fallback;
  }

  static double _nonNegDouble(Object? val, double fallback) {
    final d = _asFiniteDouble(val);
    return (d != null && d >= 0) ? d : fallback;
  }

  static int _nonNegInt(Object? val, int fallback) {
    final i = _asInt(val);
    return (i != null && i >= 0) ? i : fallback;
  }

  static QualityMetricsRule _parseMetrics(Map<String, dynamic>? m) {
    if (m == null) return QualityMetricsRule.builtin;
    const def = QualityMetricsRule.builtin;
    final minF = _posDouble(m['durFactorMin'], def.durFactorMin);
    final maxF = _posDouble(m['durFactorMax'], def.durFactorMax);
    return QualityMetricsRule(
      durBaseMinutes: _posDouble(m['durBaseMinutes'], def.durBaseMinutes),
      durFactorMin: minF <= maxF ? minF : def.durFactorMin,
      durFactorMax: minF <= maxF ? maxF : def.durFactorMax,
      playFactorThreshold: _posDouble(
        m['playFactorThreshold'],
        def.playFactorThreshold,
      ),
      playFactorStep: _nonNegDouble(m['playFactorStep'], def.playFactorStep),
      playFactorMax: _posDouble(m['playFactorMax'], def.playFactorMax),
    );
  }

  static HealthScoreTrack _parseTrack(
    Map<String, dynamic>? m,
    HealthScoreTrack def,
  ) {
    if (m == null) return def;
    final like = _nonNegDouble(m['like'], def.like);
    final fav = _nonNegDouble(m['fav'], def.fav);
    final dm = _nonNegDouble(m['dm'], def.dm);
    final review = _nonNegDouble(m['review'], def.review);
    if (like + fav + dm + review <= 0) return def;
    return HealthScoreTrack(
      like: like,
      fav: fav,
      dm: dm,
      review: review,
      noDurPenalty: m['noDurPenalty'] is bool
          ? m['noDurPenalty'] as bool
          : def.noDurPenalty,
      noBonus: m['noBonus'] is bool ? m['noBonus'] as bool : def.noBonus,
    );
  }

  static QualityTracksRule _parseTracks(Map<String, dynamic>? m) {
    if (m == null) return QualityTracksRule.builtin;
    const def = QualityTracksRule.builtin;
    final byClassRaw = _asMap(m['byClass']);
    final mergedByClass = Map<String, HealthScoreTrack>.of(def.byClass);
    if (byClassRaw != null) {
      for (final entry in byClassRaw.entries) {
        final fallback = def.byClass[entry.key] ?? def.defaultTrack;
        mergedByClass[entry.key] = _parseTrack(_asMap(entry.value), fallback);
      }
    }
    return QualityTracksRule(
      defaultTrack: _parseTrack(_asMap(m['default']), def.defaultTrack),
      hardcoreZoneDefault: _parseTrack(
        _asMap(m['hardcoreZoneDefault']),
        def.hardcoreZoneDefault,
      ),
      byClass: Map.unmodifiable(mergedByClass),
    );
  }

  static RegExp _parseRegExp(Map<String, dynamic>? m, RegExp fallback) {
    if (m == null) return fallback;
    final source = m['source'];
    if (source is! String || source.trim().isEmpty) return fallback;
    final flags = m['flags'] is String ? m['flags'] as String : '';
    try {
      return RegExp(source, caseSensitive: !flags.contains('i'));
    } catch (_) {
      return fallback;
    }
  }

  static QualityZonesRule _parseZones(Map<String, dynamic>? m) {
    if (m == null) return QualityZonesRule.builtin;
    final def = QualityZonesRule.builtin;
    return QualityZonesRule(
      hardcoreBoost: _parseRegExp(
        _asMap(m['hardcoreBoost']),
        def.hardcoreBoost,
      ),
      entertainment: _parseRegExp(
        _asMap(m['entertainment']),
        def.entertainment,
      ),
      tutorialIntent: _parseRegExp(
        _asMap(m['tutorialIntent']),
        def.tutorialIntent,
      ),
      seriesIntent: _parseRegExp(_asMap(m['seriesIntent']), def.seriesIntent),
    );
  }

  static Map<String, ScoreTierBand> _parseTierBands(Map<String, dynamic>? m) {
    if (m == null) return scoreTierBands;
    final result = Map<String, ScoreTierBand>.of(scoreTierBands);
    for (final entry in scoreTierBands.entries) {
      final rawBand = _asMap(m[entry.key]);
      if (rawBand == null) continue;
      final def = entry.value;
      final minVal = _nonNegInt(rawBand['min'], def.min);
      final maxVal = _nonNegInt(rawBand['max'], def.max);
      final floor = _nonNegDouble(rawBand['perfFloor'], def.perfFloor);
      final ceil = _nonNegDouble(rawBand['perfCeil'], def.perfCeil);
      result[entry.key] = ScoreTierBand(
        base: _nonNegInt(rawBand['base'], def.base),
        floatMax: _nonNegInt(rawBand['floatMax'], def.floatMax),
        min: minVal <= maxVal ? minVal : def.min,
        max: minVal <= maxVal ? maxVal : def.max,
        perfFloor: floor < ceil ? floor : def.perfFloor,
        perfCeil: floor < ceil ? ceil : def.perfCeil,
      );
    }
    return Map.unmodifiable(result);
  }

  static QualityScoreModelRule _parseScoreModel(Map<String, dynamic>? m) {
    if (m == null) return QualityScoreModelRule.builtin;
    const def = QualityScoreModelRule.builtin;
    return QualityScoreModelRule(
      smoothPlayPrior: _nonNegDouble(m['smoothPlayPrior'], def.smoothPlayPrior),
      smoothLikePrior: _nonNegDouble(m['smoothLikePrior'], def.smoothLikePrior),
      smoothFavPrior: _nonNegDouble(m['smoothFavPrior'], def.smoothFavPrior),
      likeSatK: _posDouble(m['likeSatK'], def.likeSatK),
      favSatK: _posDouble(m['favSatK'], def.favSatK),
      dmSatK: _posDouble(m['dmSatK'], def.dmSatK),
      reviewSatK: _posDouble(m['reviewSatK'], def.reviewSatK),
      highBaseThreshold: _nonNegInt(
        m['highBaseThreshold'],
        def.highBaseThreshold,
      ),
      highBaseGamma: _posDouble(m['highBaseGamma'], def.highBaseGamma),
      lowBaseGamma: _posDouble(m['lowBaseGamma'], def.lowBaseGamma),
      maxBonusTotal: _nonNegInt(m['maxBonusTotal'], def.maxBonusTotal),
    );
  }

  static QualityBonusesRule _parseBonuses(Map<String, dynamic>? m) {
    if (m == null) return QualityBonusesRule.builtin;
    final merged = <String, QualityBonusItemRule>{};
    for (final entry in QualityBonusesRule.builtin.items.entries) {
      final rawItem = _asMap(m[entry.key]);
      if (rawItem == null) {
        merged[entry.key] = entry.value;
        continue;
      }
      final def = entry.value;
      final delta = _asInt(rawItem['delta']) ?? def.delta;
      final params = <String, double>{};
      for (final p in def.params.entries) {
        params[p.key] = _nonNegDouble(rawItem[p.key], p.value);
      }
      merged[entry.key] = QualityBonusItemRule(
        delta: delta,
        params: Map.unmodifiable(params),
      );
    }
    return QualityBonusesRule(Map.unmodifiable(merged));
  }

  static QualityQuadrantsRule _parseQuadrants(Map<String, dynamic>? m) {
    if (m == null) return QualityQuadrantsRule.builtin;
    final merged = <String, double>{};
    for (final entry in QualityQuadrantsRule.builtin.values.entries) {
      merged[entry.key] = _nonNegDouble(m[entry.key], entry.value);
    }
    return QualityQuadrantsRule(Map.unmodifiable(merged));
  }
}
