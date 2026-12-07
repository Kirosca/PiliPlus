import 'dart:math' as math;

import 'package:PiliPlus/bili_feed/core/bili_quality_rules_config.dart';
import 'package:PiliPlus/bili_feed/model/bili_quality_video_data.dart';

export 'package:PiliPlus/bili_feed/core/bili_quality_rules_config.dart';
export 'package:PiliPlus/bili_feed/model/bili_quality_video_data.dart';

/// ============================================================================
/// Bilibili 视频品质分类与三层打分引擎
/// 1:1 移植自 bilibili-quality-scoring.js (v3.1.3)，支持外部 JSON 规则热更新
/// ============================================================================

const String qualityScoringVersion = '3.1.3';

BiliQualityRulesConfig? _activeQualityRules;

/// 当前生效的外部规则配置（为 null 时使用内置默认规则）
BiliQualityRulesConfig? get activeQualityRules => _activeQualityRules;

/// 解析并应用外部规则 JSON（附冒烟试算校验，失败时保持原规则不变）
bool applyQualityRulesJson(String rawJson) {
  final parsed = BiliQualityRulesConfig.tryParseJson(
    rawJson,
    fallbackHardcoreRe: hardcoreBoostZoneRe,
    fallbackEntRe: entertainmentZoneRe,
    fallbackTutorialRe: tutorialIntentRe,
    fallbackSeriesRe: seriesIntentRe,
  );
  if (parsed == null) return false;
  return applyQualityRulesConfig(parsed);
}

/// 应用已解析的外部规则配置（附冒烟试算校验）
bool applyQualityRulesConfig(BiliQualityRulesConfig config) {
  final prev = _activeQualityRules;
  _activeQualityRules = config;
  try {
    const sample = QualityVideoData(
      play: 50000,
      like: 4500,
      favorites: 2200,
      danmaku: 300,
      review: 200,
      duration: 600,
      pubdate: 1700000000,
      typename: '科普',
      title: '测试教程',
    );
    final res = evaluateVideoQuality(sample, nowEpochSeconds: 1710000000);
    if (res == null || res.quadrant.className.isEmpty) {
      _activeQualityRules = prev;
      return false;
    }
    return true;
  } catch (_) {
    _activeQualityRules = prev;
    return false;
  }
}

/// 恢复内置默认评分规则
void resetQualityRulesConfig() {
  _activeQualityRules = null;
}

double _numOr(Map<String, dynamic> map, String key, double fallback) {
  final v = map[key];
  return v is num ? v.toDouble() : fallback;
}

int _intOr(Map<String, dynamic> map, String key, int fallback) {
  final v = map[key];
  return v is num ? v.round() : fallback;
}

HealthScoreTrack _parseTrackMap(Object? raw, HealthScoreTrack fallback) {
  if (raw is! Map) return fallback;
  final m = Map<String, dynamic>.from(raw);
  return HealthScoreTrack(
    like: _numOr(m, 'like', fallback.like),
    fav: _numOr(m, 'fav', fallback.fav),
    dm: _numOr(m, 'dm', fallback.dm),
    review: _numOr(m, 'review', fallback.review),
    noDurPenalty: m['noDurPenalty'] == true,
    noBonus: m['noBonus'] == true,
  );
}

ScoreTierBand _parseBandMap(Object? raw, ScoreTierBand fallback) {
  if (raw is! Map) return fallback;
  final m = Map<String, dynamic>.from(raw);
  return ScoreTierBand(
    base: _intOr(m, 'base', fallback.base),
    floatMax: _intOr(m, 'floatMax', fallback.floatMax),
    min: _intOr(m, 'min', fallback.min),
    max: _intOr(m, 'max', fallback.max),
    perfFloor: _numOr(m, 'perfFloor', fallback.perfFloor),
    perfCeil: _numOr(m, 'perfCeil', fallback.perfCeil),
  );
}

/// 品质筛选选项定义
class QualityFilterOption {
  final String key;
  final String label;
  final bool isAll;
  final String criteria;

  const QualityFilterOption({
    required this.key,
    required this.label,
    this.isAll = false,
    required this.criteria,
  });
}

/// 1. 品质筛选选项（对应 JS `QUALITY_FILTER_OPTIONS`）
const List<QualityFilterOption> qualityFilterOptions = [
  QualityFilterOption(
    key: 'all',
    label: '全部',
    isAll: true,
    criteria: '不限制品质分类，展示当前搜索词下的全部有效视频',
  ),
  QualityFilterOption(
    key: 'q-hall-of-fame',
    label: '🏆 殿堂神作',
    criteria:
        '时长 ≥ 90秒，且播放 ≥ 2万，赞播比*权重 ≥ 7%，藏播比*权重 ≥ 3.5%，赞 ≥ 1500，藏 ≥ 800\n【特点】长篇深度精作，双率断层爆棚，三连拉满的顶峰神作',
  ),
  QualityFilterOption(
    key: 'q-hardcore',
    label: '💡 硬核干货',
    criteria:
        '时长 ≥ 90秒，且 (藏赞比 ≥ 40% 且 ((播放 ≥ 5000 且 藏播比*权重 ≥ 4%，藏 ≥ 250) 或 (藏 ≥ 2000 且 藏播比*权重 ≥ 2.5%)) 或 (播放 ≥ 3000 且 藏 ≥ 120 且 藏赞比 ≥ 75% 且 藏播比*权重 ≥ 2.5%))\n【特点】收藏转化与藏赞比极高，深度实用干货与知识合集（干货区门槛-15%，娱乐区+15%）',
  ),
  QualityFilterOption(
    key: 'q-high-reputation',
    label: '⭐ 高口碑佳作',
    criteria:
        '(播放 ≥ 5000 且 赞播比*权重 ≥ 7%，赞 ≥ 400) 或 (赞 ≥ 5000 且 赞播比*权重 ≥ 4.5%)\n【特点】观众清一色好评点赞，高认可度优质佳作（时长/播放加权）',
  ),
  QualityFilterOption(
    key: 'q-balanced-masterpiece',
    label: '🏅 综合标杆',
    criteria:
        '播放 ≥ 1万 且 赞播比*权重 ≥ 4.5%，藏播比*权重 ≥ 2.2%，赞 ≥ 600，藏 ≥ 300\n【特点】赞藏双优全面扎实，六边形无短板水准（时长/播放加权）',
  ),
  QualityFilterOption(
    key: 'q-hidden-gem',
    label: '💎 冷门宝藏',
    criteria:
        '((1000 ≤ 播放 < 3000 且 (赞 ≥ 150 或 藏 ≥ 80)) 或 (3000 ≤ 播放 < 2万 且 赞 ≥ 200，藏 ≥ 80))，且 (赞播比*权重 ≥ 8% 或 藏播比*权重 ≥ 4.5%)\n【特点】中小样本下的极高纯度遗珠，小众高分佳作（时长/播放加权）',
  ),
  QualityFilterOption(
    key: 'q-routine',
    label: '🍀 稳健良作',
    criteria:
        '播放 ≥ 3000，且未触碰避坑线 (≤15分需赞播比≥1.2%或藏播比≥0.5%；>15分需赞播比≥0.5%或藏播比≥0.2%)，各项数据平稳均衡\n【特点】品质可靠健康，内容扎实的中流砥柱良品',
  ),
  QualityFilterOption(
    key: 'q-opinion-storm',
    label: '💥 话题焦点',
    criteria:
        '弹幕密集 (密度≥15条/分且弹幕≥300，或弹幕≥3000且密度≥8；娱乐区+15%) 且 评赞比 ≥ 10% (干货/教程向 ≥ 18%)\n【特点】弹幕刷屏与评论热议齐飞，全网热议/深度探讨',
  ),
  QualityFilterOption(
    key: 'q-heated-debate',
    label: '💬 激辩热议',
    criteria:
        '评赞比 ≥ 10% (干货/教程向 ≥ 18%) 且 评论绝对量大 (评≥300且评播比≥0.35% 或 评≥1500且评播比≥0.2%)\n【特点】长篇评论密集对线，观点激烈深度碰撞',
  ),
  QualityFilterOption(
    key: 'q-danmaku-carnival',
    label: '🔥 弹幕密集',
    criteria:
        '弹幕密度 ≥ 15条/分 且 弹幕 ≥ 300，或 弹幕总量 ≥ 3000 且密度 ≥ 8条/分（娱乐分区密度门槛上调 15%）\n【特点】弹幕高频如潮，高能互动、笑点或名场面聚集',
  ),
  QualityFilterOption(
    key: 'q-viral-short',
    label: '⚡ 爆款短片',
    criteria:
        '时长 < 90秒，且 (播放 ≥ 2万 且 赞 ≥ 1500，赞播比 ≥ 6% 或 藏播比 ≥ 3%) 或 (播放 ≥ 1万 且 赞 ≥ 1000 且 赞播比 ≥ 8%) 或 (赞 ≥ 3万 且 (赞播比 ≥ 3% 或 藏播比 ≥ 1.5%))\n【特点】高能快节奏短片，完播互动极高，爆款短视频精选',
  ),
  QualityFilterOption(
    key: 'q-low-sample',
    label: '🌱 样本较少',
    criteria: '播放量 < 3000（未触发极小样本破格冷门宝藏）\n【特点】早期冷门或新发视频，样本量较少暂不作定性评级',
  ),
];

