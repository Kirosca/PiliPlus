import 'dart:math' as math;

import 'package:PiliPlus/bili_feed/core/bili_quality_rules_config.dart';
import 'package:PiliPlus/bili_feed/model/bili_quality_video_data.dart';

export 'package:PiliPlus/bili_feed/model/bili_quality_video_data.dart';

/// ============================================================================
/// Bilibili 视频品质分类与三层打分引擎
/// 1:1 移植自 bilibili-quality-scoring.js (v3.1.3)，保留全部常量、权重、词条与阈值
/// ============================================================================

const String qualityScoringVersion = '3.1.3';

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

/// 精选高光过滤：在「仅精选」模式下隐藏「稳健良作」与「样本较少」（与 JS L3882 1:1 对齐）
bool isCuratedQualityClass(String className) =>
    className != 'q-routine' && className != 'q-low-sample';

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

  /// 样本不足时不展示参考分
  bool get showScore =>
      quadrant.className != 'q-low-sample' && metrics.play > 0;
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
  BiliQualityRulesConfig? config,
}) {
  final cfg = config ?? activeQualityRulesConfig;
  final mRule = cfg.metrics;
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

  // 时长加权归一化：默认 5 分钟为标准基准时长（durFactor = 1.0），下限 0.4，上限 2.0
  final durFactor = durationMinutes > 0
      ? math.min(
          mRule.durFactorMax,
          math.max(
            mRule.durFactorMin,
            math.sqrt(durationMinutes / mRule.durBaseMinutes),
          ),
        )
      : 1.0;
  // 高播放量稀释修正（默认 5万以下 1.0x，50万 1.20x，500万 1.40x，5000万封顶 1.60x）
  final playFactor = play > mRule.playFactorThreshold
      ? math.min(
          mRule.playFactorMax,
          1.0 +
              mRule.playFactorStep *
                  _log10(play / mRule.playFactorThreshold),
        )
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
String formatTrackWeights(
  String? qualityClass, {
  BiliQualityRulesConfig? config,
}) {
  final tracksRule = (config ?? activeQualityRulesConfig).tracks;
  final track = tracksRule.byClass[qualityClass] ?? tracksRule.defaultTrack;
  final parts = <String>[];
  if (track.like > 0) parts.add('赞${_jsRound(track.like * 100)}%');
  if (track.fav > 0) parts.add('藏${_jsRound(track.fav * 100)}%');
  if (track.dm > 0) parts.add('弹幕${_jsRound(track.dm * 100)}%');
  if (track.review > 0) parts.add('评${_jsRound(track.review * 100)}%');
  final suffix = track.noDurPenalty ? '，无时长惩罚' : '';
  return '${parts.join(' · ')}$suffix';
}

String _fmtNum(double v) {
  if (v >= 10000 && v % 10000 == 0) {
    return '${(v / 10000).round()}万';
  }
  if (v >= 10000 && (v % 1000) == 0) {
    return '${(v / 10000).toStringAsFixed(1)}万';
  }
  if (v == v.roundToDouble()) {
    return v.round().toString();
  }
  return v.toString();
}

String _fmtPct(double ratio) {
  final pct = ratio * 100;
  final s = pct.toStringAsFixed(2);
  if (s.endsWith('.00')) return '${s.substring(0, s.length - 3)}%';
  if (s.endsWith('0')) return '${s.substring(0, s.length - 1)}%';
  return '$s%';
}

String _fmtSecFromMin(double minutes) {
  final sec = (minutes * 60).round();
  return '$sec秒';
}

String _fmtDeltaPct(double mult) {
  final diff = ((mult - 1.0) * 100).round();
  if (diff > 0) return '+$diff%';
  return '$diff%';
}

/// 根据当前生效的规则配置动态生成品级判定门槛说明（随热更新实时同步）
String formatQualityCriteria(
  String className, {
  BiliQualityRulesConfig? config,
}) {
  final q = (config ?? activeQualityRulesConfig).quadrants;
  switch (className) {
    case 'q-hall-of-fame':
      return '时长 ≥ ${_fmtSecFromMin(q.get('hallOfFameMinDuration'))}，且播放 ≥ ${_fmtNum(q.get('hallOfFameMinPlay'))}，'
          '赞播比*权重 ≥ ${_fmtPct(q.get('hallOfFameMinNormLike'))}，藏播比*权重 ≥ ${_fmtPct(q.get('hallOfFameMinNormFav'))}，'
          '赞 ≥ ${_fmtNum(q.get('hallOfFameMinLike'))}，藏 ≥ ${_fmtNum(q.get('hallOfFameMinFav'))}\n'
          '【特点】长篇深度精作，双率断层爆棚，三连拉满的顶峰神作';
    case 'q-hardcore':
      return '时长 ≥ ${_fmtSecFromMin(q.get('hardcoreMinDuration'))}，且 (藏赞比 ≥ ${_fmtPct(q.get('defaultMinFavLike'))} 且 '
          '((播放 ≥ ${_fmtNum(q.get('hardcoreBranch1MinPlay'))} 且 藏播比*权重 ≥ ${_fmtPct(q.get('hardcoreBranch1MinNormFav'))}，藏 ≥ ${_fmtNum(q.get('hardcoreBranch1MinFav'))}) '
          '或 (藏 ≥ ${_fmtNum(q.get('hardcoreBranch2MinFav'))} 且 藏播比*权重 ≥ ${_fmtPct(q.get('hardcoreBranch2MinNormFav'))})) '
          '或 (播放 ≥ ${_fmtNum(q.get('hardcoreBranch3MinPlay'))} 且 藏 ≥ ${_fmtNum(q.get('hardcoreBranch3MinFav'))} 且 '
          '藏赞比 ≥ ${_fmtPct(q.get('hardcoreBranch3MinFavLike'))} 且 藏播比*权重 ≥ ${_fmtPct(q.get('hardcoreBranch3MinNormFav'))}))\n'
          '【特点】收藏转化与藏赞比极高，深度实用干货与知识合集（干货区门槛${_fmtDeltaPct(q.get('hardcoreZoneMult'))}，娱乐区${_fmtDeltaPct(q.get('entZoneMult'))}）';
    case 'q-high-reputation':
      return '(播放 ≥ ${_fmtNum(q.get('highRepB1MinPlay'))} 且 赞播比*权重 ≥ ${_fmtPct(q.get('highRepB1MinNormLike'))}，赞 ≥ ${_fmtNum(q.get('highRepB1MinLike'))}) '
          '或 (赞 ≥ ${_fmtNum(q.get('highRepB2MinLike'))} 且 赞播比*权重 ≥ ${_fmtPct(q.get('highRepB2MinNormLike'))})\n'
          '【特点】观众清一色好评点赞，高认可度优质佳作（时长/播放加权）';
    case 'q-balanced-masterpiece':
      return '播放 ≥ ${_fmtNum(q.get('balancedMinPlay'))} 且 赞播比*权重 ≥ ${_fmtPct(q.get('balancedMinNormLike'))}，'
          '藏播比*权重 ≥ ${_fmtPct(q.get('balancedMinNormFav'))}，赞 ≥ ${_fmtNum(q.get('balancedMinLike'))}，藏 ≥ ${_fmtNum(q.get('balancedMinFav'))}\n'
          '【特点】赞藏双优全面扎实，六边形无短板水准（时长/播放加权）';
    case 'q-hidden-gem':
      final lowMinNormLike = q.get('lowSampleGemMinNormLike');
      final lowMinNormFav = q.get('lowSampleGemMinNormFav');
      final stdMinNormLike = q.get('hiddenGemMinNormLike');
      final stdMinNormFav = q.get('hiddenGemMinNormFav');
      final lowBranch =
          '${_fmtNum(q.get('lowSampleGemMinPlay'))} ≤ 播放 < ${_fmtNum(q.get('lowSampleMaxPlay'))} 且 '
          '(赞 ≥ ${_fmtNum(q.get('lowSampleGemMinLike'))} 或 藏 ≥ ${_fmtNum(q.get('lowSampleGemMinFav'))})';
      final stdBranch =
          '${_fmtNum(q.get('lowSampleMaxPlay'))} ≤ 播放 < ${_fmtNum(q.get('hiddenGemMaxPlay'))} 且 '
          '赞 ≥ ${_fmtNum(q.get('hiddenGemMinLike'))}，藏 ≥ ${_fmtNum(q.get('hiddenGemMinFav'))}';
      final sameRatioThresholds =
          lowMinNormLike == stdMinNormLike && lowMinNormFav == stdMinNormFav;
      final condition = sameRatioThresholds
          ? '(($lowBranch) 或 ($stdBranch))，'
                '且 (赞播比*权重 ≥ ${_fmtPct(stdMinNormLike)} 或 藏播比*权重 ≥ ${_fmtPct(stdMinNormFav)})'
          : '($lowBranch 且 (赞播比*权重 ≥ ${_fmtPct(lowMinNormLike)} 或 藏播比*权重 ≥ ${_fmtPct(lowMinNormFav)})) '
                '或 ($stdBranch 且 (赞播比*权重 ≥ ${_fmtPct(stdMinNormLike)} 或 藏播比*权重 ≥ ${_fmtPct(stdMinNormFav)}))';
      return '$condition\n'
          '【特点】中小样本下的极高纯度遗珠，小众高分佳作（时长/播放加权）';
    case 'q-routine':
      return '播放 ≥ ${_fmtNum(q.get('lowSampleMaxPlay'))}，且未触碰避坑线 '
          '(≤${_fmtNum(q.get('warningShortMaxDuration'))}分需赞播比≥${_fmtPct(q.get('warningShortMaxLikeRatio'))}或藏播比≥${_fmtPct(q.get('warningShortMaxFavRatio'))}；'
          '>${_fmtNum(q.get('warningShortMaxDuration'))}分需赞播比≥${_fmtPct(q.get('warningLongMaxLikeRatio'))}或藏播比≥${_fmtPct(q.get('warningLongMaxFavRatio'))})，各项数据平稳均衡\n'
          '【特点】品质可靠健康，内容扎实的中流砥柱良品';
    case 'q-opinion-storm':
      return '弹幕密集 (密度≥${_fmtNum(q.get('danmakuHighDensity'))}条/分且弹幕≥${_fmtNum(q.get('danmakuHighCount'))}，'
          '或弹幕≥${_fmtNum(q.get('danmakuUltraCount'))}且密度≥${_fmtNum(q.get('danmakuUltraDensity'))}；娱乐区${_fmtDeltaPct(q.get('entDmDensityMult'))}) '
          '且 评赞比 ≥ ${_fmtPct(q.get('debateRatioDefault'))} (干货/教程向 ≥ ${_fmtPct(q.get('debateRatioHardcore'))})\n'
          '【特点】弹幕刷屏与评论热议齐飞，全网热议/深度探讨';
    case 'q-heated-debate':
      return '评赞比 ≥ ${_fmtPct(q.get('debateRatioDefault'))} (干货/教程向 ≥ ${_fmtPct(q.get('debateRatioHardcore'))}) 且 评论绝对量大 '
          '(评≥${_fmtNum(q.get('debateMinReview'))}且评播比≥${_fmtPct(q.get('debateMinReviewRatio'))} 或 '
          '评≥${_fmtNum(q.get('debateHighReview'))}且评播比≥${_fmtPct(q.get('debateHighReviewRatio'))})\n'
          '【特点】长篇评论密集对线，观点激烈深度碰撞';
    case 'q-danmaku-carnival':
      return '弹幕密度 ≥ ${_fmtNum(q.get('danmakuHighDensity'))}条/分 且 弹幕 ≥ ${_fmtNum(q.get('danmakuHighCount'))}，'
          '或 弹幕总量 ≥ ${_fmtNum(q.get('danmakuUltraCount'))} 且密度 ≥ ${_fmtNum(q.get('danmakuUltraDensity'))}条/分'
          '（娱乐分区密度门槛调整 ${_fmtDeltaPct(q.get('entDmDensityMult'))}）\n'
          '【特点】弹幕高频如潮，高能互动、笑点或名场面聚集';
    case 'q-viral-short':
      return '时长 < ${_fmtSecFromMin(q.get('viralShortMaxDuration'))}，且 '
          '(播放 ≥ ${_fmtNum(q.get('viralShortB1MinPlay'))} 且 赞 ≥ ${_fmtNum(q.get('viralShortB1MinLike'))}，赞播比 ≥ ${_fmtPct(q.get('viralShortB1MinLikeRatio'))} 或 藏播比 ≥ ${_fmtPct(q.get('viralShortB1MinFavRatio'))}) '
          '或 (播放 ≥ ${_fmtNum(q.get('viralShortB2MinPlay'))} 且 赞 ≥ ${_fmtNum(q.get('viralShortB2MinLike'))} 且 赞播比 ≥ ${_fmtPct(q.get('viralShortB2MinLikeRatio'))}) '
          '或 (赞 ≥ ${_fmtNum(q.get('viralShortB3MinLike'))} 且 (赞播比 ≥ ${_fmtPct(q.get('viralShortB3MinLikeRatio'))} 或 藏播比 ≥ ${_fmtPct(q.get('viralShortB3MinFavRatio'))}))\n'
          '【特点】高能快节奏短片，完播互动极高，爆款短视频精选';
    case 'q-warning':
      return '播放 ≥ ${_fmtNum(q.get('lowSampleMaxPlay'))} 但赞播比与藏播比同时低于避坑线'
          '（≤${_fmtNum(q.get('warningShortMaxDuration'))}分：赞<${_fmtPct(q.get('warningShortMaxLikeRatio'))} 且 藏<${_fmtPct(q.get('warningShortMaxFavRatio'))}；'
          '>${_fmtNum(q.get('warningShortMaxDuration'))}分：赞<${_fmtPct(q.get('warningLongMaxLikeRatio'))} 且 藏<${_fmtPct(q.get('warningLongMaxFavRatio'))}），'
          '提示高播放低口碑、含金量偏低。';
    case 'q-low-sample':
      return '播放量 < ${_fmtNum(q.get('lowSampleMaxPlay'))}（未触发极小样本破格冷门宝藏）\n'
          '【特点】早期冷门或新发视频，样本量较少暂不作定性评级';
    default:
      for (final opt in qualityFilterOptions) {
        if (opt.key == className) return opt.criteria;
      }
      return '';
  }
}

/// 4. 按杀戮尖塔式三层模型计算完整评分明细（对应 JS `computeScoreBreakdown`）
QualityScoreDetail computeScoreBreakdown(
  QualityMetrics metrics,
  String qualityClass, [
  String typename = '',
  QualityEvalContext? evalContext,
  BiliQualityRulesConfig? config,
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
  final cfg = config ?? activeQualityRulesConfig;
  final tracksRule = cfg.tracks;
  final zonesRule = cfg.zones;
  final sm = cfg.scoreModel;
  final br = cfg.bonuses;

  HealthScoreTrack track =
      tracksRule.byClass[qualityClass] ?? tracksRule.defaultTrack;
  final band =
      cfg.tierBands[qualityClass] ??
      cfg.tierBands['q-routine'] ??
      scoreTierBands['q-routine']!;
  final isHardcoreZone =
      typename.isNotEmpty && zonesRule.hardcoreBoost.hasMatch(typename);
  final isEntZone = !isHardcoreZone &&
      typename.isNotEmpty &&
      zonesRule.entertainment.hasMatch(typename);

  // 干货倾向分区在使用默认赛道时，将 10% 弹幕权重让渡给收藏
  if (identical(track, tracksRule.defaultTrack) && isHardcoreZone) {
    track = tracksRule.hardcoreZoneDefault;
  }
  final effectiveDur =
      (track.noDurPenalty || track.noBonus) ? 1.0 : metrics.durFactor;
  final effectivePlay = track.noBonus ? 1.0 : metrics.playFactor;

  // 贝叶斯/拉普拉斯平滑
  final smoothPlay = metrics.play + sm.smoothPlayPrior;
  final smoothLikeRatio =
      ((metrics.like + sm.smoothLikePrior) / smoothPlay) *
      effectiveDur *
      effectivePlay;
  final smoothFavRatio =
      ((metrics.favorites + sm.smoothFavPrior) / smoothPlay) *
      effectiveDur *
      effectivePlay;

  // 指数饱和函数 1 - exp(-x / k)
  final likeScore = 100.0 * (1.0 - math.exp(-smoothLikeRatio / sm.likeSatK));
  final favScore = 100.0 * (1.0 - math.exp(-smoothFavRatio / sm.favSatK));
  final dmScore = 100.0 * (1.0 - math.exp(-metrics.danmakuDensity / sm.dmSatK));
  final reviewScore =
      100.0 * (1.0 - math.exp(-metrics.reviewRatio / sm.reviewSatK));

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
  final curvedPerf = band.base >= sm.highBaseThreshold
      ? math.pow(stretchedPerf, sm.highBaseGamma).toDouble()
      : math.pow(stretchedPerf, sm.lowBaseGamma).toDouble();
  final floatScore = _jsRound(curvedPerf * band.floatMax);

  final bonuses = <QualityBonus>[];
  if (!track.noBonus && qualityClass != 'q-low-sample') {
    final rTriple = br.rule('tripleFull');
    if (metrics.likeRatio >= rTriple.numParam('minLikeRatio', 0.10) &&
        metrics.favRatio >= rTriple.numParam('minFavRatio', 0.05)) {
      bonuses.add(QualityBonus(label: '🔥 三连拉满', delta: rTriple.delta));
    }
    final rTopRep = br.rule('topReputation');
    if (metrics.likeRatio >= rTopRep.numParam('minLikeRatio', 0.15) &&
        metrics.like >= rTopRep.numParam('minLike', 1000)) {
      bonuses.add(QualityBonus(label: '🌟 极致口碑', delta: rTopRep.delta));
    }
    final rTopFav = br.rule('topFavRatio');
    if (metrics.favRatio >= rTopFav.numParam('minFavRatio', 0.08) &&
        metrics.favorites >= rTopFav.numParam('minFavorites', 300)) {
      bonuses.add(QualityBonus(label: '📌 极高藏播', delta: rTopFav.delta));
    }
    final rTreasured = br.rule('treasuredGuide');
    final rPurity = br.rule('highPurity');
    if (metrics.favLikeRatio >= rTreasured.numParam('minFavLikeRatio', 1.20) &&
        metrics.favorites >= rTreasured.numParam('minFavorites', 500)) {
      bonuses.add(QualityBonus(label: '📚 压箱宝典', delta: rTreasured.delta));
    } else if (metrics.favLikeRatio >=
            rPurity.numParam('minFavLikeRatio', 0.90) &&
        metrics.favorites >= rPurity.numParam('minFavorites', 300)) {
      bonuses.add(QualityBonus(label: '💎 纯度极高', delta: rPurity.delta));
    }
    final playLikeRatio = metrics.likeRatio * effectivePlay;
    final playFavRatio = metrics.favRatio * effectivePlay;
    final rPhenom = br.rule('phenomenal');
    final rMillion = br.rule('millionStable');
    final isPhenomenal =
        metrics.play >= rPhenom.numParam('minPlay', 3000000) &&
        playLikeRatio >= rPhenom.numParam('minPlayLikeRatio', 0.05) &&
        playFavRatio >= rPhenom.numParam('minPlayFavRatio', 0.025);
    if (isPhenomenal) {
      bonuses.add(QualityBonus(label: '👑 现象级破圈', delta: rPhenom.delta));
    } else if (metrics.play >= rMillion.numParam('minPlay', 1000000) &&
        playLikeRatio >= rMillion.numParam('minPlayLikeRatio', 0.05)) {
      bonuses.add(QualityBonus(label: '🌊 百万不稀释', delta: rMillion.delta));
    }
    final rEpic = br.rule('epicLength');
    final rLongHc = br.rule('longHardcore');
    final rShort = br.rule('shortPunchy');
    if (metrics.durationMinutes >= rEpic.numParam('minDuration', 45) &&
        metrics.normLikeRatio >= rEpic.numParam('minNormLikeRatio', 0.04)) {
      bonuses.add(QualityBonus(label: '🎬 超长精作', delta: rEpic.delta));
    } else if (metrics.durationMinutes >= rLongHc.numParam('minDuration', 20) &&
        metrics.normLikeRatio >= rLongHc.numParam('minNormLikeRatio', 0.05)) {
      bonuses.add(QualityBonus(label: '⏱️ 长篇硬核', delta: rLongHc.delta));
    } else if (metrics.durationMinutes > 0 &&
        metrics.durationMinutes <= rShort.numParam('maxDuration', 2) &&
        metrics.likeRatio >= rShort.numParam('minLikeRatio', 0.10) &&
        metrics.favRatio >= rShort.numParam('minFavRatio', 0.04)) {
      bonuses.add(QualityBonus(label: '⚡ 短小精悍', delta: rShort.delta));
    }
    final rSeries = br.rule('seriesCollection');
    if (metrics.durationMinutes >= rSeries.numParam('minDuration', 15) &&
        metrics.favLikeRatio >= rSeries.numParam('minFavLikeRatio', 0.5) &&
        zonesRule.seriesIntent.hasMatch(evalContext?.title ?? '')) {
      bonuses.add(QualityBonus(label: '📑 系统合集', delta: rSeries.delta));
    }
    final rHex = br.rule('hexagonBalanced');
    if (metrics.likeRatio >= rHex.numParam('minLikeRatio', 0.05) &&
        metrics.favRatio >= rHex.numParam('minFavRatio', 0.025) &&
        metrics.danmakuDensity >= rHex.numParam('minDanmakuDensity', 8) &&
        metrics.reviewRatio >= rHex.numParam('minReviewRatio', 0.002)) {
      bonuses.add(QualityBonus(label: '⚖️ 六边形平衡', delta: rHex.delta));
    }
    final rDmBurst = br.rule('danmakuBurst');
    final rQuiet = br.rule('quietEnjoy');
    if (metrics.danmakuDensity >= rDmBurst.numParam('minDanmakuDensity', 30) &&
        metrics.danmaku >= rDmBurst.numParam('minDanmaku', 500)) {
      bonuses.add(QualityBonus(label: '💬 满屏名场面', delta: rDmBurst.delta));
    } else if (metrics.durationMinutes >= rQuiet.numParam('minDuration', 3) &&
        metrics.danmakuDensity < rQuiet.numParam('maxDanmakuDensity', 0.5) &&
        metrics.likeRatio >= rQuiet.numParam('minLikeRatio', 0.06)) {
      bonuses.add(QualityBonus(label: '🔇 静默纯享', delta: rQuiet.delta));
    }
    final rHotCmt = br.rule('hotComments');
    final rDeepRes = br.rule('deepResonance');
    if (metrics.review >= rHotCmt.numParam('minReview', 2000) &&
        metrics.likeRatio >= rHotCmt.numParam('minLikeRatio', 0.04) &&
        metrics.reviewLikeRatio >=
            rHotCmt.numParam('minReviewLikeRatio', 0.02) &&
        metrics.reviewLikeRatio <=
            rHotCmt.numParam('maxReviewLikeRatio', 0.15)) {
      bonuses.add(QualityBonus(label: '💬 热评如潮', delta: rHotCmt.delta));
    } else if (metrics.review >= rDeepRes.numParam('minReview', 500) &&
        metrics.likeRatio >= rDeepRes.numParam('minLikeRatio', 0.05) &&
        metrics.reviewLikeRatio >=
            rDeepRes.numParam('minReviewLikeRatio', 0.02) &&
        metrics.reviewLikeRatio <=
            rDeepRes.numParam('maxReviewLikeRatio', 0.12)) {
      bonuses.add(QualityBonus(label: '🗣️ 深度共鸣', delta: rDeepRes.delta));
    }
    final rThreeYr = br.rule('threeYearClassic');
    final rEvergreen = br.rule('evergreen');
    final rCooldown = br.rule('newVideoCooldown');
    if (metrics.ageDays >= rThreeYr.numParam('minAgeDays', 1095) &&
        (playLikeRatio >= rThreeYr.numParam('minPlayLikeRatio', 0.05) ||
            playFavRatio >= rThreeYr.numParam('minPlayFavRatio', 0.03))) {
      bonuses.add(QualityBonus(label: '🏛️ 三年经典', delta: rThreeYr.delta));
    } else if (metrics.ageDays >= rEvergreen.numParam('minAgeDays', 365) &&
        (playLikeRatio >= rEvergreen.numParam('minPlayLikeRatio', 0.05) ||
            playFavRatio >= rEvergreen.numParam('minPlayFavRatio', 0.03))) {
      bonuses.add(QualityBonus(label: '🏛️ 跨年长青', delta: rEvergreen.delta));
    } else if (metrics.ageDays >= 0 &&
        metrics.ageDays < rCooldown.numParam('maxAgeDays', 2) &&
        band.base >= rCooldown.numParam('minBase', 50)) {
      bonuses.add(QualityBonus(label: '⏳ 新片冷静', delta: rCooldown.delta));
    }
    final rClickbait = br.rule('clickbaitAlert');
    if (metrics.play >= rClickbait.numParam('minPlay', 100000) &&
        metrics.likeRatio < rClickbait.numParam('maxLikeRatio', 0.015) &&
        metrics.favRatio < rClickbait.numParam('maxFavRatio', 0.008)) {
      bonuses.add(QualityBonus(label: '🕳️ 标题党预警', delta: rClickbait.delta));
    }
    final rControv = br.rule('controversy');
    if (!isHardcoreZone &&
        metrics.reviewLikeRatio >=
            rControv.numParam('minReviewLikeRatio', 0.20) &&
        metrics.review >= rControv.numParam('minReview', 300)) {
      bonuses.add(QualityBonus(label: '⚔️ 争议高发', delta: rControv.delta));
    }
    final rLongQuiet = br.rule('longQuiet');
    if (!isHardcoreZone &&
        metrics.durationMinutes >= rLongQuiet.numParam('minDuration', 10) &&
        metrics.danmaku < rLongQuiet.numParam('maxDanmaku', 10) &&
        metrics.play >= rLongQuiet.numParam('minPlay', 10000)) {
      bonuses.add(QualityBonus(label: '🤖 长篇冷清', delta: rLongQuiet.delta));
    }
    if (isHardcoreZone) {
      bonuses.add(
        QualityBonus(
          label: '📂 干货分区',
          delta: br.rule('hardcoreZoneBonus').delta,
        ),
      );
    } else if (isEntZone &&
        qualityClass != 'q-hall-of-fame' &&
        !isPhenomenal) {
      bonuses.add(
        QualityBonus(
          label: '🎈 娱乐微调',
          delta: br.rule('entZoneAdjust').delta,
        ),
      );
    }
    final rFlat = br.rule('routineFlat');
    if (qualityClass == 'q-routine' &&
        metrics.likeRatio < rFlat.numParam('maxLikeRatio', 0.02) &&
        metrics.favRatio < rFlat.numParam('maxFavRatio', 0.01)) {
      bonuses.add(QualityBonus(label: '📉 互动平淡', delta: rFlat.delta));
    }
  }

  int rawBonusTotal = 0;
  for (final b in bonuses) {
    rawBonusTotal += b.delta;
  }
  final bonusTotal = math.min(sm.maxBonusTotal, rawBonusTotal);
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
  BiliQualityRulesConfig? config,
}) {
  final cfg = config ?? activeQualityRulesConfig;
  final q = cfg.quadrants;
  final zonesRule = cfg.zones;
  final metrics = precomputedMetrics ??
      computeQualityMetrics(
        stat,
        nowEpochSeconds: nowEpochSeconds,
        config: cfg,
      );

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
  final hasTutorialIntent = zonesRule.tutorialIntent.hasMatch(combinedText);
  final isHardcoreZone =
      typename.isNotEmpty && zonesRule.hardcoreBoost.hasMatch(typename);
  final isEntZone = !isHardcoreZone &&
      typename.isNotEmpty &&
      zonesRule.entertainment.hasMatch(typename);

  // 干货门槛微调系数
  double hardcoreMult = 1.0;
  double minFavLikeForNorm = q.get('defaultMinFavLike');
  if (isHardcoreZone || hasTutorialIntent) {
    hardcoreMult = q.get('hardcoreZoneMult');
    minFavLikeForNorm = q.get('hardcoreZoneMinFavLike');
  } else if (isEntZone) {
    hardcoreMult = q.get('entZoneMult');
    minFavLikeForNorm = q.get('entZoneMinFavLike');
  }

  // 弹幕与评论热度特征分析
  final debateRatioThreshold = (isHardcoreZone || hasTutorialIntent)
      ? q.get('debateRatioHardcore')
      : q.get('debateRatioDefault');
  final dmDensityMult = isEntZone ? q.get('entDmDensityMult') : 1.0;
  final isDanmakuHigh =
      (danmakuDensity >= q.get('danmakuHighDensity') * dmDensityMult &&
          danmaku >= q.get('danmakuHighCount')) ||
      (danmaku >= q.get('danmakuUltraCount') &&
          danmakuDensity >= q.get('danmakuUltraDensity') * dmDensityMult);
  final isReviewDebated =
      (reviewLikeRatio >= debateRatioThreshold) &&
      ((review >= q.get('debateMinReview') &&
              reviewRatio >= q.get('debateMinReviewRatio')) ||
          (review >= q.get('debateHighReview') &&
              reviewRatio >= q.get('debateHighReviewRatio')));

  // 干货判定
  final isHardcoreMatch =
      durationMinutes >= q.get('hardcoreMinDuration') &&
      ((favLikeRatio >= minFavLikeForNorm &&
              ((play >= q.get('hardcoreBranch1MinPlay') &&
                      normFavRatio >=
                          q.get('hardcoreBranch1MinNormFav') * hardcoreMult &&
                      favorites >= q.get('hardcoreBranch1MinFav')) ||
                  (favorites >= q.get('hardcoreBranch2MinFav') &&
                      normFavRatio >=
                          q.get('hardcoreBranch2MinNormFav') *
                              hardcoreMult))) ||
          (play >= q.get('hardcoreBranch3MinPlay') &&
              favorites >= q.get('hardcoreBranch3MinFav') &&
              favLikeRatio >= q.get('hardcoreBranch3MinFavLike') &&
              normFavRatio >=
                  q.get('hardcoreBranch3MinNormFav') * hardcoreMult));

  // 第一层：冷门置信度保护
  if (play < q.get('lowSampleMaxPlay')) {
    if (play >= q.get('lowSampleGemMinPlay') &&
        (like >= q.get('lowSampleGemMinLike') ||
            favorites >= q.get('lowSampleGemMinFav')) &&
        (normLikeRatio >= q.get('lowSampleGemMinNormLike') ||
            normFavRatio >= q.get('lowSampleGemMinNormFav'))) {
      return const QualityQuadrant(
        className: 'q-hidden-gem',
        tag: '💎 冷门宝藏',
        desc: '小众高纯度佳品，播放虽少但互动扎实',
      );
    } else {
      return QualityQuadrant(
        className: 'q-low-sample',
        tag: '🌱 样本较少',
        desc: '数据样本量较少（播放量 < ${_fmtNum(q.get('lowSampleMaxPlay'))}），暂不作定性评级',
      );
    }
  } else if (play >= q.get('lowSampleMaxPlay') &&
      like > 0 &&
      (((durationMinutes <= q.get('warningShortMaxDuration') ||
                  durationMinutes == 0) &&
              likeRatio < q.get('warningShortMaxLikeRatio') &&
              favRatio < q.get('warningShortMaxFavRatio')) ||
          (durationMinutes > q.get('warningShortMaxDuration') &&
              likeRatio < q.get('warningLongMaxLikeRatio') &&
              favRatio < q.get('warningLongMaxFavRatio')))) {
    return const QualityQuadrant(
      className: 'q-warning',
      tag: '⚠️ 谨慎观看',
      desc: '高播放低评价，含金量较低谨慎点击',
    );
  } else if (durationMinutes >= q.get('hallOfFameMinDuration') &&
      play >= q.get('hallOfFameMinPlay') &&
      normLikeRatio >= q.get('hallOfFameMinNormLike') &&
      normFavRatio >= q.get('hallOfFameMinNormFav') &&
      like >= q.get('hallOfFameMinLike') &&
      favorites >= q.get('hallOfFameMinFav')) {
    return const QualityQuadrant(
      className: 'q-hall-of-fame',
      tag: '🏆 殿堂神作',
      desc: '殿堂级神作，三连爆满无需犹豫',
    );
  } else if (durationMinutes > 0 &&
      durationMinutes < q.get('viralShortMaxDuration') &&
      ((play >= q.get('viralShortB1MinPlay') &&
              like >= q.get('viralShortB1MinLike') &&
              (likeRatio >= q.get('viralShortB1MinLikeRatio') ||
                  favRatio >= q.get('viralShortB1MinFavRatio'))) ||
          (play >= q.get('viralShortB2MinPlay') &&
              like >= q.get('viralShortB2MinLike') &&
              likeRatio >= q.get('viralShortB2MinLikeRatio')) ||
          (like >= q.get('viralShortB3MinLike') &&
              (likeRatio >= q.get('viralShortB3MinLikeRatio') ||
                  favRatio >= q.get('viralShortB3MinFavRatio'))))) {
    return const QualityQuadrant(
      className: 'q-viral-short',
      tag: '⚡ 爆款短片',
      desc: '高能快节奏短片，互动爆棚完播极高',
    );
  } else if (play < q.get('hiddenGemMaxPlay') &&
      like >= q.get('hiddenGemMinLike') &&
      favorites >= q.get('hiddenGemMinFav') &&
      (normLikeRatio >= q.get('hiddenGemMinNormLike') ||
          normFavRatio >= q.get('hiddenGemMinNormFav'))) {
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
  } else if ((play >= q.get('highRepB1MinPlay') &&
          normLikeRatio >= q.get('highRepB1MinNormLike') &&
          like >= q.get('highRepB1MinLike')) ||
      (like >= q.get('highRepB2MinLike') &&
          normLikeRatio >= q.get('highRepB2MinNormLike'))) {
    return const QualityQuadrant(
      className: 'q-high-reputation',
      tag: '⭐ 高口碑佳作',
      desc: '观众清一色好评，极高品质无踩雷',
    );
  } else if (play >= q.get('balancedMinPlay') &&
      normLikeRatio >= q.get('balancedMinNormLike') &&
      normFavRatio >= q.get('balancedMinNormFav') &&
      like >= q.get('balancedMinLike') &&
      favorites >= q.get('balancedMinFav')) {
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
  BiliQualityRulesConfig? config,
}) {
  if (!data.hasRequiredStats) return null;
  final cfg = config ?? activeQualityRulesConfig;
  final metrics = computeQualityMetrics(
    data,
    nowEpochSeconds: nowEpochSeconds,
    config: cfg,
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
    config: cfg,
  );
  if (quadrant == null) return null;
  final scoreDetail = computeScoreBreakdown(
    metrics,
    quadrant.className,
    data.typename ?? '',
    evalCtx,
    cfg,
  );
  return QualityEvaluationResult(
    data: data,
    metrics: metrics,
    quadrant: quadrant,
    scoreDetail: scoreDetail,
  );
}
