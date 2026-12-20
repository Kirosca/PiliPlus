import 'package:PiliPlus/common/widgets/icon/custom_icons.dart';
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
  NormalModel(
    onTap: (context, setState) => Get.toNamed('/qualityBadgeSetting'),
    title: '视频品质标签',
    subtitle: '统一开关、标签可见范围与封面显性评分',
    leading: const Icon(Icons.workspace_premium_outlined),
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
