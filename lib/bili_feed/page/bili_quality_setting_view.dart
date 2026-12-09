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

/// 视频品质评分设置页：总开关 + 标签可见范围 + 封面显性评分
class BiliQualitySettingPage extends StatefulWidget {
  const BiliQualitySettingPage({super.key});

  @override
  State<BiliQualitySettingPage> createState() => _BiliQualitySettingPageState();
}

class _BiliQualitySettingPageState extends State<BiliQualitySettingPage> {
  @override
  Widget build(BuildContext context) {
    final colorScheme = ColorScheme.of(context);
    final viewPadding = MediaQuery.viewPaddingOf(context);
    final masterEnabled = Pref.qualityBadgeEnabled;

    Future<void> setMaster(bool value) async {
      await BiliQualityPrefs.setEnabled(
        SettingBoxKey.qualityBadgeEnabled,
        value,
      );
      if (mounted) setState(() {});
    }

    return SimpleScaffold(
      appBar: AppBar(title: const Text('视频品质评分')),
      body: ListView(
        padding: EdgeInsets.only(bottom: 24 + viewPadding.bottom),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: Text(
              '仅在接口返回完整播放、点赞、收藏、评论数据的页面提供品质评分与标签展示。'
              '总开关与搜索页内的「视频品质标签（全局）」开关同步；'
              '关闭后将跳过评分计算，点击或长按标签可查看三层评分拆解明细。',
              style: TextStyle(
                fontSize: 12.5,
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          SwitchListTile(
            title: const Text(
              '🏷️ 视频品质标签',
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
            value: masterEnabled,
            onChanged: setMaster,
          ),
          const Divider(height: 16),
          SwitchListTile(
            title: Text(
              '标签可见范围：${Pref.qualityBadgeFullMode ? '📑 全部展示' : '✨ 仅精选'}',
            ),
            subtitle: Text(
              '关闭后切换为「仅精选」，隐藏「稳健良作」与「样本较少」',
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
        ],
      ),
    );
  }
}
