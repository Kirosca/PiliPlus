import 'package:PiliPlus/bili_feed/model/bili_feed_channel.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_rule.dart';
import 'package:PiliPlus/models/common/search/video_search_type.dart';

/// 选推预设频道模板分类
enum BiliFeedPresetCategory {
  tech('科技开发'),
  knowledge('知识人文'),
  lifestyle('影音生活');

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
  final ArchiveFilterType sortOrder;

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
    this.sortOrder = ArchiveFilterType.totalrank,
  });

  String get _zoneBadgeLabel => zoneType == VideoZoneType.documentary
      ? '纪录片区'
      : '${zoneType.label}区';

  /// 供 UI 展示的预设筛选摘要标签
  List<String> get filterBadges => [
    if (onlyCuratedQuality) '仅精选',
    if (sortOrder != ArchiveFilterType.totalrank) sortOrder.desc,
    if (zoneType != VideoZoneType.all) _zoneBadgeLabel,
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
      sortOrderName: sortOrder == ArchiveFilterType.totalrank
          ? null
          : sortOrder.name,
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

/// 内置 12 套开箱即用的高质量选推预设频道模板
const List<BiliFeedPresetTemplate> biliFeedPresetTemplates = [
  BiliFeedPresetTemplate(
    id: 'hardcore_science',
    name: '硬核科普',
    description: '科学原理、趣味实验与天文生物科普，过滤低质盘点与悬疑标题党',
    category: BiliFeedPresetCategory.knowledge,
    keywords: [
      '#科普 原理 -盘点 -细思极恐 -未解之谜',
      '科学 实验 -盘点',
      '#物理 原理 -高考 -刷题 -押题',
      '天文 #科普 -未解之谜 -盘点',
      '生物 #科普 -盘点 -细思极恐',
    ],
    zoneType: VideoZoneType.knowledge,
    sortOrder: ArchiveFilterType.stow,
  ),
  BiliFeedPresetTemplate(
    id: 'ai_frontier',
    name: 'AI前沿',
    description: '大模型实测、Agent 工作流与开源 AI 工具，排除卖课与副业变现广告',
    category: BiliFeedPresetCategory.tech,
    keywords: [
      '大模型 实测 -卖课 -培训 -零基础 -副业 -变现',
      'Agent 实战 -卖课 -培训 -变现',
      '开源 AI -卖课 -培训 -副业',
      'Claude 实战 -卖课 -培训',
      'AI 工作流 -卖课 -变现 -月入',
    ],
    pubTimeType: VideoPubTimeType.halfYear,
    zoneType: VideoZoneType.tech,
  ),
  BiliFeedPresetTemplate(
    id: 'tech_review',
    name: '数码评测',
    description: '手机、相机、显示器与外设长期体验横评，过滤纯开箱与带货水视频',
    category: BiliFeedPresetCategory.tech,
    keywords: [
      '长期体验 -开箱 -拼多多 -百亿补贴',
      '手机 实测 -开箱 -拼多多 -百亿补贴',
      '相机 实测 -开箱 -捡漏',
      '显示器 评测 -开箱 -拼多多',
      '耳机 横评 -开箱 -拼多多',
    ],
    pubTimeType: VideoPubTimeType.halfYear,
    zoneType: VideoZoneType.tech,
  ),
  BiliFeedPresetTemplate(
    id: 'film_critique',
    name: '高分影评',
    description: '拉片拆解、视听语言与电影深度解析，屏蔽速看解说与盘点',
    category: BiliFeedPresetCategory.lifestyle,
    keywords: [
      '电影 解析 -一口气 -几分钟看完 -速看 -盘点',
      '拉片 -一口气 -速看',
      '视听语言 -盘点',
      '#影评 拆解 -一口气 -几分钟看完 -速看',
      '剧评 -一口气 -速看 -盘点',
    ],
    zoneType: VideoZoneType.cinephile,
    sortOrder: ArchiveFilterType.stow,
  ),
  BiliFeedPresetTemplate(
    id: 'history_humanities',
    name: '历史人文',
    description: '历史考据、经济社科与哲学人文讲解，过滤野史与贩卖焦虑鸡汤',
    category: BiliFeedPresetCategory.knowledge,
    keywords: [
      '#历史 考据 -野史 -盘点 -认知 -底层逻辑',
      '近代史 -野史 -盘点 -认知',
      '经济史 -认知 -底层逻辑 -人性 -翻身',
      '社会学 -认知 -底层逻辑 -人性 -焦虑',
      '哲学 #人文 -认知 -觉醒 -底层逻辑',
    ],
    zoneType: VideoZoneType.knowledge,
    sortOrder: ArchiveFilterType.stow,
  ),
  BiliFeedPresetTemplate(
    id: 'coding_dev',
    name: '编程开发',
    description: '源码架构解析、全栈工程实战与独立开发复盘，排除培训班广告',
    category: BiliFeedPresetCategory.tech,
    keywords: [
      '源码 解析 -卖课 -培训班 -零基础',
      '架构 设计 -卖课 -培训 -零基础',
      '独立开发 复盘 -卖课 -副业 -月入',
      '开源 项目 实战 -卖课 -培训',
      '全栈 实战 -卖课 -培训班 -零基础',
    ],
    zoneType: VideoZoneType.tech,
    sortOrder: ArchiveFilterType.stow,
  ),
  BiliFeedPresetTemplate(
    id: 'documentary',
    name: '纪录片',
    description: 'BBC/NHK/国家地理及自然人文纪录片精选，过滤营销盘点',
    category: BiliFeedPresetCategory.knowledge,
    keywords: [
      'BBC -盘点 -十佳',
      'NHK -盘点 -十佳',
      '国家地理 -盘点 -合集',
      '自然 生态 -盘点 -一口气',
      '人文 地理 -盘点 -一口气',
    ],
    durationType: VideoDurationType.hour,
    zoneType: VideoZoneType.documentary,
    sortOrder: ArchiveFilterType.stow,
  ),
  BiliFeedPresetTemplate(
    id: 'productivity_tools',
    name: '效率工具',
    description: '生产力工作流、笔记工具与自动化脚本实战教程，过滤广告与焦虑营销',
    category: BiliFeedPresetCategory.tech,
    keywords: [
      '效率 工作流 -广告 -卖课 -副业',
      'Obsidian 实战 -广告 -卖课',
      'Notion 实战 -广告 -卖课',
      '自动化 脚本 -卖课 -副业',
      '知识管理 -卖课 -认知 -焦虑',
    ],
    pubTimeType: VideoPubTimeType.halfYear,
    sortOrder: ArchiveFilterType.stow,
  ),
  BiliFeedPresetTemplate(
    id: 'game_deep',
    name: '游戏杂谈',
    description: '游戏设计拆解、剧情考据与独立游戏评测，过滤切片与抽卡水视频',
    category: BiliFeedPresetCategory.lifestyle,
    keywords: [
      '游戏 设计 -抽卡 -切片 -外挂',
      '剧情 考据 #游戏 -切片 -盘点',
      '独立游戏 评测 -抽卡 -切片',
      '游戏 杂谈 -切片 -骂战 -节奏',
      '关卡 设计 #游戏 -切片',
    ],
    zoneType: VideoZoneType.game,
    sortOrder: ArchiveFilterType.stow,
  ),
  BiliFeedPresetTemplate(
    id: 'cooking_guide',
    name: '下厨美食',
    description: '实用家常菜做法与烹饪原理教学，过滤探店广告与纯吃播',
    category: BiliFeedPresetCategory.lifestyle,
    keywords: [
      '家常菜 教程 -探店 -吃播 -广告',
      '厨师 教学 -探店 -吃播',
      '下饭菜 做法 -探店 -吃播',
      '烘焙 教程 -探店 -广告',
      '美食 原理 #美食制作 -探店 -吃播',
    ],
    zoneType: VideoZoneType.food,
    sortOrder: ArchiveFilterType.stow,
  ),
  BiliFeedPresetTemplate(
    id: 'music_live',
    name: '音乐现场',
    description: '高质量 Live 现场、器乐翻弹与编曲乐评，排除伴奏与营销盘点',
    category: BiliFeedPresetCategory.lifestyle,
    keywords: [
      'Live 现场 -伴奏 -盘点 -营销',
      '编曲 解析 -伴奏 -卖课',
      '指弹 吉他 -伴奏 -卖课',
      '钢琴 演奏 -伴奏 -卖课',
      '乐评 #音乐 -盘点 -营销',
    ],
    zoneType: VideoZoneType.music,
    sortOrder: ArchiveFilterType.stow,
  ),
  BiliFeedPresetTemplate(
    id: 'fitness_science',
    name: '科学健身',
    description: '科学力量训练、动作纠正与体态康复，排除标题党与带货广告',
    category: BiliFeedPresetCategory.lifestyle,
    keywords: [
      '健身 动作 教学 -带货 -广告 -暴瘦',
      '体态 矫正 -广告 -卖课 -焦虑',
      '力量训练 #健身 -暴瘦 -广告',
      '拉伸 放松 #健身 -带货 -广告',
      '减脂 科普 -暴瘦 -焦虑 -广告',
    ],
    zoneType: VideoZoneType.sports,
    sortOrder: ArchiveFilterType.stow,
  ),
];
