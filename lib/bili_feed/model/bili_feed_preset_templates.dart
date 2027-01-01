import 'package:PiliPlus/bili_feed/model/bili_feed_channel.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_group.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_rule.dart';
import 'package:PiliPlus/models/common/search/video_search_type.dart';
import 'package:PiliPlus/pages/search_panel/video/widgets/video_search_filter_sheet.dart';

/// 预设频道模板分类
enum BiliFeedPresetCategory {
  knowledgeVision('知识视野'),
  deepHumanities('深度人文'),
  chinesePhilosophy('中哲典籍'),
  guofeng('国风雅韵'),
  aestheticArts('审美艺趣'),
  lifeHealing('生活治愈'),
  safetyGuard('安全健康');

  final String label;
  const BiliFeedPresetCategory(this.label);

  /// 分类一键添加为一级分组时的默认两字名称（知识 / 深度 / 中哲 / 国风 / 审美 / 生活 / 安全）
  String get shortGroupName => label.length >= 2 ? label.substring(0, 2) : label;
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
/// （如 `知识`、`深度`、`中哲`、`国风`、`审美`、`生活`、`安全`；重名分组与重名频道均自动追加数字后缀）。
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

/// 内置 34 套开箱即用的高质量选推预设频道模板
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

  // 二、深度人文（6 套）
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
  BiliFeedPresetTemplate(
    id: 'film_critique',
    name: '影评',
    description: '深度电影解析、专业拉片与导演风格赏析',
    category: BiliFeedPresetCategory.deepHumanities,
    keywords: [
      '影评 | #影评 -解说 -几分钟 -速看 -盘点',
      '电影 解析 | #电影解析 -解说 -几分钟 -速看',
      '拉片 | #拉片 -解说',
    ],
    minDurationMinutes: 8,
    zoneType: VideoZoneType.cinephile,
  ),
  BiliFeedPresetTemplate(
    id: 'game_critique',
    name: '游评',
    description: '深度游戏评测、关卡设计拆解、游戏史与文化杂谈',
    category: BiliFeedPresetCategory.deepHumanities,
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
  BiliFeedPresetTemplate(
    id: 'history_depth',
    name: '历史',
    description: '中国史、世界史与严肃历史深度讲述',
    category: BiliFeedPresetCategory.deepHumanities,
    keywords: [
      '历史科普 | #历史科普 -野史 -盘点 -戏说 -速看 -考研',
      '中国史 | #中国历史 -野史 -盘点 -考研 -动画 -初中',
      '世界史 | #世界史 -野史 -盘点 -考研',
    ],
    minDurationMinutes: 10,
    zoneType: VideoZoneType.knowledge,
  ),

  // 三、中哲典籍（3 套）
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

  // 四、国风雅韵（8 套）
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
    description: '古琴雅韵、中国民乐演奏与经典戏曲舞台',
    category: BiliFeedPresetCategory.guofeng,
    keywords: [
      '民乐 | #民乐',
      '古琴 | #古琴',
      '戏曲 | #戏曲',
    ],
    zoneType: VideoZoneType.music,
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

  // 五、审美艺趣（4 套）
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

  // 六、生活治愈（4 套）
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
      '萌宠 | #萌宠',
    ],
    zoneType: VideoZoneType.animal,
  ),

  // 七、安全健康（5 套）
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