/// 参与范围选择与单选排他的基础品质分类键（对应 JS `QUALITY_CATEGORY_KEYS`）
const List<String> qualityCategoryKeys = [
  'q-hall-of-fame',
  'q-hardcore',
  'q-high-reputation',
  'q-balanced-masterpiece',
  'q-hidden-gem',
  'q-routine',
  'q-opinion-storm',
  'q-heated-debate',
  'q-danmaku-carnival',
  'q-viral-short',
  'q-low-sample',
];

/// 分赛道权重定义
class HealthScoreTrack {
  final double like;
  final double fav;
  final double dm;
  final double review;
  final bool noDurPenalty;
  final bool noBonus;

  const HealthScoreTrack({
    required this.like,
    required this.fav,
    required this.dm,
    required this.review,
    this.noDurPenalty = false,
    this.noBonus = false,
  });
}

/// 分赛道权重表（对应 JS `HEALTH_SCORE_TRACKS`）
const Map<String, HealthScoreTrack> healthScoreTracks = {
  'q-hardcore': HealthScoreTrack(
      like: 0.35, fav: 0.55, dm: 0.10, review: 0, noDurPenalty: false),
  'q-viral-short': HealthScoreTrack(
      like: 0.55, fav: 0.25, dm: 0.20, review: 0, noDurPenalty: true),
  'q-danmaku-carnival': HealthScoreTrack(
      like: 0.30, fav: 0.15, dm: 0.55, review: 0, noDurPenalty: false),
  'q-heated-debate': HealthScoreTrack(
      like: 0.30, fav: 0.15, dm: 0, review: 0.55, noDurPenalty: false),
  'q-opinion-storm': HealthScoreTrack(
      like: 0.30, fav: 0.15, dm: 0.30, review: 0.25, noDurPenalty: false),
  'q-warning': HealthScoreTrack(
      like: 0.60, fav: 0.40, dm: 0, review: 0, noBonus: true),
};

/// 默认赛道权重（对应 JS `DEFAULT_HEALTH_TRACK`）
const HealthScoreTrack defaultHealthTrack = HealthScoreTrack(
  like: 0.50,
  fav: 0.35,
  dm: 0.15,
  review: 0,
  noDurPenalty: false,
);

/// 分区与意图正则（对应 JS `HARDCORE_BOOST_ZONE_RE` 等）
final RegExp hardcoreBoostZoneRe = RegExp(
  r'科普|技术|软件|编程|开发|数码|教程|财经|社科|心理|法律|职场|学习|机械|极客|设计|摄影|人文|历史',
);
final RegExp entertainmentZoneRe = RegExp(
  r'宅舞|舞蹈|颜值|服饰|时尚|明星|鬼畜|搞笑|日常|运动|萌宠|动物|美食|演奏|翻唱|MAD|MMD|手书',
  caseSensitive: false,
);
final RegExp tutorialIntentRe = RegExp(
  r'教程|教学|攻略|指南|测评|避坑|原理|入门|实操|解析|源码|配置|安装|拆解|复习|考前|笔记|干货',
);
final RegExp seriesIntentRe = RegExp(
  r'合集|全集|全套|保姆级|完整版|从零|一小时',
);

/// 品级稀有度底分与区间锚定定义
class ScoreTierBand {
  final int base;
  final int floatMax;
  final int min;
  final int max;
  final double perfFloor;
  final double perfCeil;

  const ScoreTierBand({
    required this.base,
    required this.floatMax,
    required this.min,
    required this.max,
    required this.perfFloor,
    required this.perfCeil,
  });
}

