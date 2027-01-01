import 'package:PiliPlus/bili_feed/model/bili_feed_channel.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_rule.dart';
import 'package:PiliPlus/models/common/search/video_search_type.dart';
import 'package:PiliPlus/pages/search_panel/video/widgets/video_search_filter_sheet.dart';

/// 预设频道模板分类
enum BiliFeedPresetCategory {
  knowledgeVision('知识视野'),
  deepHumanities('深度人文'),
  lifeHealing('生活治愈');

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
  final int? minDurationMinutes;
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
    this.minDurationMinutes,
    this.zoneType = VideoZoneType.all,
  });

  /// 供 UI 展示的预设筛选摘要标签
  List<String> get filterBadges {
    final durationTag = VideoSearchFilterHelper.formatDurationTag(
      durationType: durationType,
      minDurationMinutes: minDurationMinutes,
    );
    return [
      if (onlyCuratedQuality) '仅精选',
      if (zoneType != VideoZoneType.all) '${zoneType.label}区',
      ?durationTag,
      if (pubTimeType != VideoPubTimeType.all) pubTimeType.label,
    ];
  }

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
      minDurationMinutes: minDurationMinutes,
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

/// 内置 11 套开箱即用的高质量选推预设频道模板
const List<BiliFeedPresetTemplate> biliFeedPresetTemplates = [
  // 一、知识视野（4 套）
  BiliFeedPresetTemplate(
    id: 'hardcore_science',
    name: '科普',
    description: '深度科学原理、趣味实验与硬核知识讲解',
    category: BiliFeedPresetCategory.knowledgeVision,
    keywords: [
      '科普 原理 -盘点',
      '科学 实验',
      '硬核 科普 | #硬核科普',
      '深度 科普',
    ],
    zoneType: VideoZoneType.knowledge,
  ),
  BiliFeedPresetTemplate(
    id: 'ai_frontier',
    name: 'AI',
    description: '大模型、Agent 工作流实测与开源 AI 工具',
    category: BiliFeedPresetCategory.knowledgeVision,
    onlyCuratedQuality: false,
    keywords: [
      '大模型 实测 | #大模型 -卖课 -培训',
      'Agent | 工作流 实战',
      '开源 AI | #开源项目 -卖课 -培训',
      'Claude | Gemini | GPT 深度',
    ],
    pubTimeType: VideoPubTimeType.halfYear,
    zoneType: VideoZoneType.tech,
  ),
  BiliFeedPresetTemplate(
    id: 'master_class',
    name: '大师课',
    description: '名校公开课、大师课与深度学术讲座',
    category: BiliFeedPresetCategory.knowledgeVision,
    keywords: [
      '大学 公开课 -考研 -考公 -卖课',
      '大师课 | #大师课 -卖课',
      '讲座 | #讲座 -考研 -考公 -卖课 -鸡汤',
    ],
    minDurationMinutes: 20,
    zoneType: VideoZoneType.knowledge,
  ),
  BiliFeedPresetTemplate(
    id: 'finance_business',
    name: '财经',
    description: '商业分析、财经科普与理性理财',
    category: BiliFeedPresetCategory.knowledgeVision,
    keywords: [
      '商业分析 | #商业 -卖课 -认知',
      '财经 | #财经 -卖课 -荐股',
      '理财 | #理财 -卖课 -培训',
    ],
    zoneType: VideoZoneType.knowledge,
  ),

  // 二、深度人文（3 套）
  BiliFeedPresetTemplate(
    id: 'speech_talk',
    name: '演讲',
    description: 'TED、一席与高质量思想演讲精选',
    category: BiliFeedPresetCategory.deepHumanities,
    keywords: [
      'TED 演讲 | #TED',
      '一席 演讲 | #一席',
      '演讲 | #演讲 -卖课 -鸡汤 -情感',
    ],
    minDurationMinutes: 8,
    zoneType: VideoZoneType.knowledge,
  ),
  BiliFeedPresetTemplate(
    id: 'documentary',
    name: '纪录片',
    description: '高分自然地理与人文社会纪录片精选',
    category: BiliFeedPresetCategory.deepHumanities,
    keywords: [
      '纪录片 -大型',
      'BBC 纪录片 | #BBC',
      'NHK 纪录片 | #NHK',
      '自然 纪录片 | #自然纪录片',
      '历史 纪录片 | #历史纪录片',
    ],
    minDurationMinutes: 20,
    zoneType: VideoZoneType.documentary,
  ),
  BiliFeedPresetTemplate(
    id: 'video_podcast',
    name: '播客',
    description: '视频播客、深度访谈与人物思想对谈',
    category: BiliFeedPresetCategory.deepHumanities,
    keywords: [
      '播客 | #视频播客',
      '访谈 | #深度访谈',
      '对谈 | #播客',
    ],
    minDurationMinutes: 15,
  ),

  // 三、生活治愈（4 套）
  BiliFeedPresetTemplate(
    id: 'authentic_food',
    name: '美食',
    description: '家常菜与美食制作教程',
    category: BiliFeedPresetCategory.lifeHealing,
    keywords: [
      '美食 -吃播 -大胃王 -#娱乐',
      '家常菜 | #家常菜 -吃播 -大胃王',
      '美食教程 | #美食制作 -吃播',
    ],
  ),
  BiliFeedPresetTemplate(
    id: 'health_fitness',
    name: '健身',
    description: '力量训练、动作解析与居家跟练',
    category: BiliFeedPresetCategory.lifeHealing,
    keywords: [
      '力量训练 | #力量训练 -不良 -沉浸式',
      '健身 动作 | #健身干货 -不良 -沉浸式 -速成 -七天',
      '跟练 | #居家健身 -不良 -沉浸式 -速成',
    ],
    zoneType: VideoZoneType.sports,
  ),
  BiliFeedPresetTemplate(
    id: 'music_playlist',
    name: '音乐',
    description: '学习工作 BGM、宝藏歌单、音乐现场与 MV',
    category: BiliFeedPresetCategory.lifeHealing,
    keywords: [
      '学习BGM | #纯音乐',
      '歌单 | #歌单',
      '音乐现场 | #音乐现场',
      'MV | #MV',
    ],
    zoneType: VideoZoneType.music,
  ),
  BiliFeedPresetTemplate(
    id: 'cute_pets',
    name: '萌宠',
    description: '猫狗治愈日常与可爱小动物，轻松解压陪伴',
    category: BiliFeedPresetCategory.lifeHealing,
    keywords: [
      '猫咪 | #喵星人',
      '狗狗 | #汪星人',
      '萌宠日常 | #萌宠日常',
    ],
    zoneType: VideoZoneType.animal,
  ),
];
