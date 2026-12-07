import 'package:PiliPlus/common/widgets/scaffold/simple_scaffold.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

/// 品质徽章开关响应式通知器
///
/// 任意页面修改品质徽章开关后调用 [notifyChanged]，驱动监听方即时刷新 UI。
abstract final class BiliQualityPrefs {
  static final RxInt version = 0.obs;

  static void notifyChanged() {
    version.value++;
  }

  static Future<void> setEnabled(String key, bool value) async {
    await GStorage.setting.put(key, value);
    notifyChanged();
  }
}

class _QualitySwitchEntry {
  final String key;
  final String title;
  final String subtitle;
  final bool Function() getter;

  const _QualitySwitchEntry({
    required this.key,
    required this.title,
    required this.subtitle,
    required this.getter,
  });
}

/// 视频品质评分设置页：集中管理 8 个数据完整页面的品质徽章独立开关（默认全开）
class BiliQualitySettingPage extends StatefulWidget {
  const BiliQualitySettingPage({super.key});

  @override
  State<BiliQualitySettingPage> createState() => _BiliQualitySettingPageState();
}

class _BiliQualitySettingPageState extends State<BiliQualitySettingPage> {
  static final List<_QualitySwitchEntry> _entries = [
    _QualitySwitchEntry(
      key: SettingBoxKey.qualityBadgeSearch,
      title: '搜索页（综合 / 视频）',
      subtitle: '在视频搜索结果封面左上角显示视频品质标签',
      getter: () => Pref.qualityBadgeSearch,
    ),
    _QualitySwitchEntry(
      key: SettingBoxKey.qualityBadgeCurated,
      title: '首页选推',
      subtitle: '在选推信息流卡片封面左上角显示视频品质标签',
      getter: () => Pref.qualityBadgeCurated,
    ),
    _QualitySwitchEntry(
      key: SettingBoxKey.qualityBadgeHot,
      title: '热门',
      subtitle: '在热门视频列表封面左上角显示视频品质标签',
      getter: () => Pref.qualityBadgeHot,
    ),
    _QualitySwitchEntry(
      key: SettingBoxKey.qualityBadgeRank,
      title: '排行榜 / 分区',
      subtitle: '在排行榜与分区榜单封面左上角显示视频品质标签',
      getter: () => Pref.qualityBadgeRank,
    ),
    _QualitySwitchEntry(
      key: SettingBoxKey.qualityBadgeRelated,
      title: '视频详情页相关视频',
      subtitle: '在播放页下方相关推荐视频封面左上角显示视频品质标签',
      getter: () => Pref.qualityBadgeRelated,
    ),
    _QualitySwitchEntry(
      key: SettingBoxKey.qualityBadgePrecious,
      title: '入站必刷',
      subtitle: '在入站必刷列表封面左上角显示视频品质标签',
      getter: () => Pref.qualityBadgePrecious,
    ),
    _QualitySwitchEntry(
      key: SettingBoxKey.qualityBadgeWeekly,
      title: '每周必看',
      subtitle: '在每周必看列表封面左上角显示视频品质标签',
      getter: () => Pref.qualityBadgeWeekly,
    ),
    _QualitySwitchEntry(
      key: SettingBoxKey.qualityBadgeSpaceSearch,
      title: 'UP 主空间内视频搜索',
      subtitle: '在空间内搜索视频结果封面左上角显示视频品质标签',
      getter: () => Pref.qualityBadgeSpaceSearch,
    ),
  ];

  bool get _allEnabled => _entries.every((e) => e.getter());

  Future<void> _setAll(bool value) async {
    for (final entry in _entries) {
      await GStorage.setting.put(entry.key, value);
    }
    BiliQualityPrefs.notifyChanged();
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = ColorScheme.of(context);
    final viewPadding = MediaQuery.viewPaddingOf(context);

    return SimpleScaffold(
      appBar: AppBar(
        title: const Text('视频品质评分'),
        actions: [
          TextButton(
            onPressed: () => _setAll(!_allEnabled),
            child: Text(_allEnabled ? '全部关闭' : '全部开启'),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: ListView(
        padding: EdgeInsets.only(bottom: 24 + viewPadding.bottom),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: Text(
              '仅在接口返回完整播放、点赞、收藏、评论数据的页面提供品质评分与标签展示。'
              '关闭对应开关后将跳过评分计算，点击或长按标签可查看三层评分拆解明细。',
              style: TextStyle(
                fontSize: 12.5,
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          SwitchListTile(
            title: Text(
              '标签可见范围：${Pref.qualityBadgeFullMode ? '📑 全部展示' : '✨ 仅精选'}',
            ),
            subtitle: Text(
              '关闭后切换为「仅精选」，隐藏「稳健良作」与「样本较少」（全局 8 页生效）',
              style: TextStyle(
                fontSize: 12,
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            value: Pref.qualityBadgeFullMode,
            onChanged: (val) async {
              await BiliQualityPrefs.setEnabled(
                SettingBoxKey.qualityBadgeFullMode,
                val,
              );
              if (mounted) setState(() {});
            },
          ),
          SwitchListTile(
            title: const Text('封面显性评分'),
            subtitle: Text(
              '在封面品质标签右侧显示综合参考分（关闭后仅隐藏封面数字，点击标签仍可看明细）',
              style: TextStyle(
                fontSize: 12,
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            value: Pref.qualityBadgeShowScore,
            onChanged: (val) async {
              await BiliQualityPrefs.setEnabled(
                SettingBoxKey.qualityBadgeShowScore,
                val,
              );
              if (mounted) setState(() {});
            },
          ),
          const Divider(height: 16),
          for (final entry in _entries)
            SwitchListTile(
              title: Text(entry.title),
              subtitle: Text(
                entry.subtitle,
                style: TextStyle(
                  fontSize: 12,
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              value: entry.getter(),
              onChanged: (val) async {
                await BiliQualityPrefs.setEnabled(entry.key, val);
                if (mounted) setState(() {});
              },
            ),
        ],
      ),
    );
  }
}