/// 品级分数带（对应 JS `SCORE_TIER_BANDS`）
const Map<String, ScoreTierBand> scoreTierBands = {
  'q-warning': ScoreTierBand(
      base: 4, floatMax: 16, min: 0, max: 20, perfFloor: 0.00, perfCeil: 0.35),
  'q-low-sample': ScoreTierBand(
      base: 20, floatMax: 24, min: 12, max: 48, perfFloor: 0.05, perfCeil: 0.65),
  'q-routine': ScoreTierBand(
      base: 22, floatMax: 34, min: 22, max: 58, perfFloor: 0.10, perfCeil: 0.52),
  'q-danmaku-carnival': ScoreTierBand(
      base: 44, floatMax: 28, min: 44, max: 76, perfFloor: 0.25, perfCeil: 0.82),
  'q-heated-debate': ScoreTierBand(
      base: 46, floatMax: 28, min: 46, max: 78, perfFloor: 0.25, perfCeil: 0.82),
  'q-opinion-storm': ScoreTierBand(
      base: 50, floatMax: 28, min: 50, max: 82, perfFloor: 0.30, perfCeil: 0.88),
  'q-hidden-gem': ScoreTierBand(
      base: 60, floatMax: 22, min: 60, max: 88, perfFloor: 0.32, perfCeil: 0.88),
  'q-high-reputation': ScoreTierBand(
      base: 60, floatMax: 22, min: 60, max: 88, perfFloor: 0.32, perfCeil: 0.88),
  'q-hardcore': ScoreTierBand(
      base: 60, floatMax: 22, min: 60, max: 88, perfFloor: 0.32, perfCeil: 0.88),
  'q-balanced-masterpiece': ScoreTierBand(
      base: 62, floatMax: 22, min: 62, max: 90, perfFloor: 0.36, perfCeil: 0.90),
  'q-viral-short': ScoreTierBand(
      base: 60, floatMax: 22, min: 60, max: 88, perfFloor: 0.32, perfCeil: 0.88),
  'q-hall-of-fame': ScoreTierBand(
      base: 68, floatMax: 22, min: 68, max: 98, perfFloor: 0.50, perfCeil: 0.96),
};

/// 评估上下文（标题 / 标签）
class QualityEvalContext {
  final String? title;
  final String? tags;

  const QualityEvalContext({this.title, this.tags});
}

/// 视频标准化互动指标（对应 JS `computeQualityMetrics` 返回对象）
class QualityMetrics {
  final int play;
  final int like;
  final int favorites;
  final int danmaku;
  final int review;
  final int pubdate;
  final double ageDays;
  final double durationMinutes;
  final double likeRatio;
  final double favRatio;
  final double favLikeRatio;
  final double reviewRatio;
  final double reviewLikeRatio;
  final double danmakuDensity;
  final double durFactor;
  final double playFactor;
  final double normLikeRatio;
  final double normFavRatio;

  const QualityMetrics({
    required this.play,
    required this.like,
    required this.favorites,
    required this.danmaku,
    required this.review,
    required this.pubdate,
    required this.ageDays,
    required this.durationMinutes,
    required this.likeRatio,
    required this.favRatio,
    required this.favLikeRatio,
    required this.reviewRatio,
    required this.reviewLikeRatio,
    required this.danmakuDensity,
    required this.durFactor,
    required this.playFactor,
    required this.normLikeRatio,
    required this.normFavRatio,
  });
}

/// 品质象限/品级结果（对应 JS `getQualityQuadrant` 返回对象）
class QualityQuadrant {
  final String className;
  final String tag;
  final String desc;

  const QualityQuadrant({
    required this.className,
    required this.tag,
    required this.desc,
  });

  /// 拆分后的展示 emoji（如 `🏆`）
  String get emoji {
    final idx = tag.indexOf(' ');
    return idx > 0 ? tag.substring(0, idx) : '';
  }

  /// 拆分后的纯名称（如 `殿堂神作`）
  String get shortName {
    final idx = tag.indexOf(' ');
    return idx > 0 ? tag.substring(idx + 1).trim() : tag;
  }
}

/// 明码词条加减项
class QualityBonus {
  final String label;
  final int delta;

  const QualityBonus({required this.label, required this.delta});
}

/// 综合参考分三层拆解明细（对应 JS `computeScoreBreakdown` 返回对象）
class QualityScoreDetail {
  final int score;
  final int base;
  final int floatScore;
  final int bonusTotal;
  final int rawBonusTotal;
  final String capType;
  final List<QualityBonus> bonuses;

  const QualityScoreDetail({
    required this.score,
    required this.base,
    required this.floatScore,
    required this.bonusTotal,
    required this.rawBonusTotal,
    required this.capType,
    required this.bonuses,
  });
}

/// 完整视频品质评估结果（供卡片徽章与评分明细弹窗复用）
class QualityEvaluationResult {
  final QualityVideoData data;
  final QualityMetrics metrics;
  final QualityQuadrant quadrant;
  final QualityScoreDetail scoreDetail;

  const QualityEvaluationResult({
    required this.data,
    required this.metrics,
    required this.quadrant,
    required this.scoreDetail,
  });

  /// 样本不足时不展示参考分（支持外部规则 badgeStyles.showScore 覆盖）
  bool get showScore {
    if (metrics.play <= 0) return false;
    final style = _activeQualityRules?.badgeStyles[quadrant.className];
    if (style != null) return style.showScore;
    return quadrant.className != 'q-low-sample';
  }
}

int _jsRound(double value) => (value + 0.5).floor();

double _log10(num x) => math.log(x) / math.ln10;

/// 2. 解析时间时长为分钟浮点数（对应 JS `parseDurationMinutes`）
double parseDurationMinutes(Object? val) {
  if (val == null) return 0.0;
  if (val is num) return val > 0 ? (val / 60.0) : 0.0;
  final str = val.toString().trim();
  if (str.isEmpty) return 0.0;
  final parts = str.split(':').map((e) => double.tryParse(e.trim())).toList();
  if (parts.length == 3 && !parts.any((e) => e == null)) {
    return parts[0]! * 60 + parts[1]! + parts[2]! / 60.0;
  }
  if (parts.length == 2 && !parts.any((e) => e == null)) {
    return parts[0]! + parts[1]! / 60.0;
  }
  final parsed = double.tryParse(str);
  return (parsed != null && !parsed.isNaN && parsed > 0)
      ? (parsed / 60.0)
      : 0.0;
}

/// 从文本解析数值（支持万/亿/k 缩写，对应 JS `parseStatText`）
double parseStatText(String? text) {
  if (text == null || text.isEmpty) return 0.0;
  final clean = text.replaceAll(RegExp(r'[^\d.万亿wWkK]'), '').trim();
  if (clean.isEmpty) return 0.0;
  final numPart =
      double.tryParse(clean.replaceAll(RegExp(r'[万亿wWkK]+$'), '')) ?? 0.0;
  if (clean.contains('万') || clean.toLowerCase().endsWith('w')) {
    return numPart * 10000;
  }
  if (clean.contains('亿')) {
    return numPart * 100000000;
  }
  if (clean.toLowerCase().endsWith('k')) {
    return numPart * 1000;
  }
  return numPart;
}

