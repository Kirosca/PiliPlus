import 'package:PiliPlus/bili_feed/model/bili_feed_channel.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_rule.dart';
import 'package:PiliPlus/models/common/search/video_search_type.dart';

/// 预设频道模板分类
enum BiliFeedPresetCategory {
  techHumanities('科技人文'),
  gamingEnt('游戏娱乐'),
  lifeConsume('生活消费'),
  learnGrow('学习成长');

  final String label;
  const BiliFeedPresetCategory(this.label);
}

/// 选推预设频道模板定义
class BiliFeedPresetTemplate {
  final String id;
  final String name;
  final String description;
  final BiliFeedPresetCategory category;
  final List<String> keywords;
  final bool onlyCuratedQuality;
  final VideoPubTimeType pubTimeType;
  final VideoDurationType durationType;
  final VideoZoneType zoneType;

  const BiliFeedPresetTemplate({
    required this.id,
    required this.name,
    required this.description,
    required this.category,
    required this.keywords,
    this.onlyCuratedQuality = true,
    this.pubTimeType = VideoPubTimeType.all,
    this.durationType = VideoDurationType.all,
    this.zoneType = VideoZoneType.all,
  });

  /// 供 UI 展示的预设筛选摘要标签
  List<String> get filterBadges => [
    if (onlyCuratedQuality) '仅精选',
    if (zoneType != VideoZoneType.all) '${zoneType.label}区',
    if (durationType != VideoDurationType.all) durationType.label,
    if (pubTimeType != VideoPubTimeType.all) pubTimeType.label,
  ];

  /// 生成可直接持久化的频道配置对象
  BiliFeedChannel buildChannel({
    required String id,
    required int order,
  }) {
    return BiliFeedChannel(
      id: id,
      name: name,
      enabled: true,
      order: order,
      useFilterSyntax: true,
      onlyCuratedQuality: onlyCuratedQuality,
      pubTimeTypeName: pubTimeType == VideoPubTimeType.all
          ? null
          : pubTimeType.name,
      durationTypeName: durationType == VideoDurationType.all
          ? null
          : durationType.name,
      zoneTypeName: zoneType == VideoZoneType.all ? null : zoneType.name,
    );
  }

  /// 生成该模板对应的初始规则列表
  List<BiliFeedRule> buildRules(String channelId) {
    return [
      for (int i = 0; i < keywords.length; i++)
        BiliFeedRule(
          id: 'preset_${channelId}_${id}_$i',
          keyword: keywords[i],
          enabled: true,
          order: i,
        ),
    ];
  }
}

