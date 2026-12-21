import 'package:PiliPlus/bili_feed/core/bili_quality_rules_updater.dart';
import 'package:PiliPlus/common/widgets/scaffold/simple_scaffold.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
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
  bool _checkingRules = false;

  Future<void> _onCheckRulesUpdate() async {
    if (_checkingRules) return;
    setState(() => _checkingRules = true);
    try {
      final result = await BiliQualityRulesUpdater.checkForUpdatesNow();
      switch (result.status) {
        case QualityRulesCheckStatus.updated:
          SmartDialog.showToast(
            '评分规则已更新至 v${result.version}'
            '${result.sourceName != null ? '（${result.sourceName}）' : ''}',
          );
        case QualityRulesCheckStatus.alreadyLatest:
          SmartDialog.showToast('当前已是最新评分规则（v${result.version}）');
        case QualityRulesCheckStatus.failed:
          SmartDialog.showToast('检查更新失败，请稍后重试');
      }
    } finally {
      if (mounted) setState(() => _checkingRules = false);
    }
  }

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

    Future<void> setFullMode(bool value) async {
      await BiliQualityPrefs.setEnabled(
        SettingBoxKey.qualityBadgeFullMode,
        value,
      );
      if (mounted) setState(() {});
    }

    Future<void> setShowScore(bool value) async {
      await BiliQualityPrefs.setEnabled(
        SettingBoxKey.qualityBadgeShowScore,
        value,
      );
      if (mounted) setState(() {});
    }

    Widget switchTrailing({
      required bool value,
      required ValueChanged<bool> onChanged,
    }) {
      return Transform.scale(
        scale: 0.8,
        alignment: .centerRight,
        child: Switch(value: value, onChanged: onChanged),
      );
    }

    return SimpleScaffold(
      appBar: AppBar(title: const Text('视频品质评分')),
      body: ListView(
        padding: EdgeInsets.only(bottom: 24 + viewPadding.bottom),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: Text(
              '1. 仅在接口返回完整数据的页面中展示\n'
              '2. 总开关与搜索页内的「视频品质标签」开关同步\n'
              '3. 关闭后跳过评分计算，点击或长按标签可查看评分明细',
              style: TextStyle(
                fontSize: 12.5,
                height: 1.5,
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          ListTile(
            title: const Text('🏷️ 视频品质标签'),
            trailing: switchTrailing(
              value: masterEnabled,
              onChanged: setMaster,
            ),
            onTap: () => setMaster(!masterEnabled),
          ),
          ListTile(
            title: Row(
              children: [
                SizedBox(
                  width: 24,
                  child: Text(
                    '├─',
                    style: TextStyle(
                      fontSize: 14,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                Expanded(
                  child: Text(
                    '标签可见范围：${Pref.qualityBadgeFullMode ? '📑 全部展示' : '✨ 仅精选'}',
                    style: TextStyle(
                      fontSize: 14,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
            subtitle: Padding(
              padding: const EdgeInsets.only(left: 25),
              child: Text(
                '关闭后切换为「仅精选」，隐藏「稳健良作」与「样本较少」',
                style: TextStyle(
                  fontSize: 12,
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            trailing: switchTrailing(
              value: Pref.qualityBadgeFullMode,
              onChanged: setFullMode,
            ),
            onTap: () => setFullMode(!Pref.qualityBadgeFullMode),
          ),
          ListTile(
            title: Row(
              children: [
                SizedBox(
                  width: 24,
                  child: Text(
                    '└─',
                    style: TextStyle(
                      fontSize: 14,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                Expanded(
                  child: Text(
                    '封面显性评分',
                    style: TextStyle(
                      fontSize: 14,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
            subtitle: Padding(
              padding: const EdgeInsets.only(left: 25),
              child: Text(
                '在封面品质标签右侧显示综合参考分（关闭后仅隐藏封面数字，点击标签仍可看明细）',
                style: TextStyle(
                  fontSize: 12,
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            trailing: switchTrailing(
              value: Pref.qualityBadgeShowScore,
              onChanged: setShowScore,
            ),
            onTap: () => setShowScore(!Pref.qualityBadgeShowScore),
          ),
          const Divider(height: 24, indent: 16, endIndent: 16),
          Obx(() {
            BiliQualityRulesUpdater.stateVersion.value;
            final version = BiliQualityRulesUpdater.activeConfig.rulesVersion;
            final sourceLabel = BiliQualityRulesUpdater.isUsingCachedRules
                ? '热更新'
                : '内置';
            final pending = BiliQualityRulesUpdater.pendingNextLaunchVersion;
            final subtitle = pending != null
                ? '当前版本：v$version（$sourceLabel）· 已有新版本 v$pending 待生效'
                : '当前版本：v$version（$sourceLabel），每次启动后台静默同步';
            return ListTile(
              title: const Text('📐 评分规则热更新'),
              subtitle: Text(
                subtitle,
                style: TextStyle(
                  fontSize: 12,
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              trailing: _checkingRules
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : TextButton(
                      onPressed: _onCheckRulesUpdate,
                      child: const Text('检查更新'),
                    ),
            );
          }),
        ],
      ),
    );
  }
}
