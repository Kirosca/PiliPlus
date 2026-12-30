import 'package:PiliPlus/bili_feed/model/bili_feed_channel.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_rule.dart';
import 'package:PiliPlus/models/common/search/video_search_type.dart';

/// 选推预设频道模板定义
class BiliFeedPresetTemplate {
  final String id;
  final String name;
  final String description;
  final List<String> keywords;
  final bool onlyCuratedQuality;
  final VideoPubTimeType pubTimeType;
  final VideoDurationType durationType;
  final VideoZoneType zoneType;

  const BiliFeedPresetTemplate({
    required this.id,
    required this.name,
    required this.description,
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

/// 内置 8 套开箱即用的高质量选推预设频道模板
const List<BiliFeedPresetTemplate> biliFeedPresetTemplates = [
  BiliFeedPresetTemplate(
    id: 'hardcore_science',
    name: '硬核科普',
    description: '深度科学原理、趣味实验与硬核知识讲解，过滤低质盘点',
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
    keywords: [
      '效率 工具 工作流 -广告',
      'Obsidian | Notion 实战',
      '自动化 脚本 教程',
    ],
  ),
];
