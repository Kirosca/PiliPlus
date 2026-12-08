import 'package:PiliPlus/bili_feed/page/bili_quality_setting_view.dart';
import 'package:PiliPlus/pages/setting/models/model.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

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
];