/// 3. 统一计算视频互动指标与时长/播放量修正权重（对应 JS `computeQualityMetrics`）
///
/// [nowEpochSeconds] 可选当前时间戳（秒），供单元测试固定时间对拍。
QualityMetrics computeQualityMetrics(
  QualityVideoData stat, {
  int? nowEpochSeconds,
}) {
  final play = stat.play ?? 0;
  final like = stat.like ?? 0;
  final favorites = stat.favorites ?? 0;
  final danmaku = stat.danmaku ?? 0;
  final review = stat.review ?? 0;
  final pubdate = stat.pubdate ?? 0;
  final nowSec =
      nowEpochSeconds ?? (DateTime.now().millisecondsSinceEpoch / 1000.0);
  final ageDays = pubdate > 0
      ? math.max(0.0, (nowSec - pubdate) / 86400.0)
      : -1.0;
  final durationMinutes = parseDurationMinutes(stat.duration);

  final likeRatio = play > 0 ? (like / play) : 0.0;
  final favRatio = play > 0 ? (favorites / play) : 0.0;
  final favLikeRatio =
      like > 0 ? (favorites / like) : (favorites > 0 ? 1.0 : 0.0);
  final reviewRatio = play > 0 ? (review / play) : 0.0;
  final reviewLikeRatio =
      like > 0 ? (review / like) : (review > 0 ? 1.0 : 0.0);
  final danmakuDensity =
      durationMinutes > 0 ? (danmaku / durationMinutes) : 0.0;

  final mCfg = _activeQualityRules?.metrics;
  final durBase = mCfg != null ? _numOr(mCfg, 'durBaseMinutes', 5.0) : 5.0;
  final durMin = mCfg != null ? _numOr(mCfg, 'durFactorMin', 0.4) : 0.4;
  final durMax = mCfg != null ? _numOr(mCfg, 'durFactorMax', 2.0) : 2.0;
  final playPivot =
      mCfg != null ? _numOr(mCfg, 'playDilutionPivot', 50000.0) : 50000.0;
  final playSlope =
      mCfg != null ? _numOr(mCfg, 'playDilutionSlope', 0.2) : 0.2;
  final playMax = mCfg != null ? _numOr(mCfg, 'playDilutionMax', 1.6) : 1.6;

  // 时长加权归一化：5 分钟为标准基准时长（durFactor = 1.0），下限 0.4，上限 2.0
  final durFactor = durationMinutes > 0
      ? math.min(durMax, math.max(durMin, math.sqrt(durationMinutes / durBase)))
      : 1.0;
  // 高播放量稀释修正（5万以下 1.0x，50万 1.20x，500万 1.40x，5000万封顶 1.60x）
  final playFactor = play > playPivot
      ? math.min(playMax, 1.0 + playSlope * _log10(play / playPivot))
      : 1.0;

  final normLikeRatio = likeRatio * durFactor * playFactor;
  final normFavRatio = favRatio * durFactor * playFactor;

  return QualityMetrics(
    play: play,
    like: like,
    favorites: favorites,
    danmaku: danmaku,
    review: review,
    pubdate: pubdate,
    ageDays: ageDays,
    durationMinutes: durationMinutes,
    likeRatio: likeRatio,
    favRatio: favRatio,
    favLikeRatio: favLikeRatio,
    reviewRatio: reviewRatio,
    reviewLikeRatio: reviewLikeRatio,
    danmakuDensity: danmakuDensity,
    durFactor: durFactor,
    playFactor: playFactor,
    normLikeRatio: normLikeRatio,
    normFavRatio: normFavRatio,
  );
}

/// 格式化输出当前品级赛道的权重配比文案（对应 JS `formatTrackWeights`）
String formatTrackWeights(String? qualityClass) {
  HealthScoreTrack track =
      healthScoreTracks[qualityClass] ?? defaultHealthTrack;
  final rules = _activeQualityRules;
  if (rules != null) {
    final sCfg = rules.scoring;
    final defTrack = _parseTrackMap(
      sCfg['defaultHealthTrack'],
      defaultHealthTrack,
    );
    final tracksRaw = sCfg['healthScoreTracks'];
    if (qualityClass != null && tracksRaw is Map && tracksRaw.containsKey(qualityClass)) {
      track = _parseTrackMap(tracksRaw[qualityClass], defTrack);
    } else {
      track = defTrack;
    }
  }
  final parts = <String>[];
  if (track.like > 0) parts.add('赞${_jsRound(track.like * 100)}%');
  if (track.fav > 0) parts.add('藏${_jsRound(track.fav * 100)}%');
  if (track.dm > 0) parts.add('弹幕${_jsRound(track.dm * 100)}%');
  if (track.review > 0) parts.add('评${_jsRound(track.review * 100)}%');
  final suffix = track.noDurPenalty ? '，无时长惩罚' : '';
  return '${parts.join(' · ')}$suffix';
}