/// 内置 20 套开箱即用的高质量选推预设频道模板
const List<BiliFeedPresetTemplate> biliFeedPresetTemplates = [
  // 一、科技人文（原版 8 套，保持原规则与筛选不变）
  BiliFeedPresetTemplate(
    id: 'hardcore_science',
    name: '硬核科普',
    description: '深度科学原理、趣味实验与硬核知识讲解，过滤低质盘点',
    category: BiliFeedPresetCategory.techHumanities,
    keywords: [
      '科普 原理 -盘点',
      '科学 实验',
      '物理 | 化学 | 生物 讲解',
      '深度 科普',
    ],
    zoneType: VideoZoneType.knowledge,
  ),
  BiliFeedPresetTemplate(
    id: 'ai_frontier',
    name: 'AI前沿',
    description: '大模型、Agent 工作流实测与开源 AI 工具，排除卖课培训',
    category: BiliFeedPresetCategory.techHumanities,
    keywords: [
      'AI | 大模型 实测 -卖课 -培训',
      'Agent | 工作流 实战',
      '开源 AI 工具',
      'Claude | Gemini | GPT 深度',
    ],
    pubTimeType: VideoPubTimeType.halfYear,
    zoneType: VideoZoneType.tech,
  ),
  BiliFeedPresetTemplate(
    id: 'tech_review',
    name: '数码评测',
    description: '相机、手机、外设与硬件长期体验横评，过滤纯开箱水视频',
    category: BiliFeedPresetCategory.techHumanities,
    keywords: [
      '深度评测 | 长期体验 -开箱',
      '相机 | 手机 实测',
      '显示器 | 耳机 横评',
      '硬件 | 装机 实测',
    ],
    durationType: VideoDurationType.halfHour,
    zoneType: VideoZoneType.tech,
  ),
  BiliFeedPresetTemplate(
    id: 'film_critique',
    name: '高分影评',
    description: '拉片拆解、视听语言与深度影视解析，屏蔽速看解说',
    category: BiliFeedPresetCategory.techHumanities,
    keywords: [
      '深度解析 电影 -一口气看完 -几分钟看完',
      '拉片 | 视听语言',
      '影评 | 剧评 深度',
    ],
    zoneType: VideoZoneType.cinephile,
  ),
  BiliFeedPresetTemplate(
    id: 'history_humanities',
    name: '历史人文',
    description: '历史深度考据、经济社科剖析与哲学心理学讲解',
    category: BiliFeedPresetCategory.techHumanities,
    keywords: [
      '历史 深度 -野史',
      '经济 | 社会 剖析',
      '哲学 | 心理学 讲解',
    ],
    zoneType: VideoZoneType.knowledge,
  ),
  BiliFeedPresetTemplate(
    id: 'coding_dev',
    name: '编程开发',
    description: '架构源码解析、工程化实战与独立开发复盘，排除培训广告',
    category: BiliFeedPresetCategory.techHumanities,
    keywords: [
      '架构 | 源码 解析 -卖课 -培训班',
      '工程化 | 全栈 实战',
      '独立开发 复盘',
      '开源 项目 实战',
    ],
    zoneType: VideoZoneType.tech,
  ),
  BiliFeedPresetTemplate(
    id: 'documentary',
    name: '纪录片',
    description: '高分自然地理与人文社会纪录片精选',
    category: BiliFeedPresetCategory.techHumanities,
    keywords: [
      'BBC | NHK 纪录片',
      '自然 | 地理 纪录片',
      '人文 | 社会 纪录片',
    ],
    zoneType: VideoZoneType.documentary,
  ),
  BiliFeedPresetTemplate(
    id: 'productivity_tools',
    name: '效率工具',
    description: '生产力软件、知识管理与自动化脚本实战教程',
    category: BiliFeedPresetCategory.techHumanities,
    keywords: [
      '效率 工具 工作流 -广告',
      'Obsidian | Notion 实战',
      '自动化 脚本 教程',
    ],
  ),

  // 二、游戏娱乐
  BiliFeedPresetTemplate(
    id: 'game_picks',
    name: '游戏精选',
    description: '单机主机与 Steam 独立游戏推荐、实测评测与实用攻略',
    category: BiliFeedPresetCategory.gamingEnt,
    keywords: [
      '单机游戏 | #单机游戏 -广告',
      'Steam 推荐 | #Steam',
      '游戏评测 | #游戏杂谈 -抽卡',
      '游戏攻略 | #游戏攻略',
    ],
    zoneType: VideoZoneType.game,
  ),
  BiliFeedPresetTemplate(
    id: 'anime_picks',
    name: '番剧漫评',
    description: '新番导视、高口碑补番推荐、国创与深度动漫杂谈',
    category: BiliFeedPresetCategory.gamingEnt,
    keywords: [
      '新番 | #新番导视',
      '番剧推荐 | #补番推荐',
      '动漫杂谈 | #动漫杂谈 -一口气看完',
      '国创 | #国产动画',
    ],
    zoneType: VideoZoneType.douga,
  ),
  BiliFeedPresetTemplate(
    id: 'music_playlist',
    name: '音乐歌单',
    description: '学习工作 BGM、宝藏歌单、音乐现场与高口碑翻唱',
    category: BiliFeedPresetCategory.gamingEnt,
    keywords: [
      '学习BGM | #纯音乐',
      '歌单 | #歌单',
      '音乐现场 | #音乐现场',
      '翻唱 | #翻唱',
    ],
    zoneType: VideoZoneType.music,
  ),
  BiliFeedPresetTemplate(
    id: 'meal_companion',
    name: '电子榨菜',
    description: '高口碑下饭视频、趣味整活与轻松中长搞笑内容',
    category: BiliFeedPresetCategory.gamingEnt,
    keywords: [
      '电子榨菜 | #电子榨菜',
      '下饭 | #下饭视频',
      '整活 | #整活',
      '搞笑 | #搞笑',
    ],
    durationType: VideoDurationType.halfHour,
  ),

  // 三、生活消费
  BiliFeedPresetTemplate(
    id: 'authentic_food',
    name: '地道美食',
    description: '家常菜、懒人食谱、美食制作教程与真实探店，过滤吃播',
    category: BiliFeedPresetCategory.lifeConsume,
    keywords: [
      '家常菜 | #家常菜 -吃播 -大胃王',
      '美食教程 | #美食制作 -吃播',
      '食谱 | #懒人食谱 -吃播',
      '探店 | #美食探店 -大胃王',
    ],
    zoneType: VideoZoneType.food,
  ),
  BiliFeedPresetTemplate(
    id: 'home_appliance',
    name: '家居家电',
    description: '家电横评、装修避坑、租房改造与实用家居好物',
    category: BiliFeedPresetCategory.lifeConsume,
    keywords: [
      '家电测评 | #家电',
      '装修 避坑 | #装修',
      '租房改造 | #租房',
      '好物推荐 | #家居好物 -广告',
    ],
    zoneType: VideoZoneType.life,
  ),
  BiliFeedPresetTemplate(
    id: 'car_review',
    name: '汽车测评',
    description: '真实试驾、新能源汽车续航实测与买车选购避坑',
    category: BiliFeedPresetCategory.lifeConsume,
    keywords: [
      '试驾 | #试驾',
      '汽车测评 | #汽车评测',
      '新能源 | #新能源汽车',
      '买车 避坑 | #买车',
    ],
    durationType: VideoDurationType.halfHour,
    zoneType: VideoZoneType.car,
  ),
  BiliFeedPresetTemplate(
    id: 'cute_pets',
    name: '萌宠日常',
    description: '猫狗治愈日常、科学养宠经验与动物圈高口碑视频',
    category: BiliFeedPresetCategory.lifeConsume,
    keywords: [
      '猫咪 | #猫咪',
      '狗狗 | #汪星人',
      '养猫 | #养宠经验',
      '动物 | #动物圈',
    ],
    zoneType: VideoZoneType.animal,
  ),

  // 四、学习成长
  BiliFeedPresetTemplate(
    id: 'video_podcast',
    name: '视频播客',
    description: '高质视频播客、人物深度访谈与慢节奏思想对谈',
    category: BiliFeedPresetCategory.learnGrow,
    keywords: [
      '播客 | #视频播客',
      '访谈 | #深度访谈',
      '对谈 | #播客',
    ],
  ),
  BiliFeedPresetTemplate(
    id: 'finance_business',
    name: '财经商业',
    description: '商业分析、财经科普与理性理财，排除卖课与荐股',
    category: BiliFeedPresetCategory.learnGrow,
    keywords: [
      '商业分析 | #商业 -卖课 -认知',
      '财经 | #财经 -卖课 -荐股',
      '理财 | #理财 -卖课 -培训',
      '经济学 | #经济',
    ],
    zoneType: VideoZoneType.knowledge,
  ),
  BiliFeedPresetTemplate(
    id: 'study_exam',
    name: '学习考证',
    description: '考研、英语学习、高数与实用办公技巧，排除机构卖课',
    category: BiliFeedPresetCategory.learnGrow,
    keywords: [
      '考研 | #考研 -卖课 -机构',
      '英语学习 | #英语 -卖课 -培训',
      '高数 | #高等数学',
      'Excel | #办公技巧',
    ],
    zoneType: VideoZoneType.knowledge,
  ),
  BiliFeedPresetTemplate(
    id: 'health_fitness',
    name: '健康健身',
    description: '权威医学科普、日常健康养生与科学健身减脂教程',
    category: BiliFeedPresetCategory.learnGrow,
    keywords: [
      '医学科普 | #医学科普',
      '健身教程 | #健身 -速成 -七天',
      '减脂 | #减脂 -速成',
      '养生 | #健康科普',
    ],
  ),
];
