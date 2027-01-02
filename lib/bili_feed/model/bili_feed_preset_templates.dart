import 'package:PiliPlus/bili_feed/model/bili_feed_channel.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_group.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_rule.dart';
import 'package:PiliPlus/models/common/search/video_search_type.dart';
import 'package:PiliPlus/pages/search_panel/video/widgets/video_search_filter_sheet.dart';

/// 预设频道模板分类
enum BiliFeedPresetCategory {
  knowledgeVision('知识视野', '知识'),
  deepHumanities('深度人文', '深度'),
  businessFinance('商业财经', '财经'),
  chinesePhilosophy('中哲典籍', '中哲'),
  guofeng('国风雅韵', '国风'),
  worldCivilization('世界文明', '世界'),
  aestheticArts('艺术美学', '艺术'),
  lifeHealing('生活治愈', '生活'),
  safetyGuard('安全健康', '安全');

  final String label;

  /// 分类一键添加为一级分组及胶囊筛选时的两字简称（知识 / 深度 / 财经 / 中哲 / 国风 / 世界 / 艺术 / 生活 / 安全）
  final String shortGroupName;

  const BiliFeedPresetCategory(this.label, this.shortGroupName);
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
    String? nameOverride,
    String? groupId,
  }) {
    return BiliFeedChannel(
      id: id,
      name: nameOverride ?? name,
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
      groupId: groupId,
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

/// 将指定预设分类下的全部模板一键新建为独立频道副本，并聚合成一个新的两字一级分组
/// （如 `知识`、`深度`、`财经`、`中哲`、`国风`、`世界`、`艺术`、`生活`、`安全`；重名分组与重名频道均自动追加数字后缀）。
Future<({BiliFeedGroup group, List<BiliFeedChannel> addedChannels})>
addPresetCategoryAsGroup(BiliFeedPresetCategory category) async {
  final result = await addPresetCategoriesAsGroups([category]);
  return (group: result.groups.first, addedChannels: result.addedChannels);
}

/// 按给定分类顺序批量将多个预设分类分别打包为各自独立的两字一级分组与频道副本，
/// 并一次性持久化至本地存储。
Future<({List<BiliFeedGroup> groups, List<BiliFeedChannel> addedChannels})>
addPresetCategoriesAsGroups(List<BiliFeedPresetCategory> categories) async {
  if (categories.isEmpty) {
    return (
      groups: const <BiliFeedGroup>[],
      addedChannels: const <BiliFeedChannel>[],
    );
  }
  final existingChannels = BiliFeedStorage.getChannels();
  final existingGroups = BiliFeedStorage.getGroups();

  final usedGroupNames = existingGroups.map((g) => g.name).toSet();
  final usedChannelNames = existingChannels.map((c) => c.name).toSet();
  final usedChannelIds = existingChannels.map((c) => c.id).toSet();
  var nextOrder = BiliFeedStorage.nextTopLevelOrder(
    existingChannels,
    existingGroups,
  );
  var ts = DateTime.now().millisecondsSinceEpoch;

  final createdGroups = <BiliFeedGroup>[];
  final addedChannels = <BiliFeedChannel>[];

  for (final category in categories) {
    final categoryTemplates = biliFeedPresetTemplates
        .where((t) => t.category == category)
        .toList(growable: false);
    if (categoryTemplates.isEmpty) continue;

    final groupName = BiliFeedGroup.uniqueNameWithSuffix(
      category.shortGroupName,
      usedGroupNames,
    );
    usedGroupNames.add(groupName);

    final newGroup = BiliFeedGroup(
      id: BiliFeedGroup.generateId(),
      name: groupName,
      enabled: true,
      order: nextOrder++,
    );
    createdGroups.add(newGroup);

    for (int i = 0; i < categoryTemplates.length; i++) {
      final tpl = categoryTemplates[i];
      while (!usedChannelIds.add('${ts}_${tpl.id}')) {
        ts++;
      }
      final chId = '${ts}_${tpl.id}';
      final chName = BiliFeedGroup.uniqueNameWithSuffix(
        tpl.name,
        usedChannelNames,
      );
      usedChannelNames.add(chName);

      final ch = tpl.buildChannel(
        id: chId,
        order: i,
        nameOverride: chName,
        groupId: newGroup.id,
      );
      final rules = tpl.buildRules(chId);
      await BiliFeedStorage.saveRules(rules, channelId: chId);
      addedChannels.add(ch);
    }
  }

  final allChannels = [...existingChannels, ...addedChannels];
  final allGroups = [...existingGroups, ...createdGroups];
  await BiliFeedStorage.saveChannelsAndGroups(
    channels: allChannels,
    groups: allGroups,
  );
  return (groups: createdGroups, addedChannels: addedChannels);
}

/// 按分类与搜索词（支持空格分词 AND 匹配名称、分类、简介与规则词）筛选预设模板列表
List<BiliFeedPresetTemplate> filterPresetTemplates({
  BiliFeedPresetCategory? category,
  String query = '',
}) {
  final base = category == null
      ? biliFeedPresetTemplates
      : biliFeedPresetTemplates
            .where((t) => t.category == category)
            .toList(growable: false);
  final trimmed = query.trim().toLowerCase();
  if (trimmed.isEmpty) return base;

  final tokens = trimmed
      .split(RegExp(r'\s+'))
      .where((e) => e.isNotEmpty)
      .toList(growable: false);
  if (tokens.isEmpty) return base;

  return base
      .where((tpl) {
        final searchable =
            '${tpl.name} ${tpl.category.label} ${tpl.description} ${tpl.keywords.join(' ')}'
                .toLowerCase();
        return tokens.every(searchable.contains);
      })
      .toList(growable: false);
}

/// 内置 55 套开箱即用的高质量选推预设频道模板
const List<BiliFeedPresetTemplate> biliFeedPresetTemplates = [
  // 一、知识视野（4 套：科普 → 地理 → 工程 → AI）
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
    id: 'geography_astronomy',
    name: '地理',
    description: '人文地理、自然地理、地理格局推演与宇宙天文科普',
    category: BiliFeedPresetCategory.knowledgeVision,
    keywords: [
      '人文地理 | #人文地理 -高中 -高考 -高一 -高二 -高三 -必修 -课堂实录 -初中 -中考 -一轮复习 -考研 -选择题 -网课 -背诵 -刷题',
      '自然地理 | #自然地理 -高中 -高考 -高一 -高二 -高三 -必修 -课堂实录 -期中 -期末 -速通 -突袭课 -急救包 -初中 -中考 -一轮复习 -考研 -选择题 -网课 -背诵 -刷题',
      '地理科普 | #地理科普 -高中 -高考 -高一 -高二 -高三 -初中 -中考 -一轮复习 -考研 -选择题 -网课 -背诵 -刷题 -启蒙 -动画 -孩子',
      '天文学 | #宇宙 -高中 -高考 -初中 -中考 -儿童 -幼儿 -动画 -绘本 -老高 -催眠 -助眠 -入眠 -科幻电影 -解说 -考研 -英语词汇 -词汇',
    ],
    minDurationMinutes: 8,
    zoneType: VideoZoneType.knowledge,
  ),
  BiliFeedPresetTemplate(
    id: 'engineering_principles',
    name: '工程',
    description: '芯片制造、硬件底层、机械结构、电路原理与超级工程',
    category: BiliFeedPresetCategory.knowledgeVision,
    keywords: [
      '芯片制造 | #光刻机 -股票 -财经 -A股 -基金 -时政 -新闻 -卖课 -考研 -创业项目',
      '硬件 原理 | #计算机原理 -中职 -单招 -升学 -网校 -考研 -408 -网课 -期末 -速通 -真题 -卖课 -带货 -评测 -开箱 -装机单 -买前必看 -挑选 -推荐 -红石 -我的世界 -Minecraft -MC -游戏',
      '机械结构 | #机械原理 -考研 -期末 -速成 -速通 -刷题 -网课 -真题 -作业 -课设 -卖课 -带货 -玩具 -精品课 -绪论 -全集 -基础课 -乐高 -我的世界 -MC -游戏',
      '电路 原理 | #电路原理 -考研 -期末 -速成 -速通 -刷题 -网课 -真题 -卖课 -带货 -开箱 -评测 -维修 -精品课 -全集 -绪论 -零基础 -入门 -泰拉瑞亚 -国家电网 -笔试 -公开课 -游戏 -红石 -我的世界 -MC',
      '工业 制造 | #超级工程 -新闻 -时政 -股票 -财经 -A股 -带货 -广告 -卖课 -游戏 -我的世界 -MC -戴森球 -异星工厂',
    ],
    minDurationMinutes: 5,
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

  // 二、深度人文（6 套：纪录片 → 大师课 → 演讲 → 播客 → 读书 → 心理）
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
    id: 'master_class',
    name: '大师课',
    description: '名校公开课、大师课与深度学术讲座',
    category: BiliFeedPresetCategory.deepHumanities,
    keywords: [
      '大学 公开课 -考研 -考公 -卖课',
      '大师课 | #大师课 -卖课',
      '讲座 | #讲座 -考研 -考公 -卖课 -鸡汤',
    ],
    minDurationMinutes: 20,
    zoneType: VideoZoneType.knowledge,
  ),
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
  BiliFeedPresetTemplate(
    id: 'deep_reading',
    name: '读书',
    description: '经典名著精读、深度长书评与好书思想拆解',
    category: BiliFeedPresetCategory.deepHumanities,
    keywords: [
      '精读 | #读书分享 -小学生 -初中 -高中 -高考 -英语 -外刊 -卖课 -带货 -助眠 -有声书',
      '讲书 | #讲书 -几分钟 -速看 -卖课 -带货 -买书 -书单 -有声书 -助眠 -睡前 -小学生 -儿童',
      '世界名著 | #名著解读 -小学生 -儿童 -孩子 -三年级 -大语文 -启蒙 -初中 -高中 -高考 -中考 -必读 -考点 -背诵 -动画 -有声书 -朗读',
      '读书笔记 | #书评 -写作 -怎么写 -教你写 -教程 -训练营 -考场 -考研 -高考 -高中 -初中 -小学生 -卖课 -带货 -书单',
    ],
    minDurationMinutes: 10,
    zoneType: VideoZoneType.knowledge,
  ),
  BiliFeedPresetTemplate(
    id: 'psychology_depth',
    name: '心理',
    description: '普通心理学、认知与社会心理学及精神分析深度解析',
    category: BiliFeedPresetCategory.deepHumanities,
    keywords: [
      '心理学 | #心理学 -考研 -312 -347 -背诵 -刷题 -网课 -卖课 -期末 -速通 -磨耳朵 -星座 -占卜 -测试 -鸡汤 -恋爱技巧 -挽回 -渣男',
      '认知心理学 | #认知心理 -考研 -312 -347 -背诵 -刷题 -网课 -卖课 -期末 -速通',
      '社会心理学 | #社会心理学 -考研 -312 -347 -背诵 -刷题 -网课 -卖课 -期末 -期中 -速成 -速通 -磨耳朵',
      '荣格 | #精神分析 -考研 -312 -347 -背诵 -刷题 -网课 -卖课 -期末 -速通 -占卜 -星座',
    ],
    minDurationMinutes: 8,
    zoneType: VideoZoneType.knowledge,
  ),

  // 三、商业财经（4 套：经济 → 商业 → 企业史 → 理财）
  BiliFeedPresetTemplate(
    id: 'macro_economics',
    name: '经济',
    description: '宏观经济学原理、经济周期规律与中外经济金融史',
    category: BiliFeedPresetCategory.businessFinance,
    keywords: [
      '经济学 原理 | #经济学 -考研 -801 -802 -自考 -专升本 -上岸 -考点 -考试 -尚德 -真题 -背诵 -刷题 -期末 -速通 -突袭 -急救包 -网课 -卖课 -教材 -课后题',
      '宏观经济 | #宏观经济 -考研 -801 -自考 -专升本 -真题 -背诵 -刷题 -期末 -速通 -网课 -卖课 -荐股 -股票 -A股 -涨停 -龙头 -早盘 -复盘 -操盘',
      '金融史 | #金融史 -考研 -431 -自考 -专升本 -真题 -背诵 -刷题 -期末 -速通 -卖课 -有声书 -听书 -朗读 -助眠',
      '经济周期 | #经济危机 -考研 -期末 -速通 -卖课 -荐股 -股票 -涨停 -龙头 -操盘 -战法 -搞钱',
      '经济史 | #经济史 -考研 -高中 -高考 -初中 -中考 -一轮复习 -复习 -题库 -名解 -资料 -速成 -不挂科 -背诵 -刷题 -期末 -速通 -卖课',
    ],
    minDurationMinutes: 8,
    zoneType: VideoZoneType.knowledge,
  ),
  BiliFeedPresetTemplate(
    id: 'finance_business',
    name: '商业',
    description: '商业模式拆解、商业分析方法、经典案例与产业链洞察',
    category: BiliFeedPresetCategory.businessFinance,
    keywords: [
      '商业模式 | #商业模式 -卖课 -搞钱 -副业 -认知 -创业项目 -加盟 -招商 -带货 -流量密码 -起号 -变现 -培训 -鸡汤',
      '商业分析 | #商业分析 -数据分析 -教程 -吊打付费 -天花板 -全56集 -卖课 -搞钱 -副业 -认知 -创业项目 -加盟 -带货 -起号 -变现 -培训 -面试 -求职 -转行 -SQL -Python -BI',
      '商业案例 | #商业案例 -群面 -解题思路 -卖课 -搞钱 -副业 -认知 -创业项目 -加盟 -招商 -带货 -起号 -变现 -培训 -鸡汤 -面试 -求职',
      '商业逻辑 | #商业逻辑 -基础班 -卖课 -搞钱 -副业 -认知 -创业项目 -加盟 -招商 -带货 -起号 -变现 -培训 -鸡汤 -暴富 -月入',
      '产业链 | #产业链 -高考 -高中 -初中 -地理 -政治 -做题 -大题 -串讲 -考点 -十五五 -股票 -A股 -荐股 -涨停 -龙头 -概念股 -基金 -买入 -建仓 -卖课 -搞钱 -创业项目',
    ],
    minDurationMinutes: 8,
    zoneType: VideoZoneType.knowledge,
  ),
  BiliFeedPresetTemplate(
    id: 'business_history',
    name: '企业史',
    description: '中外商业史、经典商业传奇与公司兴衰发家史深度复盘',
    category: BiliFeedPresetCategory.businessFinance,
    keywords: [
      '商业史 | #商业史 -卖课 -搞钱 -认知 -有声书 -听书 -助眠 -磨耳朵 -考研 -高中 -高考 -短剧 -漫剧 -游戏',
      '商业传奇 | #商业传奇 -卖课 -搞钱 -认知 -有声书 -听书 -助眠 -短剧 -漫剧 -小说 -游戏',
      '发家史 | #企业史 -卖课 -搞钱 -认知 -豪门 -短剧 -漫剧 -爽文 -小说 -游戏 -动漫 -DND -朝代 -皇帝 -明星 -娱乐',
    ],
    minDurationMinutes: 8,
    zoneType: VideoZoneType.knowledge,
  ),
  BiliFeedPresetTemplate(
    id: 'rational_finance',
    name: '理财',
    description: '财报阅读分析、指数与资产配置、价值投资与金融科普',
    category: BiliFeedPresetCategory.businessFinance,
    keywords: [
      '财报 分析 | #财报 -卖课 -培训 -训练营 -实战课 -配课件 -3天 -CPA -注会 -初会 -中会 -考研 -期末 -速通 -荐股 -涨停 -龙头 -短线 -战法 -指标 -操盘',
      '资产配置 | #指数基金 -卖课 -培训 -训练营 -荐股 -涨停 -龙头 -短线 -战法 -指标 -操盘 -实盘 -晒收益 -搞钱 -副业',
      '价值投资 | #巴菲特 -卖课 -培训 -训练营 -荐股 -涨停 -龙头 -短线 -战法 -指标 -操盘 -鸡汤 -语录 -文案 -有声书 -听书 -朗读',
      '金融 科普 | #金融 -考研 -431 -自考 -专升本 -期末 -速通 -卖课 -培训 -荐股 -涨停 -龙头 -短线 -战法 -指标 -操盘 -开户',
      '理财 科普 | #理财科普 -卖课 -培训 -训练营 -荐股 -涨停 -龙头 -短线 -战法 -指标 -操盘 -搞钱 -副业 -暴富 -月入',
    ],
    minDurationMinutes: 5,
    zoneType: VideoZoneType.knowledge,
  ),

  // 四、中哲典籍（6 套：文字 → 历史 → 兵法 → 儒学 → 道家 → 佛禅）
  BiliFeedPresetTemplate(
    id: 'chinese_etymology',
    name: '文字',
    description: '甲骨文、汉字演变、说文解字与传统文字训诂学',
    category: BiliFeedPresetCategory.chinesePhilosophy,
    keywords: [
      '甲骨文 | #甲骨文 -VPS -甲骨文云 -Oracle -服务器 -云服务 -信用卡 -注册 -科技 -Money -小学生 -儿童 -幼儿 -启蒙 -动画 -绘本 -认字 -识字 -卖课',
      '汉字 演变 | #汉字文化 -小学生 -儿童 -幼儿 -启蒙 -动画 -认字 -识字 -练字 -硬笔 -卖课',
      '说文解字 | #说文解字 -考研 -背诵 -朗读 -诵读 -小学生 -儿童 -卖课',
      '文字学 | #训诂 -考研 -自考 -真题 -背诵 -刷题 -卖课',
    ],
    minDurationMinutes: 5,
    zoneType: VideoZoneType.knowledge,
  ),
  BiliFeedPresetTemplate(
    id: 'history_depth',
    name: '历史',
    description: '中国通史、史记正史、断代专题与中国历史深度精讲',
    category: BiliFeedPresetCategory.chinesePhilosophy,
    keywords: [
      '中国史 | #中国历史 -野史 -盘点 -戏说 -速看 -公考 -考公 -考研 -高中 -高考 -初中 -中考 -动画 -小学生 -儿童 -期末 -速通 -有声剧',
      '中国通史 | #中国通史 -野史 -盘点 -考研 -高中 -高考 -初中 -动画 -期末 -速通 -有声书 -有声版 -睡前',
      '史记 | #史记 -朗读 -背诵 -诵读 -磨耳朵 -有声书 -小学生 -儿童 -动画 -高中 -高考 -初中 -语文 -卖课',
      '明史 | #明朝历史 -野史 -戏说 -盘点 -小说 -评书 -有声书 -助眠 -高中 -高考 -初中 -游戏 -红楼梦',
    ],
    minDurationMinutes: 10,
    zoneType: VideoZoneType.knowledge,
  ),
  BiliFeedPresetTemplate(
    id: 'art_of_war',
    name: '兵法',
    description: '孙子兵法、资治通鉴、韩非子与战国策战略精读',
    category: BiliFeedPresetCategory.chinesePhilosophy,
    keywords: [
      '孙子兵法 | #孙子兵法 -朗读 -背诵 -诵读 -磨耳朵 -有声书 -助眠 -卖课 -职场 -商战 -厚黑 -搞钱 -发财 -儿童 -动画',
      '资治通鉴 | #资治通鉴 -朗读 -诵读 -磨耳朵 -有声书 -助眠 -卖课 -儿童 -动画',
      '韩非子 | #法家 -朗读 -背诵 -诵读 -磨耳朵 -卖课 -高中 -高考 -初中 -考研',
      '战国策 | #战国策 -朗读 -背诵 -诵读 -磨耳朵 -有声书 -卖课 -高中 -高考 -初中 -语文',
    ],
    minDurationMinutes: 8,
    zoneType: VideoZoneType.knowledge,
  ),
  BiliFeedPresetTemplate(
    id: 'confucianism',
    name: '儒学',
    description: '论语、孟子、阳明心学与儒家思想深度精读',
    category: BiliFeedPresetCategory.chinesePhilosophy,
    keywords: [
      '论语 | #论语 -朗读 -背诵 -诵读 -磨耳朵 -跟读 -卖课 -少儿 -幼儿 -启蒙 -动画 -孩子',
      '阳明心学 | #王阳明 -朗读 -背诵 -诵读 -磨耳朵 -卖课 -鸡汤 -发财 -搞钱',
      '孟子 | #孟子 -朗读 -背诵 -诵读 -磨耳朵 -卖课 -初中 -高中 -高考 -语文',
      '儒家 | #儒家 -考研 -考公 -政治 -高中 -高考 -初中 -历史课 -卖课',
    ],
    minDurationMinutes: 8,
    zoneType: VideoZoneType.knowledge,
  ),
  BiliFeedPresetTemplate(
    id: 'taoism',
    name: '道家',
    description: '道德经、庄子、周易哲学与道家思想精讲',
    category: BiliFeedPresetCategory.chinesePhilosophy,
    keywords: [
      '道德经 | #道德经 -朗读 -背诵 -诵读 -磨耳朵 -有声书 -卖课 -玄学 -算命 -助眠',
      '庄子 | #庄子 -朗读 -背诵 -诵读 -磨耳朵 -卖课 -助眠 -王者 -王者荣耀',
      '周易 | #易经 -算命 -占卜 -卜卦 -风水 -八字 -起卦 -六爻 -梅花易数 -奇门 -玄学 -卖课 -朗读 -诵读 -助眠 -听书 -起名 -取名',
      '道家 哲学 | #道家哲学 -算命 -占卜 -风水 -玄学 -修仙 -卖课 -助眠 -音乐 -冥想',
    ],
    minDurationMinutes: 8,
    zoneType: VideoZoneType.knowledge,
  ),
  BiliFeedPresetTemplate(
    id: 'zen_buddhism',
    name: '佛禅',
    description: '佛学入门、禅宗智慧、金刚经与六祖坛经精读',
    category: BiliFeedPresetCategory.chinesePhilosophy,
    keywords: [
      '佛学 | #佛学 -念经 -诵经 -抄经 -咒 -助眠 -祈福 -法事 -算命 -玄学 -卖课 -佛歌',
      '禅宗 | #禅宗 -念经 -诵经 -助眠 -白噪音 -纯音乐 -冥想 -算命 -玄学 -卖课',
      '金刚经 | #金刚经 -念经 -诵经 -朗读 -诵读 -读诵 -快诵 -抄经 -助眠 -磨耳朵 -有声书 -卖课 -玄学',
      '六祖坛经 | #六祖坛经 -念经 -诵经 -朗读 -诵读 -读诵 -有声书 -助眠 -磨耳朵 -卖课',
    ],
    minDurationMinutes: 8,
    zoneType: VideoZoneType.knowledge,
  ),

  // 五、国风雅韵（9 套：非遗 → 文博 → 国乐 → 戏曲 → 诗词 → 书画 → 民俗 → 导引 → 武学）
  BiliFeedPresetTemplate(
    id: 'intangible_heritage',
    name: '非遗',
    description: '中国传统手工艺与非遗传承人匠心实录',
    category: BiliFeedPresetCategory.guofeng,
    keywords: [
      '非遗 | #非遗 -广告 -带货',
      '传统工艺 | #传统手工艺 -广告',
      '非遗传承 | #非遗传承',
    ],
    minDurationMinutes: 3,
  ),
  BiliFeedPresetTemplate(
    id: 'heritage_museum',
    name: '文博',
    description: '中国古建筑、传世文物与博物馆珍品导览',
    category: BiliFeedPresetCategory.guofeng,
    keywords: [
      '古建筑 | #中国古建筑',
      '文物 | #文物 -鉴定 -鉴宝 -事件 -后续 -回应 -曝光 -争议 -#奇闻 -#悬疑 -#未解之谜',
      '博物馆 | #博物馆 -事件 -后续 -回应 -曝光 -争议 -#奇闻 -#悬疑 -#都市传说 -#未解之谜',
    ],
    minDurationMinutes: 3,
    zoneType: VideoZoneType.knowledge,
  ),
  BiliFeedPresetTemplate(
    id: 'traditional_music',
    name: '国乐',
    description: '古琴雅韵、中国民乐演奏与传统器乐舞台',
    category: BiliFeedPresetCategory.guofeng,
    keywords: [
      '民乐 | #民乐',
      '古琴 | #古琴',
      '国乐 | #国乐',
    ],
    zoneType: VideoZoneType.music,
  ),
  BiliFeedPresetTemplate(
    id: 'traditional_opera',
    name: '戏曲',
    description: '京剧、昆曲、越剧、黄梅戏与苏州评弹经典舞台赏析',
    category: BiliFeedPresetCategory.guofeng,
    keywords: [
      '京剧 | #京剧 -翻唱 -戏腔 -歌曲 -广播体操 -鬼畜 -搞笑 -爆笑 -爱情公寓 -动画 -儿童 -少儿 -教学 -教程 -考研 -考级 -游戏 -原神 -云堇 -王者荣耀',
      '昆曲 | #昆曲 -翻唱 -戏腔 -歌曲 -鬼畜 -搞笑 -动画 -儿童 -少儿 -教学 -教程 -考研 -游戏 -原神',
      '越剧 | #越剧 -翻唱 -戏腔 -歌曲 -鬼畜 -搞笑 -动画 -儿童 -教学 -教程 -小品 -reaction',
      '黄梅戏 | #黄梅戏 -翻唱 -戏腔 -歌曲 -鬼畜 -搞笑 -动画 -儿童 -教学 -教程 -广场舞',
      '评弹 | #评弹 -翻唱 -助眠 -催眠 -白噪音 -自习 -学习 -睡眠 -放松 -背景音乐 -BGM -Playlist -鬼畜 -搞笑 -教学 -教程 -卖课',
    ],
    minDurationMinutes: 5,
  ),
  BiliFeedPresetTemplate(
    id: 'classical_poetry',
    name: '诗词',
    description: '唐诗宋词深度赏析、古典诗词与名家传记',
    category: BiliFeedPresetCategory.guofeng,
    keywords: [
      '唐诗 | #唐诗 -背诵 -朗读 -朗诵 -诵读 -磨耳朵 -小学生 -幼儿 -儿童 -启蒙 -初中 -高中 -高考 -默写 -语文 -考研 -自考 -考试 -儿歌 -动画',
      '宋词 | #宋词 -背诵 -朗读 -朗诵 -诵读 -磨耳朵 -小学生 -幼儿 -儿童 -初中 -高中 -高考 -默写 -语文 -考研 -自考 -考试 -翻唱 -歌曲',
      '诗词 赏析 | #诗词赏析 -背诵 -朗读 -朗诵 -小学生 -初中 -高中 -高考 -默写 -语文 -考研 -自考 -考试 -飞花令 -古风歌 -翻唱 -卖课',
      '苏轼 | #苏东坡 -背诵 -朗读 -朗诵 -诵读 -磨耳朵 -小学生 -初中 -高中 -高考 -语文 -考研 -自考 -美食 -东坡肉',
    ],
    minDurationMinutes: 5,
    zoneType: VideoZoneType.knowledge,
  ),
  BiliFeedPresetTemplate(
    id: 'calligraphy_painting',
    name: '书画',
    description: '中国书法史、宋画美学与传世名画深度赏析',
    category: BiliFeedPresetCategory.guofeng,
    keywords: [
      '中国书法 | #书法欣赏 -硬笔 -练字 -控笔 -小学生 -儿童 -少儿 -田字格 -考级 -卖课 -带货 -打卡 -坐姿 -考研 -教学 -教程',
      '宋画 | #宋画 -教学 -教程 -临摹步骤',
      '名画 | #中国名画 -西方 -油画 -世界名画 -蒙娜丽莎 -梵高 -达芬奇 -小学生 -儿童 -考研 -美考',
      '国画 | #国画 -小说 -官场 -有声书 -听书 -入门 -零基础 -教学 -教程 -跟画 -小学生 -儿童 -少儿 -卖课 -带货',
    ],
    minDurationMinutes: 5,
  ),
  BiliFeedPresetTemplate(
    id: 'folklore_myth',
    name: '民俗',
    description: '中华民俗文化、二十四节气、山海经与中国神话',
    category: BiliFeedPresetCategory.guofeng,
    keywords: [
      '民俗 | #民俗文化 -恐怖 -灵异 -怪谈 -都市传说 -鬼故事 -悬疑 -未解之谜 -奇闻 -中式恐怖 -游戏',
      '二十四节气 | #节气 -儿歌 -儿童 -幼儿 -动画 -绘本 -小学生 -手抄报 -作文 -考研 -朗诵',
      '山海经 | #山海经 -恐怖 -灵异 -怪谈 -未解之谜 -动画 -绘本 -儿童 -幼儿 -少儿 -有声书 -有声 -听书 -朗读 -游戏 -我的世界',
      '中国神话 | #中国神话 -恐怖 -灵异 -怪谈 -动画 -绘本 -儿童 -幼儿 -少儿 -电影 -解说 -游戏 -老高 -催眠',
    ],
    minDurationMinutes: 5,
    zoneType: VideoZoneType.knowledge,
  ),
  BiliFeedPresetTemplate(
    id: 'traditional_daoyin',
    name: '导引',
    description: '八段锦、五禽戏、易筋经、站桩与太极养生跟练',
    category: BiliFeedPresetCategory.guofeng,
    keywords: [
      '八段锦 | #八段锦 -广场舞 -搞笑 -鬼畜 -动画 -儿童 -小学生 -带货 -卖课 -打假',
      '五禽戏 | #五禽戏 -小学 -儿童 -幼儿 -动画 -搞笑 -鬼畜 -带货 -卖课',
      '易筋经 | #易筋经 -金庸 -武侠 -天龙八部 -葵花宝典 -东方不败 -少林十二绝技 -小说 -游戏 -电影 -解说 -搞笑 -卖课',
      '站桩 | #站桩 -玄学 -算命 -修仙 -卖课 -广告 -带货 -骗局 -打假 -搞笑',
      '太极 养生 | #太极拳 -广场舞 -比赛 -搞笑 -大师 -打假 -卖课 -带货 -音乐 -纯音乐',
    ],
    minDurationMinutes: 5,
  ),
  BiliFeedPresetTemplate(
    id: 'traditional_martial_arts',
    name: '武学',
    description: '传统武术源流、八极拳、形意拳、八卦掌与咏春拳传承',
    category: BiliFeedPresetCategory.guofeng,
    keywords: [
      '武术史 | #中国武术 -打假 -大师 -搞笑 -比赛 -考级 -儿童 -少儿 -武侠 -游戏 -电影 -解说 -锐评 -奇闻',
      '八极拳 | #八极拳 -打假 -大师 -搞笑 -鬼畜 -游戏 -动漫 -电影 -解说 -卖课 -崩坏 -原神 -铁拳',
      '形意拳 | #形意拳 -打假 -大师 -搞笑 -游戏 -电影 -解说 -卖课 -比赛 -必杀技 -TAS -连技 -街机 -十三姨 -格斗游戏 -宿命之战',
      '八卦掌 | #八卦掌 -打假 -大师 -搞笑 -火影 -宁次 -日向 -动漫 -游戏 -电影 -解说 -卖课',
      '咏春拳 | #咏春 -打假 -大师 -搞笑 -鬼畜 -游戏 -动漫 -电影 -解说 -叶问电影 -卖课 -甄子丹 -reaction',
    ],
    minDurationMinutes: 5,
  ),

  // 六、世界文明（5 套：古文明 → 神话 → 世界史 → 西哲 → 古典）
  BiliFeedPresetTemplate(
    id: 'ancient_civilizations',
    name: '古文明',
    description: '古希腊、古罗马、两河流域与拜占庭古文明深度探索',
    category: BiliFeedPresetCategory.worldCivilization,
    keywords: [
      '古希腊 | #古希腊 -18禁 -游戏 -刺客信条 -战神 -动漫 -圣斗士 -电影 -解说 -儿童 -动画 -高中 -高考',
      '古罗马 | #古罗马 -助眠 -ASMR -18禁 -全面战争 -游戏 -刺客信条 -电影 -解说 -动画 -儿童 -高中 -高考 -初中',
      '两河文明 | #美索不达米亚 -高中 -高考 -初中 -儿童 -动画 -未解之谜 -外星人 -老高 -@老高',
      '拜占庭 | #拜占庭 -九上 -考点 -架空 -游戏 -全面战争 -骑砍 -欧陆风云 -十字军之王 -钢铁雄心 -动画 -解说',
    ],
    minDurationMinutes: 8,
    zoneType: VideoZoneType.knowledge,
  ),
  BiliFeedPresetTemplate(
    id: 'world_mythology',
    name: '神话',
    description: '希腊神话、北欧神话与圣经文化经典体系解析',
    category: BiliFeedPresetCategory.worldCivilization,
    keywords: [
      '希腊神话 | #希腊神话 -游戏 -战神 -圣斗士 -动漫 -动画 -儿童 -幼儿 -绘本 -小学生 -电影 -解说 -老高 -@老高 -催眠 -无片尾',
      '北欧神话 | #北欧神话 -游戏 -战神 -漫威 -雷神 -动漫 -动画 -儿童 -绘本 -电影 -解说 -老高 -@老高 -催眠 -无片尾',
      '圣经 | #圣经故事 -朗读 -诵读 -祷告 -布道 -讲道 -赞美诗 -动画 -儿童 -有声书 -助眠 -磨耳朵',
    ],
    minDurationMinutes: 8,
    zoneType: VideoZoneType.knowledge,
  ),
  BiliFeedPresetTemplate(
    id: 'world_history',
    name: '世界史',
    description: '世界通史、欧洲史、中世纪与文艺复兴深度历史脉络',
    category: BiliFeedPresetCategory.worldCivilization,
    keywords: [
      '世界史 | #世界史 -野史 -盘点 -考研 -高中 -高考 -初中 -中考 -一轮复习 -速通 -期末 -动画 -磨耳朵',
      '欧洲史 | #欧洲历史 -高中 -高考 -初中 -考研 -游戏 -欧陆风云 -十字军之王 -钢铁雄心 -维多利亚 -动画 -助眠 -有声书',
      '中世纪 | #中世纪历史 -游戏 -骑砍 -十字军之王 -天国拯救 -我的世界 -Minecraft -MC -动漫 -电影 -解说 -助眠 -ASMR -18禁',
      '文艺复兴 | #文艺复兴 -高中 -高考 -初中 -考研 -美考 -艺考 -刺客信条 -游戏 -动画 -儿童',
    ],
    minDurationMinutes: 10,
    zoneType: VideoZoneType.knowledge,
  ),
  BiliFeedPresetTemplate(
    id: 'western_philosophy',
    name: '西哲',
    description: '西方哲学史、存在主义、尼采与康德经典思想精读',
    category: BiliFeedPresetCategory.worldCivilization,
    keywords: [
      '西方哲学 | #西方哲学史 -考研 -真题 -背诵 -刷题 -磨耳朵 -卖课 -期末 -速通',
      '存在主义 | #存在主义 -考研 -背诵 -卖课 -游戏 -动漫 -电影解说 -期末 -怎么写 -教你写',
      '尼采 | #尼采 -考研 -背诵 -卖课 -鸡汤 -文案 -语录 -有声书 -朗读',
      '康德 | #康德 -药明康德 -股票 -药企 -财经 -考研 -背诵 -卖课 -期末 -速通 -磨耳朵 -有声书',
    ],
    minDurationMinutes: 8,
    zoneType: VideoZoneType.knowledge,
  ),
  BiliFeedPresetTemplate(
    id: 'classical_music',
    name: '古典',
    description: '古典音乐名曲、交响乐现场、贝多芬肖邦与经典歌剧',
    category: BiliFeedPresetCategory.worldCivilization,
    keywords: [
      '古典音乐 | #古典音乐 -助眠 -睡眠 -胎教 -学习BGM -背景音乐 -纯音乐合集 -鬼畜 -搞笑 -动画 -学习用',
      '交响乐 | #交响乐 -鬼畜 -搞笑 -二次元 -游戏 -动漫 -翻奏 -改编 -助眠 -学习BGM',
      '贝多芬 | #贝多芬 -助眠 -胎教 -学习BGM -鬼畜 -搞笑 -动画 -动漫 -游戏 -钢琴教程 -教学',
      '肖邦 | #肖邦 -助眠 -胎教 -学习BGM -鬼畜 -搞笑 -动画 -游戏 -钢琴教程 -教学 -考级',
      '歌剧 | #歌剧 -少女歌剧 -鬼畜 -搞笑 -动画 -动漫 -游戏 -原神 -二次元 -翻唱 -戏曲',
    ],
    minDurationMinutes: 5,
    zoneType: VideoZoneType.music,
  ),

  // 七、艺术美学（10 套：绘画 → 雕塑 → 建筑 → 摄影 → 设计 → 舞蹈 → 戏剧 → 电影 → 动画 → 游戏）
  BiliFeedPresetTemplate(
    id: 'painting_art_history',
    name: '绘画',
    description: '西方艺术史、美术史脉络、世界名画与油画赏析',
    category: BiliFeedPresetCategory.aestheticArts,
    keywords: [
      '艺术史 | #艺术史 -考研 -美考 -艺考 -背诵 -刷题 -卖课 -联考 -国画 -宋画',
      '美术史 | #西方美术史 -考研 -美考 -艺考 -背诵 -刷题 -磨耳朵 -卖课 -联考 -国画 -宋画 -音频',
      '世界名画 | #世界名画 -NBA -篮坛 -足球 -4399 -小游戏 -迷你世界 -游戏 -盲球 -reaction -小学生 -儿童 -启蒙 -教程 -教学 -跟画 -卖课 -考研',
      '油画 | #油画 -教程 -教学 -入门 -零基础 -跟画 -临摹 -过程 -画材 -开箱 -带货 -卖课 -考研 -小学生 -儿童 -旅游',
    ],
    minDurationMinutes: 5,
    zoneType: VideoZoneType.knowledge,
  ),
  BiliFeedPresetTemplate(
    id: 'sculpture_art',
    name: '雕塑',
    description: '中外雕塑史、古希腊雕像、中国石窟造像与大师作品赏析',
    category: BiliFeedPresetCategory.aestheticArts,
    keywords: [
      '雕塑史 | #雕塑 -手办 -粘土 -黏土 -橡皮泥 -泥塑教程 -3D打印 -盲盒 -开箱 -带货 -卖课 -艺考 -美考 -考研 -头像 -开脸 -技法 -皮肤 -一键生成 -掉落物 -速成 -教程 -教学 -我的世界 -MC -游戏',
      '古希腊 雕塑 | #雕塑 -手办 -粘土 -3D打印 -教程 -教学 -考研 -艺考 -美考 -卖课 -游戏',
      '石窟 造像 | #石窟 -旅游攻略 -vlog -打卡 -带货 -广告 -避坑 -门票 -酒店 -美食 -航拍素材',
      '米开朗基罗 | #米开朗基罗 -手办 -粘土 -3D打印 -教程 -教学 -考研 -艺考 -美考 -卖课 -忍者龟 -忍者神龟 -战舰世界 -wows -战列舰 -巡洋舰 -金币 -大巡 -测评 -评测 -游戏',
      '罗丹 雕塑 | #罗丹 -手办 -粘土 -教程 -考研 -艺考 -美考 -卖课 -游戏 -终末地 -明日方舟 -拾取 -导航 -怪兽 -哥斯拉 -奥特曼',
    ],
    minDurationMinutes: 5,
  ),
  BiliFeedPresetTemplate(
    id: 'architecture_space',
    name: '建筑',
    description: '世界建筑史、建筑大师纪录片、城市与空间美学',
    category: BiliFeedPresetCategory.aestheticArts,
    keywords: [
      '建筑史 | #建筑史 -考研 -快题 -背诵 -刷题 -磨耳朵 -重点 -古建筑 -我的世界 -Minecraft -MC -游戏 -卖课',
      '建筑 纪录片 | #建筑纪录片 -古建筑 -我的世界 -Minecraft -MC -游戏 -动物',
      '城市建筑 | #建筑设计 -考研 -快题 -手绘 -CAD -SU -Revit -Rhino -教程 -我的世界 -Minecraft -MC -游戏 -卖课',
      '空间美学 | #空间设计 -全屋定制 -避坑 -报价 -材料 -施工 -水电 -带货 -广告 -卖课 -软装清单',
    ],
    minDurationMinutes: 5,
  ),
  BiliFeedPresetTemplate(
    id: 'photography_aesthetics',
    name: '摄影',
    description: '摄影构图、人文扫街、风光实战与胶片摄影美学',
    category: BiliFeedPresetCategory.aestheticArts,
    keywords: [
      '摄影 构图 | #摄影构图 -卖课 -培训 -带货 -广告 -开箱 -评测 -抽奖',
      '人文摄影 | #扫街 -带货 -广告 -开箱 -约拍 -私房 -美女 -小姐姐 -模特',
      '风光摄影 | #风光摄影 -带货 -广告 -开箱 -评测 -素材 -空镜',
      '胶片摄影 | #胶片 -带货 -广告 -开箱 -评测 -抽奖 -约拍 -美女 -小姐姐 -模特',
    ],
    minDurationMinutes: 5,
  ),
  BiliFeedPresetTemplate(
    id: 'design_aesthetics',
    name: '设计',
    description: '现代设计史、包豪斯、版式构图与工业设计美学',
    category: BiliFeedPresetCategory.aestheticArts,
    keywords: [
      '设计史 | #包豪斯 -考研 -背诵 -刷题 -磨耳朵 -卖课 -真题 -重点',
      '版式设计 | #版式设计 -PS -入门 -零基础 -卖课 -培训 -接单 -网盘 -百度云',
      '工业设计 | #工业设计 -考研 -手绘 -快题 -作品集 -面试 -培训 -卖课 -建模 -教程 -犀牛 -Rhino -报志愿 -高考 -张雪峰 -磨耳朵 -测试',
      '设计 美学 | #设计美学 -考研 -卖课 -培训 -装修 -全屋定制 -软装 -水电 -施工 -医学 -执考',
    ],
    minDurationMinutes: 5,
  ),
  BiliFeedPresetTemplate(
    id: 'dance_art',
    name: '舞蹈',
    description: '舞剧现场、芭蕾舞、现代舞、中国古典舞与编舞美学赏析',
    category: BiliFeedPresetCategory.aestheticArts,
    keywords: [
      '舞剧 | #舞剧 -翻跳 -教学 -分解 -教程 -考级 -儿童 -少儿 -艺考 -带货 -广告 -鬼畜 -搞笑 -reaction -看跨晚 -看跨年 -德云色 -DYS -切片',
      '芭蕾舞 | #芭蕾 -教学 -教程 -分解 -基训 -芭蕾课 -开肩 -压腿 -塑形 -减肥 -燃脂 -瘦腿 -儿童 -幼儿 -少儿 -考级 -艺考 -带货 -穿搭 -丝袜 -变装 -直拍 -偶像 -爱豆 -女团 -男团 -KPOP -玩具 -娃娃 -人偶',
      '现代舞 | #现代舞 -教学 -教程 -分解 -基训 -教资 -面试 -艺考 -考级 -儿童 -少儿 -搞笑 -鬼畜 -沙雕 -翻跳 -偶像 -初星学园 -文化祭 -学园偶像 -二次元 -游戏 -动漫',
      '中国古典舞 | #古典舞 -教学 -教程 -分解 -基训 -教材 -入门 -跟练 -翻跳 -燃脂 -减肥 -塑形 -体态 -消耗 -卡路里 -期末 -考试 -艺考 -考级 -儿童 -少儿 -变装 -穿搭 -带货 -丝袜 -直拍 -年会 -爵士 -Letme -reaction',
      '舞蹈 赏析 | #舞蹈赏析 -教学 -教程 -分解 -翻跳 -reaction -KPOP -女团 -男团 -爱豆 -选秀 -练习室',
    ],
    minDurationMinutes: 3,
  ),
  BiliFeedPresetTemplate(
    id: 'theater_drama',
    name: '戏剧',
    description: '经典话剧、音乐剧、北京人艺、英国国家剧院与西方戏剧史',
    category: BiliFeedPresetCategory.aestheticArts,
    keywords: [
      '话剧 | #话剧 -小品 -相声 -搞笑 -鬼畜 -爱情公寓 -re -reaction -艺考 -台词训练 -考研 -网课 -卖课 -带货 -宣传片 -预告 -中学 -初中 -初二 -高中 -小学 -校园 -一中 -班级 -元旦话剧 -元旦晚会 -vlog -Vlog',
      '音乐剧 | #音乐剧 -翻唱 -鬼畜 -搞笑 -艺考 -考研 -教学 -教程 -声乐教学 -卖课 -带货 -reaction -饭拍 -直拍 -光遇 -游戏 -原神 -我的世界 -MC',
      '北京人艺 | #国家话剧院 -预告 -宣传片 -采访花絮 -鬼畜 -搞笑 -小品',
      '英国国家剧院 | #NTLive -预告 -宣传片 -鬼畜 -搞笑 -卖课',
      '戏剧史 | #西方戏剧 -艺考 -戏文 -考研 -真题 -背诵 -带背 -串讲 -网课 -卖课 -小品 -鬼畜 -搞笑 -歌剧 -京剧 -戏曲 -小说 -新书',
    ],
    minDurationMinutes: 5,
  ),
  BiliFeedPresetTemplate(
    id: 'film_critique',
    name: '电影',
    description: '深度电影解析、专业拉片与导演风格赏析',
    category: BiliFeedPresetCategory.aestheticArts,
    keywords: [
      '影评 | #影评 -解说 -几分钟 -速看 -盘点',
      '电影 解析 | #电影解析 -解说 -几分钟 -速看',
      '拉片 | #拉片 -解说',
    ],
    minDurationMinutes: 8,
    zoneType: VideoZoneType.cinephile,
  ),
  BiliFeedPresetTemplate(
    id: 'animation_art',
    name: '动画',
    description: '作画赏析、动画分镜、深度解析、动画史与大师作品美学',
    category: BiliFeedPresetCategory.aestheticArts,
    keywords: [
      '作画MAD | #作画MAD -教程 -教学 -入门 -零基础 -软件 -AE -PR -Live2D -Spine -卖课 -培训 -接单 -切片 -reaction -REACTION -过程 -稿件 -约稿',
      '动画 分镜 | #分镜 -教程 -教学 -绘制 -全流程 -实战 -入门 -零基础 -卖课 -培训 -接单 -速看 -几分钟 -Undertale -游戏 -课',
      '动画 解析 | #动画解析 -速看 -几分钟 -一口气 -合集 -切片 -新番导视 -盘点 -吐槽 -搞笑 -鬼畜 -教程 -教学 -AE -PR -安卓 -苹果 -手机 -OriginOS -澎湃OS -鸿蒙 -系统 -UI',
      '动画史 | #动画史 -速看 -几分钟 -盘点 -考研 -艺考 -背诵 -刷题 -卖课 -儿童 -儿歌',
      '宫崎骏 解析 | #宫崎骏 -解说 -几分钟 -速看 -钢琴 -纯音乐 -翻奏 -助眠 -BGM -鬼畜 -搞笑 -壁纸 -合唱 -音乐会',
    ],
    minDurationMinutes: 5,
  ),
  BiliFeedPresetTemplate(
    id: 'game_critique',
    name: '游戏',
    description: '深度游戏评测、关卡设计拆解、游戏史与文化杂谈',
    category: BiliFeedPresetCategory.aestheticArts,
    keywords: [
      '游戏评测 | #游戏评测 -攻略 -抽卡 -切片 -直播回放 -盘点 -开箱 -手柄',
      '游戏杂谈 | #游戏杂谈 -攻略 -抽卡 -切片 -直播回放 -盘点',
      '关卡设计 | #关卡设计 -教程 -入门 -教学 -开发日志',
      '游戏文化 | #游戏文化 -盘点 -切片',
      '游戏史 | #游戏史 -盘点 -速看',
    ],
    minDurationMinutes: 8,
    zoneType: VideoZoneType.game,
  ),

  // 八、生活治愈（6 套：美食 → 萌宠 → 音乐 → 手作 → 旅行 → 健身）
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
    id: 'cute_pets',
    name: '萌宠',
    description: '猫狗治愈日常与可爱小动物，轻松解压陪伴',
    category: BiliFeedPresetCategory.lifeHealing,
    keywords: [
      '猫咪 | #喵星人',
      '狗狗 | #汪星人',
      '萌宠 | #萌宠',
    ],
    zoneType: VideoZoneType.animal,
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
    id: 'handcraft_diy',
    name: '手作',
    description: '木工制作、旧物修复、微缩景观模型与硬核手工DIY',
    category: BiliFeedPresetCategory.lifeHealing,
    keywords: [
      '木工 | #木工制作 -带货 -广告 -工具测评 -开箱 -卖课 -装修 -全屋定制 -打柜子',
      '旧物修复 | #修复 -游戏 -Reshine -模拟 -汽车 -手机维修 -电脑维修 -带货 -广告 -史莱姆',
      '微缩模型 | #微缩景观 -开箱 -带货 -拼多多 -广告 -评测 -盲盒',
      '硬核手工 | #手工制作 -小学生 -儿童 -折纸 -史莱姆 -粘土 -带货 -广告 -材料包 -拼多多 -Cosplay -波比',
    ],
    minDurationMinutes: 5,
  ),
  BiliFeedPresetTemplate(
    id: 'travel_journey',
    name: '旅行',
    description: '4K旅行纪录片、城市漫步、重装徒步与自由自驾实录',
    category: BiliFeedPresetCategory.lifeHealing,
    keywords: [
      '旅行 纪录片 | #旅行纪录片 -大语文 -孩子 -宇宙 -攻略 -省钱 -避坑 -酒店测评 -带货 -广告 -团购 -打卡',
      '城市漫步 | #CityWalk -四级 -六级 -四六级 -英语 -翻译 -真题 -都市天际线 -游戏 -攻略 -探店 -美食打卡 -穿搭 -广告 -带货',
      '徒步 | #重装徒步 -带货 -装备开箱 -开箱 -评测 -广告 -拼多多 -攻略清单 -装备推荐',
      '自驾游 | #自驾 -带货 -卖车 -广告 -攻略清单 -团购 -房车测评 -买车',
    ],
    minDurationMinutes: 5,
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

  // 九、安全健康（5 套）
  BiliFeedPresetTemplate(
    id: 'law_popularization',
    name: '普法',
    description: '民法典、生活法律科普、合同避坑与律师普法',
    category: BiliFeedPresetCategory.safetyGuard,
    keywords: [
      '普法 | #普法 -普法战争 -法考 -司考 -考研 -考公 -公考 -背诵 -刷题 -卖课 -奇案 -悬疑 -凶杀 -未解之谜 -案件故事 -磨耳朵 -诵读',
      '民法典 | #民法典 -法考 -司考 -考研 -考公 -公考 -背诵 -刷题 -卖课 -朗读 -诵读 -磨耳朵 -带背',
      '法律科普 | #法律科普 -法考 -司考 -考研 -考公 -公考 -常识判断 -行测 -文职 -背诵 -卖课 -奇案 -磨耳朵',
      '合同 避坑 | #合同 -法考 -司考 -考研 -卖课 -模板',
    ],
    minDurationMinutes: 3,
    zoneType: VideoZoneType.knowledge,
  ),
  BiliFeedPresetTemplate(
    id: 'rights_protection',
    name: '维权',
    description: '劳动法、劳动仲裁全流程、租房与消费维权避坑',
    category: BiliFeedPresetCategory.safetyGuard,
    keywords: [
      '劳动法 | #劳动法 -法考 -司考 -考研 -考公 -背诵 -卖课 -诵读 -磨耳朵',
      '劳动仲裁 | #劳动仲裁 -法考 -卖课 -诵读',
      '消费维权 | #消费维权 -探店 -申论 -联考 -考公 -公考',
      '租房 避坑 | #租房避坑 -装修 -vlog -改造 -留学 -考研',
    ],
    minDurationMinutes: 3,
    zoneType: VideoZoneType.knowledge,
  ),
  BiliFeedPresetTemplate(
    id: 'anti_fraud',
    name: '反诈',
    description: '电信诈骗拆解、常见骗局揭秘与网络隐私安全',
    category: BiliFeedPresetCategory.safetyGuard,
    keywords: [
      '电信诈骗 | #电信诈骗 -宣传片 -小品 -歌曲 -儿歌 -晚会 -情景剧 -表演 -舞蹈 -电影 -解说',
      '骗局 揭秘 | #防诈骗 -小品 -宣传片 -情景剧 -表演 -奇案 -电影 -解说',
      '诈骗 套路 | #反诈科普 -小品 -宣传片 -情景剧 -表演 -舞蹈 -电影 -解说',
      '隐私 安全 | #网络安全 -教程 -渗透 -黑客 -卖课 -考研 -零基础',
    ],
    minDurationMinutes: 3,
  ),
  BiliFeedPresetTemplate(
    id: 'first_aid_safety',
    name: '急救',
    description: '心肺复苏、海姆立克、消防逃生与日常急救自救',
    category: BiliFeedPresetCategory.safetyGuard,
    keywords: [
      '急救 | #急救知识 -驾考 -科目一 -小学 -中小学 -儿童 -幼儿 -动画 -儿歌 -宣传片 -演习 -剧情 -短剧 -游戏',
      '心肺复苏 | #急救 -驾考 -科目一 -动画 -儿歌 -幼儿 -儿童 -演习 -剧情 -短剧',
      '海姆立克 | #海姆立克 -动画 -儿歌 -幼儿 -演习 -剧情 -短剧',
      '消防 逃生 | #消防安全 -儿童 -幼儿 -小学 -中小学 -动画 -儿歌 -演习 -宣传片 -玩具 -机甲 -直播回放 -游戏',
    ],
    minDurationMinutes: 3,
  ),
  BiliFeedPresetTemplate(
    id: 'medical_health',
    name: '医学',
    description: '硬核医学科普、体检报告解读、科学睡眠与营养学',
    category: BiliFeedPresetCategory.safetyGuard,
    keywords: [
      '医学科普 | #医学科普 -考研 -执医 -西综 -医学生 -期末 -背诵 -刷题 -卖课 -偏方 -养生',
      '体检报告 | #体检 -广告 -团购 -带货 -vlog -电网 -征兵 -飞行员 -公务员 -入职',
      '睡眠 科普 | #睡眠 -助眠 -白噪音 -ASMR -催眠 -纯音乐 -冥想 -音乐',
      '营养 科普 | #营养学 -减肥餐 -食谱 -带货 -卖课 -考研 -执医 -期末',
    ],
    minDurationMinutes: 3,
    zoneType: VideoZoneType.knowledge,
  ),
];