/// 4. 按杀戮尖塔式三层模型计算完整评分明细（对应 JS `computeScoreBreakdown`）
QualityScoreDetail computeScoreBreakdown(
  QualityMetrics metrics,
  String qualityClass, [
  String typename = '',
  QualityEvalContext? evalContext,
]) {
  if (metrics.play <= 0) {
    return const QualityScoreDetail(
      score: 0,
      base: 0,
      floatScore: 0,
      bonusTotal: 0,
      rawBonusTotal: 0,
      capType: '',
      bonuses: [],
    );
  }
  final rules = _activeQualityRules;
  if (rules != null) {
    final sCfg = rules.scoring;
    final defTrack = _parseTrackMap(
      sCfg['defaultHealthTrack'],
      defaultHealthTrack,
    );
    final hcDefTrack = _parseTrackMap(
      sCfg['hardcoreDefaultTrack'],
      const HealthScoreTrack(
        like: 0.45,
        fav: 0.50,
        dm: 0.05,
        review: 0,
        noDurPenalty: false,
      ),
    );
    final tracksRaw = sCfg['healthScoreTracks'];
    final bool hasCustomTrack =
        tracksRaw is Map && tracksRaw.containsKey(qualityClass);
    HealthScoreTrack track = hasCustomTrack
        ? _parseTrackMap(tracksRaw[qualityClass], defTrack)
        : defTrack;

    final bandsRaw = sCfg['scoreTierBands'];
    final fallbackBand =
        scoreTierBands[qualityClass] ?? scoreTierBands['q-routine']!;
    ScoreTierBand band = fallbackBand;
    if (bandsRaw is Map) {
      if (bandsRaw.containsKey(qualityClass)) {
        band = _parseBandMap(bandsRaw[qualityClass], fallbackBand);
      } else if (bandsRaw.containsKey('q-routine')) {
        band = _parseBandMap(
          bandsRaw['q-routine'],
          scoreTierBands['q-routine']!,
        );
      }
    }

    final isHardcoreZone =
        typename.isNotEmpty && rules.hardcoreBoostZoneRe.hasMatch(typename);
    final isEntZone = !isHardcoreZone &&
        typename.isNotEmpty &&
        rules.entertainmentZoneRe.hasMatch(typename);

    if (!hasCustomTrack && isHardcoreZone) {
      track = hcDefTrack;
    }

    final effectiveDur =
        (track.noDurPenalty || track.noBonus) ? 1.0 : metrics.durFactor;
    final effectivePlay = track.noBonus ? 1.0 : metrics.playFactor;

    final priorPlay = _numOr(sCfg, 'bayesianPriorPlay', 2000.0);
    final priorLike = _numOr(sCfg, 'bayesianPriorLike', 40.0);
    final priorFav = _numOr(sCfg, 'bayesianPriorFav', 20.0);
    final smoothPlay = metrics.play + priorPlay;
    final smoothLikeRatio =
        ((metrics.like + priorLike) / smoothPlay) * effectiveDur * effectivePlay;
    final smoothFavRatio =
        ((metrics.favorites + priorFav) / smoothPlay) *
            effectiveDur *
            effectivePlay;

    final likeScore =
        100.0 * (1.0 - math.exp(-smoothLikeRatio / _numOr(sCfg, 'satKLike', 0.06)));
    final favScore =
        100.0 * (1.0 - math.exp(-smoothFavRatio / _numOr(sCfg, 'satKFav', 0.035)));
    final dmScore = 100.0 *
        (1.0 - math.exp(-metrics.danmakuDensity / _numOr(sCfg, 'satKDm', 18.0)));
    final reviewScore = 100.0 *
        (1.0 - math.exp(-metrics.reviewRatio / _numOr(sCfg, 'satKReview', 0.006)));

    final perfRatio = math.min(
      1.0,
      math.max(
        0.0,
        (likeScore * track.like +
                favScore * track.fav +
                dmScore * track.dm +
                reviewScore * track.review) /
            100.0,
      ),
    );
    final span = math.max(0.05, band.perfCeil - band.perfFloor);
    final stretchedPerf =
        math.min(1.0, math.max(0.0, (perfRatio - band.perfFloor) / span));
    final highThresh = _intOr(sCfg, 'highTierBaseThreshold', 50);
    final highGamma = _numOr(sCfg, 'highTierGamma', 1.15);
    final lowGamma = _numOr(sCfg, 'lowTierGamma', 0.90);
    final curvedPerf = band.base >= highThresh
        ? math.pow(stretchedPerf, highGamma).toDouble()
        : math.pow(stretchedPerf, lowGamma).toDouble();
    final floatScore = _jsRound(curvedPerf * band.floatMax);

    final bonuses = <QualityBonus>[];
    if (!track.noBonus && qualityClass != 'q-low-sample') {
      final playLikeRatio = metrics.likeRatio * effectivePlay;
      final playFavRatio = metrics.favRatio * effectivePlay;
      final isPhenomenal = metrics.play >= 3000000 &&
          playLikeRatio >= 0.05 &&
          playFavRatio >= 0.025;
      final hasSeriesIntent =
          rules.seriesIntentRe.hasMatch(evalContext?.title ?? '');
      final bCtx = <String, Object?>{
        'play': metrics.play,
        'like': metrics.like,
        'favorites': metrics.favorites,
        'danmaku': metrics.danmaku,
        'review': metrics.review,
        'ageDays': metrics.ageDays,
        'durationMinutes': metrics.durationMinutes,
        'likeRatio': metrics.likeRatio,
        'favRatio': metrics.favRatio,
        'favLikeRatio': metrics.favLikeRatio,
        'reviewRatio': metrics.reviewRatio,
        'reviewLikeRatio': metrics.reviewLikeRatio,
        'danmakuDensity': metrics.danmakuDensity,
        'durFactor': metrics.durFactor,
        'playFactor': metrics.playFactor,
        'normLikeRatio': metrics.normLikeRatio,
        'normFavRatio': metrics.normFavRatio,
        'playLikeRatio': playLikeRatio,
        'playFavRatio': playFavRatio,
        'isPhenomenal': isPhenomenal,
        'hasSeriesIntent': hasSeriesIntent,
        'isHardcoreZone': isHardcoreZone,
        'isEntZone': isEntZone,
        'qualityClass': qualityClass,
        'bandBase': band.base,
      };
      for (final item in rules.bonuses) {
        if (item.firstMatch != null) {
          for (final branch in item.firstMatch!) {
            if (evaluateQualityRuleExpr(branch.when, bCtx)) {
              bonuses.add(QualityBonus(label: branch.label, delta: branch.delta));
              break;
            }
          }
        } else if (item.single != null &&
            evaluateQualityRuleExpr(item.single!.when, bCtx)) {
          bonuses.add(
            QualityBonus(label: item.single!.label, delta: item.single!.delta),
          );
        }
      }
    }

    int rawBonusTotal = 0;
    for (final b in bonuses) {
      rawBonusTotal += b.delta;
    }
    final bonusCap = _intOr(sCfg, 'bonusCap', 12);
    final bonusTotal = math.min(bonusCap, rawBonusTotal);
    final rawTotal = band.base + floatScore + bonusTotal;
    final score = math.min(band.max, math.max(band.min, rawTotal));
    final capType =
        rawTotal > band.max ? 'max' : (rawTotal < band.min ? 'min' : '');

    return QualityScoreDetail(
      score: score,
      base: band.base,
      floatScore: floatScore,
      bonusTotal: bonusTotal,
      rawBonusTotal: rawBonusTotal,
      capType: capType,
      bonuses: bonuses,
    );
  }
  HealthScoreTrack track =
      healthScoreTracks[qualityClass] ?? defaultHealthTrack;
  final band =
      scoreTierBands[qualityClass] ?? scoreTierBands['q-routine']!;
  final isHardcoreZone =
      typename.isNotEmpty && hardcoreBoostZoneRe.hasMatch(typename);
  final isEntZone = !isHardcoreZone &&
      typename.isNotEmpty &&
      entertainmentZoneRe.hasMatch(typename);

  // 干货倾向分区在使用默认赛道时，将 10% 弹幕权重让渡给收藏
  if (identical(track, defaultHealthTrack) && isHardcoreZone) {
    track = const HealthScoreTrack(
      like: 0.45,
      fav: 0.50,
      dm: 0.05,
      review: 0,
      noDurPenalty: false,
    );
  }
  final effectiveDur =
      (track.noDurPenalty || track.noBonus) ? 1.0 : metrics.durFactor;
  final effectivePlay = track.noBonus ? 1.0 : metrics.playFactor;

  // 贝叶斯/拉普拉斯平滑
  final smoothPlay = metrics.play + 2000;
  final smoothLikeRatio =
      ((metrics.like + 40) / smoothPlay) * effectiveDur * effectivePlay;
  final smoothFavRatio =
      ((metrics.favorites + 20) / smoothPlay) * effectiveDur * effectivePlay;

  // 指数饱和函数 1 - exp(-x / k)
  final likeScore = 100.0 * (1.0 - math.exp(-smoothLikeRatio / 0.06));
  final favScore = 100.0 * (1.0 - math.exp(-smoothFavRatio / 0.035));
  final dmScore = 100.0 * (1.0 - math.exp(-metrics.danmakuDensity / 18.0));
  final reviewScore = 100.0 * (1.0 - math.exp(-metrics.reviewRatio / 0.006));

  final perfRatio = math.min(
    1.0,
    math.max(
      0.0,
      (likeScore * track.like +
              favScore * track.fav +
              dmScore * track.dm +
              reviewScore * track.review) /
          100.0,
    ),
  );

  // 按品级有效区间 [perfFloor, perfCeil] 做归一化拉伸
  final floor = band.perfFloor;
  final ceil = band.perfCeil;
  final span = math.max(0.05, ceil - floor);
  final stretchedPerf = math.min(1.0, math.max(0.0, (perfRatio - floor) / span));
  final curvedPerf = band.base >= 50
      ? math.pow(stretchedPerf, 1.15).toDouble()
      : math.pow(stretchedPerf, 0.90).toDouble();
  final floatScore = _jsRound(curvedPerf * band.floatMax);

  final bonuses = <QualityBonus>[];
  if (!track.noBonus && qualityClass != 'q-low-sample') {
    if (metrics.likeRatio >= 0.10 && metrics.favRatio >= 0.05) {
      bonuses.add(const QualityBonus(label: '🔥 三连拉满', delta: 3));
    }
    if (metrics.likeRatio >= 0.15 && metrics.like >= 1000) {
      bonuses.add(const QualityBonus(label: '🌟 极致口碑', delta: 3));
    }
    if (metrics.favRatio >= 0.08 && metrics.favorites >= 300) {
      bonuses.add(const QualityBonus(label: '📌 极高藏播', delta: 3));
    }
    if (metrics.favLikeRatio >= 1.20 && metrics.favorites >= 500) {
      bonuses.add(const QualityBonus(label: '📚 压箱宝典', delta: 4));
    } else if (metrics.favLikeRatio >= 0.90 && metrics.favorites >= 300) {
      bonuses.add(const QualityBonus(label: '💎 纯度极高', delta: 2));
    }
    final playLikeRatio = metrics.likeRatio * effectivePlay;
    final playFavRatio = metrics.favRatio * effectivePlay;
    final isPhenomenal = metrics.play >= 3000000 &&
        playLikeRatio >= 0.05 &&
        playFavRatio >= 0.025;
    if (isPhenomenal) {
      bonuses.add(const QualityBonus(label: '👑 现象级破圈', delta: 4));
    } else if (metrics.play >= 1000000 && playLikeRatio >= 0.05) {
      bonuses.add(const QualityBonus(label: '🌊 百万不稀释', delta: 3));
    }
    if (metrics.durationMinutes >= 45 && metrics.normLikeRatio >= 0.04) {
      bonuses.add(const QualityBonus(label: '🎬 超长精作', delta: 3));
    } else if (metrics.durationMinutes >= 20 && metrics.normLikeRatio >= 0.05) {
      bonuses.add(const QualityBonus(label: '⏱️ 长篇硬核', delta: 2));
    } else if (metrics.durationMinutes > 0 &&
        metrics.durationMinutes <= 2 &&
        metrics.likeRatio >= 0.10 &&
        metrics.favRatio >= 0.04) {
      bonuses.add(const QualityBonus(label: '⚡ 短小精悍', delta: 2));
    }
    if (metrics.durationMinutes >= 15 &&
        metrics.favLikeRatio >= 0.5 &&
        seriesIntentRe.hasMatch(evalContext?.title ?? '')) {
      bonuses.add(const QualityBonus(label: '📑 系统合集', delta: 1));
    }
    if (metrics.likeRatio >= 0.05 &&
        metrics.favRatio >= 0.025 &&
        metrics.danmakuDensity >= 8 &&
        metrics.reviewRatio >= 0.002) {
      bonuses.add(const QualityBonus(label: '⚖️ 六边形平衡', delta: 2));
    }
    if (metrics.danmakuDensity >= 30 && metrics.danmaku >= 500) {
      bonuses.add(const QualityBonus(label: '💬 满屏名场面', delta: 2));
    } else if (metrics.durationMinutes >= 3 &&
        metrics.danmakuDensity < 0.5 &&
        metrics.likeRatio >= 0.06) {
      bonuses.add(const QualityBonus(label: '🔇 静默纯享', delta: 1));
    }
    if (metrics.review >= 2000 &&
        metrics.likeRatio >= 0.04 &&
        metrics.reviewLikeRatio >= 0.02 &&
        metrics.reviewLikeRatio <= 0.15) {
      bonuses.add(const QualityBonus(label: '💬 热评如潮', delta: 3));
    } else if (metrics.review >= 500 &&
        metrics.likeRatio >= 0.05 &&
        metrics.reviewLikeRatio >= 0.02 &&
        metrics.reviewLikeRatio <= 0.12) {
      bonuses.add(const QualityBonus(label: '🗣️ 深度共鸣', delta: 2));
    }
    if (metrics.ageDays >= 1095 &&
        (playLikeRatio >= 0.05 || playFavRatio >= 0.03)) {
      bonuses.add(const QualityBonus(label: '🏛️ 三年经典', delta: 4));
    } else if (metrics.ageDays >= 365 &&
        (playLikeRatio >= 0.05 || playFavRatio >= 0.03)) {
      bonuses.add(const QualityBonus(label: '🏛️ 跨年长青', delta: 2));
    } else if (metrics.ageDays >= 0 && metrics.ageDays < 2 && band.base >= 50) {
      bonuses.add(const QualityBonus(label: '⏳ 新片冷静', delta: -3));
    }
    if (metrics.play >= 100000 &&
        metrics.likeRatio < 0.015 &&
        metrics.favRatio < 0.008) {
      bonuses.add(const QualityBonus(label: '🕳️ 标题党预警', delta: -3));
    }
    if (!isHardcoreZone &&
        metrics.reviewLikeRatio >= 0.20 &&
        metrics.review >= 300) {
      bonuses.add(const QualityBonus(label: '⚔️ 争议高发', delta: -2));
    }
    if (!isHardcoreZone &&
        metrics.durationMinutes >= 10 &&
        metrics.danmaku < 10 &&
        metrics.play >= 10000) {
      bonuses.add(const QualityBonus(label: '🤖 长篇冷清', delta: -1));
    }
    if (isHardcoreZone) {
      bonuses.add(const QualityBonus(label: '📂 干货分区', delta: 1));
    } else if (isEntZone &&
        qualityClass != 'q-hall-of-fame' &&
        !isPhenomenal) {
      bonuses.add(const QualityBonus(label: '🎈 娱乐微调', delta: -2));
    }
    if (qualityClass == 'q-routine' &&
        metrics.likeRatio < 0.02 &&
        metrics.favRatio < 0.01) {
      bonuses.add(const QualityBonus(label: '📉 互动平淡', delta: -4));
    }
  }

  int rawBonusTotal = 0;
  for (final b in bonuses) {
    rawBonusTotal += b.delta;
  }
  final bonusTotal = math.min(12, rawBonusTotal);
  final rawTotal = band.base + floatScore + bonusTotal;
  final score = math.min(band.max, math.max(band.min, rawTotal));
  final capType =
      rawTotal > band.max ? 'max' : (rawTotal < band.min ? 'min' : '');

  return QualityScoreDetail(
    score: score,
    base: band.base,
    floatScore: floatScore,
    bonusTotal: bonusTotal,
    rawBonusTotal: rawBonusTotal,
    capType: capType,
    bonuses: bonuses,
  );
}

