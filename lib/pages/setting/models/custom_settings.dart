import 'package:PiliPlus/bili_feed/page/bili_quality_setting_view.dart';
import 'package:PiliPlus/common/widgets/custom_icon.dart';
import 'package:PiliPlus/pages/setting/models/model.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:get/get.dart';
import 'package:material_design_icons_flutter/material_design_icons_flutter.dart';
import 'package:material_ui/material_ui.dart';

String _formatGroupStatus(String desc, int enabled, int total) =>
    switch (enabled) {
      0 => '$desc（已全关）',
      _ when enabled == total => '$desc（已全开）',
      _ => '$desc（部分开启 $enabled/$total）',
    };

List<SettingsModel> get customSettings => [
  NormalModel(
    onTap: (context, setState) => Get.toNamed('/curatedFeedSetting'),
    title: '选推频道与规则管理',
    subtitle: '新建/改名多个首页选推 Tab，独立配置词条与筛选语法',
    leading: const Icon(Icons.auto_awesome_motion_outlined),
  ),
  SwitchModel(
    title: '选推显示视频品质标签',
    subtitle: '在首页选推卡片封面左上角显示品质分类与评分',
    leading: const Icon(Icons.verified_outlined),
    setKey: SettingBoxKey.qualityBadgeCurated,
    defaultVal: true,
    onChanged: (_) => BiliQualityPrefs.notifyChanged(),
  ),
  NormalModel(
    onTap: (context, setState) => Get.toNamed('/qualityBadgeSetting'),
    title: '视频品质评分',
    subtitle: '管理搜索、选推、热门、榜单、相关视频等 8 处视频品质标签开关',
    leading: const Icon(Icons.workspace_premium_outlined),
  ),
  NormalModel(
    onTap: (context, setState) => Get.toNamed('/aiSummarySetting'),
    title: 'AI 视频总结',
    subtitle: '用你自己的 AI 接口总结视频字幕，支持 DeepSeek 等 OpenAI 兼容服务',
    leading: const Icon(Icons.auto_awesome_outlined),
  ),
  const SwitchModel(
    title: '视频页显示 AI 总结',
    subtitle: '在视频详情页增加「AI 总结」标签页（仅带字幕的投稿视频）',
    leading: Icon(Icons.summarize_outlined),
    setKey: SettingBoxKey.showVideoAiSummary,
    defaultVal: true,
  ),
  GroupSwitchModel(
    title: '一键开关评论',
    subtitle: '视频/番剧/动态/专栏评论',
    getSubtitle: (enabled, total) =>
        _formatGroupStatus('视频/番剧/动态/专栏评论', enabled, total),
    leading: const Icon(MdiIcons.commentTextOutline),
    defaultVal: false,
    setKeys: const [
      SettingBoxKey.showVideoReply,
      SettingBoxKey.showBangumiReply,
      SettingBoxKey.showDynamicReply,
      SettingBoxKey.showArticleReply,
    ],
  ),
  GroupSwitchModel(
    title: '一键开关弹幕',
    subtitle: '视频/番剧弹幕/直播弹幕',
    getSubtitle: (enabled, total) =>
        _formatGroupStatus('视频/番剧弹幕/直播弹幕', enabled, total),
    leading: const Icon(CustomIcons.dm_settings),
    defaultVal: false,
    setKeys: const [
      SettingBoxKey.enableShowDanmaku,
      SettingBoxKey.showDanmakuControls,
      SettingBoxKey.enableShowLiveDanmaku,
    ],
  ),
];