/// 按命中品级所在赛道计算 0~100 综合参考分（对应 JS `computeHealthScore`）
int computeHealthScore(
  QualityMetrics metrics,
  String qualityClass, [
  String typename = '',
]) {
  return computeScoreBreakdown(metrics, qualityClass, typename).score;
}

/// 5. 纯视频品质象限判定函数（对应 JS `getQualityQuadrant`）
QualityQuadrant? getQualityQuadrant(
  QualityVideoData stat, {
  QualityMetrics? precomputedMetrics,
  QualityEvalContext? evalContext,
  int? nowEpochSeconds,
}) {
  final metrics = precomputedMetrics ??
      computeQualityMetrics(stat, nowEpochSeconds: nowEpochSeconds);

  final rules = _activeQualityRules;
  if (rules != null) {
    final p = rules.quadrantParams;
    final typename = stat.typename ?? '';
    final combinedText =
        '${evalContext?.title ?? ''} ${evalContext?.tags ?? ''} $typename';
    final hasTutorialIntent = rules.tutorialIntentRe.hasMatch(combinedText);
    final isHardcoreZone =
        typename.isNotEmpty && rules.hardcoreBoostZoneRe.hasMatch(typename);
    final isEntZone = !isHardcoreZone &&
        typename.isNotEmpty &&
        rules.entertainmentZoneRe.hasMatch(typename);

    double hardcoreMult = _numOr(p, 'hardcoreMultDefault', 1.0);
    double minFavLikeForNorm = _numOr(p, 'minFavLikeDefault', 0.40);
    if (isHardcoreZone || hasTutorialIntent) {
      hardcoreMult = _numOr(p, 'hardcoreMultBoost', 0.85);
      minFavLikeForNorm = _numOr(p, 'minFavLikeBoost', 0.30);
    } else if (isEntZone) {
      hardcoreMult = _numOr(p, 'hardcoreMultEnt', 1.15);
      minFavLikeForNorm = _numOr(p, 'minFavLikeEnt', 0.55);
    }

    final debateRatioThreshold = (isHardcoreZone || hasTutorialIntent)
        ? _numOr(p, 'debateRatioBoost', 0.18)
        : _numOr(p, 'debateRatioDefault', 0.10);
    final dmDensityMult =
        isEntZone ? _numOr(p, 'dmDensityEntMult', 1.15) : 1.0;
    final dmHighDens = _numOr(p, 'danmakuHighDensity', 15.0);
    final dmHighCnt = _intOr(p, 'danmakuHighCount', 300);
    final dmMassCnt = _intOr(p, 'danmakuMassCount', 3000);
    final dmMassDens = _numOr(p, 'danmakuMassDensity', 8.0);
    final isDanmakuHigh =
        (metrics.danmakuDensity >= dmHighDens * dmDensityMult &&
                metrics.danmaku >= dmHighCnt) ||
            (metrics.danmaku >= dmMassCnt &&
                metrics.danmakuDensity >= dmMassDens * dmDensityMult);
    final revMinCnt = _intOr(p, 'reviewDebateMinCount', 300);
    final revMinRatio = _numOr(p, 'reviewDebateMinRatio', 0.0035);
    final revMassCnt = _intOr(p, 'reviewDebateMassCount', 1500);
    final revMassRatio = _numOr(p, 'reviewDebateMassRatio', 0.002);
    final isReviewDebated = (metrics.reviewLikeRatio >= debateRatioThreshold) &&
        ((metrics.review >= revMinCnt && metrics.reviewRatio >= revMinRatio) ||
            (metrics.review >= revMassCnt &&
                metrics.reviewRatio >= revMassRatio));

    final qCtx = <String, Object?>{
      'play': metrics.play,
      'like': metrics.like,
      'favorites': metrics.favorites,
      'danmaku': metrics.danmaku,
      'review': metrics.review,
      'ageDays': metrics.ageDays,
      'durationMinutes': metrics.durationMinutes,
      'likeRatio': metrics.likeRatio,
      'favRatio': metrics.favRatio,
      'favLikeRatio': metrics.favLikeRatio,
      'reviewRatio': metrics.reviewRatio,
      'reviewLikeRatio': metrics.reviewLikeRatio,
      'danmakuDensity': metrics.danmakuDensity,
      'durFactor': metrics.durFactor,
      'playFactor': metrics.playFactor,
      'normLikeRatio': metrics.normLikeRatio,
      'normFavRatio': metrics.normFavRatio,
      'hardcoreMult': hardcoreMult,
      'minFavLikeForNorm': minFavLikeForNorm,
      'debateRatioThreshold': debateRatioThreshold,
      'dmDensityMult': dmDensityMult,
      'isDanmakuHigh': isDanmakuHigh,
      'isReviewDebated': isReviewDebated,
      'isHardcoreZone': isHardcoreZone,
      'isEntZone': isEntZone,
      'hasTutorialIntent': hasTutorialIntent,
    };

    for (final rule in rules.quadrantRules) {
      if (rule.isDefault || evaluateQualityRuleExpr(rule.when, qCtx)) {
        return QualityQuadrant(
          className: rule.className,
          tag: rule.tag,
          desc: rule.desc,
        );
      }
    }
  }

  final play = metrics.play;
  final like = metrics.like;
  final favorites = metrics.favorites;
  final danmaku = metrics.danmaku;
  final review = metrics.review;
  final durationMinutes = metrics.durationMinutes;
  final likeRatio = metrics.likeRatio;
  final favRatio = metrics.favRatio;
  final favLikeRatio = metrics.favLikeRatio;
  final reviewRatio = metrics.reviewRatio;
  final reviewLikeRatio = metrics.reviewLikeRatio;
  final danmakuDensity = metrics.danmakuDensity;
  final normLikeRatio = metrics.normLikeRatio;
  final normFavRatio = metrics.normFavRatio;

  final typename = stat.typename ?? '';
  final combinedText =
      '${evalContext?.title ?? ''} ${evalContext?.tags ?? ''} $typename';
  final hasTutorialIntent = tutorialIntentRe.hasMatch(combinedText);
  final isHardcoreZone =
      typename.isNotEmpty && hardcoreBoostZoneRe.hasMatch(typename);
  final isEntZone = !isHardcoreZone &&
      typename.isNotEmpty &&
      entertainmentZoneRe.hasMatch(typename);

  // 干货门槛微调系数
  double hardcoreMult = 1.0;
  double minFavLikeForNorm = 0.40;
  if (isHardcoreZone || hasTutorialIntent) {
    hardcoreMult = 0.85;
    minFavLikeForNorm = 0.30;
  } else if (isEntZone) {
    hardcoreMult = 1.15;
    minFavLikeForNorm = 0.55;
  }

  // 弹幕与评论热度特征分析
  final debateRatioThreshold =
      (isHardcoreZone || hasTutorialIntent) ? 0.18 : 0.10;
  final dmDensityMult = isEntZone ? 1.15 : 1.0;
  final isDanmakuHigh = (danmakuDensity >= 15 * dmDensityMult &&
          danmaku >= 300) ||
      (danmaku >= 3000 && danmakuDensity >= 8 * dmDensityMult);
  final isReviewDebated = (reviewLikeRatio >= debateRatioThreshold) &&
      ((review >= 300 && reviewRatio >= 0.0035) ||
          (review >= 1500 && reviewRatio >= 0.002));

  // 干货判定
  final isHardcoreMatch = durationMinutes >= 1.5 &&
      ((favLikeRatio >= minFavLikeForNorm &&
              ((play >= 5000 &&
                      normFavRatio >= 0.04 * hardcoreMult &&
                      favorites >= 250) ||
                  (favorites >= 2000 &&
                      normFavRatio >= 0.025 * hardcoreMult))) ||
          (play >= 3000 &&
              favorites >= 120 &&
              favLikeRatio >= 0.75 &&
              normFavRatio >= 0.025 * hardcoreMult));

  // 第一层：冷门置信度保护
  if (play < 3000) {
    if (play >= 1000 &&
        (like >= 150 || favorites >= 80) &&
        (normLikeRatio >= 0.08 || normFavRatio >= 0.045)) {
      return const QualityQuadrant(
        className: 'q-hidden-gem',
        tag: '💎 冷门宝藏',
        desc: '小众高纯度佳品，播放虽少但互动扎实',
      );
    } else {
      return const QualityQuadrant(
        className: 'q-low-sample',
        tag: '🌱 样本较少',
        desc: '数据样本量较少（播放量 < 3000），暂不作定性评级',
      );
    }
  } else if (play >= 3000 &&
      like > 0 &&
      (((durationMinutes <= 15 || durationMinutes == 0) &&
              likeRatio < 0.012 &&
              favRatio < 0.005) ||
          (durationMinutes > 15 && likeRatio < 0.005 && favRatio < 0.002))) {
    return const QualityQuadrant(
      className: 'q-warning',
      tag: '⚠️ 谨慎观看',
      desc: '高播放低评价，含金量较低谨慎点击',
    );
  } else if (durationMinutes >= 1.5 &&
      play >= 20000 &&
      normLikeRatio >= 0.07 &&
      normFavRatio >= 0.035 &&
      like >= 1500 &&
      favorites >= 800) {
    return const QualityQuadrant(
      className: 'q-hall-of-fame',
      tag: '🏆 殿堂神作',
      desc: '殿堂级神作，三连爆满无需犹豫',
    );
  } else if (durationMinutes > 0 &&
      durationMinutes < 1.5 &&
      ((play >= 20000 &&
              like >= 1500 &&
              (likeRatio >= 0.06 || favRatio >= 0.03)) ||
          (play >= 10000 && like >= 1000 && likeRatio >= 0.08) ||
          (like >= 30000 && (likeRatio >= 0.03 || favRatio >= 0.015)))) {
    return const QualityQuadrant(
      className: 'q-viral-short',
      tag: '⚡ 爆款短片',
      desc: '高能快节奏短片，互动爆棚完播极高',
    );
  } else if (play < 20000 &&
      like >= 200 &&
      favorites >= 80 &&
      (normLikeRatio >= 0.08 || normFavRatio >= 0.045)) {
    return const QualityQuadrant(
      className: 'q-hidden-gem',
      tag: '💎 冷门宝藏',
      desc: '小众冷门宝藏，播放虽少但纯度极高',
    );
  } else if (isHardcoreMatch) {
    return const QualityQuadrant(
      className: 'q-hardcore',
      tag: '💡 硬核干货',
      desc: '顶级实用干货，建议立即收藏备用',
    );
  } else if ((play >= 5000 && normLikeRatio >= 0.07 && like >= 400) ||
      (like >= 5000 && normLikeRatio >= 0.045)) {
    return const QualityQuadrant(
      className: 'q-high-reputation',
      tag: '⭐ 高口碑佳作',
      desc: '观众清一色好评，极高品质无踩雷',
    );
  } else if (play >= 10000 &&
      normLikeRatio >= 0.045 &&
      normFavRatio >= 0.022 &&
      like >= 600 &&
      favorites >= 300) {
    return const QualityQuadrant(
      className: 'q-balanced-masterpiece',
      tag: '🏅 综合标杆',
      desc: '赞藏双优全面扎实，六边形无短板综合标杆',
    );
  } else if (isDanmakuHigh && isReviewDebated) {
    return const QualityQuadrant(
      className: 'q-opinion-storm',
      tag: '💥 话题焦点',
      desc: '弹幕刷屏与评论热议齐飞，全网热议/深度探讨话题焦点',
    );
  } else if (isReviewDebated) {
    return const QualityQuadrant(
      className: 'q-heated-debate',
      tag: '💬 激辩热议',
      desc: '评论区高密度交锋对线，观点碰撞引发深度热议',
    );
  } else if (isDanmakuHigh) {
    return const QualityQuadrant(
      className: 'q-danmaku-carnival',
      tag: '🔥 弹幕密集',
      desc: '弹幕密集高频，高能互动、乐子或热议焦点',
    );
  } else {
    return const QualityQuadrant(
      className: 'q-routine',
      tag: '🍀 稳健良作',
      desc: '各项数据均衡扎实，品质稳健可靠',
    );
  }
}

/// 统一视频品质评估入口（严格校验数据完整性）
///
/// 当 `play <= 0` 或 `like / favorites / review` 任一为 `null` 时返回 `null`。
QualityEvaluationResult? evaluateVideoQuality(
  QualityVideoData data, {
  int? nowEpochSeconds,
}) {
  if (!data.hasRequiredStats) return null;
  final metrics = computeQualityMetrics(
    data,
    nowEpochSeconds: nowEpochSeconds,
  );
  final evalCtx = QualityEvalContext(
    title: data.title,
    tags: data.tag,
  );
  final quadrant = getQualityQuadrant(
    data,
    precomputedMetrics: metrics,
    evalContext: evalCtx,
    nowEpochSeconds: nowEpochSeconds,
  );
  if (quadrant == null) return null;
  final scoreDetail = computeScoreBreakdown(
    metrics,
    quadrant.className,
    data.typename ?? '',
    evalCtx,
  );
  return QualityEvaluationResult(
    data: data,
    metrics: metrics,
    quadrant: quadrant,
    scoreDetail: scoreDetail,
  );
}
