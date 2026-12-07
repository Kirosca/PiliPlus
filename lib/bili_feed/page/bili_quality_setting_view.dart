import 'package:PiliPlus/bili_feed/core/bili_quality_rules_manager.dart';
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
      subtitle: '在视频搜索结果封面左上角显示品质评分徽章',
      getter: () => Pref.qualityBadgeSearch,
    ),
    _QualitySwitchEntry(
      key: SettingBoxKey.qualityBadgeCurated,
      title: '首页选推',
      subtitle: '在选推信息流卡片封面左上角显示品质评分徽章',
      getter: () => Pref.qualityBadgeCurated,
    ),
    _QualitySwitchEntry(
      key: SettingBoxKey.qualityBadgeHot,
      title: '热门',
      subtitle: '在热门视频列表封面左上角显示品质评分徽章',
      getter: () => Pref.qualityBadgeHot,
    ),
    _QualitySwitchEntry(
      key: SettingBoxKey.qualityBadgeRank,
      title: '排行榜 / 分区',
      subtitle: '在排行榜与分区榜单封面左上角显示品质评分徽章',
      getter: () => Pref.qualityBadgeRank,
    ),
    _QualitySwitchEntry(
      key: SettingBoxKey.qualityBadgeRelated,
      title: '视频详情页相关视频',
      subtitle: '在播放页下方相关推荐视频封面左上角显示品质评分徽章',
      getter: () => Pref.qualityBadgeRelated,
    ),
    _QualitySwitchEntry(
      key: SettingBoxKey.qualityBadgePrecious,
      title: '入站必刷',
      subtitle: '在入站必刷列表封面左上角显示品质评分徽章',
      getter: () => Pref.qualityBadgePrecious,
    ),
    _QualitySwitchEntry(
      key: SettingBoxKey.qualityBadgeWeekly,
      title: '每周必看',
      subtitle: '在每周必看列表封面左上角显示品质评分徽章',
      getter: () => Pref.qualityBadgeWeekly,
    ),
    _QualitySwitchEntry(
      key: SettingBoxKey.qualityBadgeSpaceSearch,
      title: 'UP 主空间内视频搜索',
      subtitle: '在空间内搜索视频结果封面左上角显示品质评分徽章',
      getter: () => Pref.qualityBadgeSpaceSearch,
    ),
  ];

  bool _updatingRules = false;

  bool get _allEnabled => _entries.every((e) => e.getter());

  Future<void> _setAll(bool value) async {
    for (final entry in _entries) {
      await GStorage.setting.put(entry.key, value);
    }
    BiliQualityPrefs.notifyChanged();
    if (mounted) setState(() {});
  }

  Future<void> _refreshExternalRules() async {
    if (_updatingRules) return;
    setState(() => _updatingRules = true);
    try {
      final res = await BiliQualityRulesManager.instance.refresh(force: true);
      if (res.updated) {
        SmartDialog.showToast(
          '评分规则已更新至 v${BiliQualityRulesManager.instance.activeVersion}'
          '（${BiliQualityRulesManager.instance.activeSource}）',
        );
      } else {
        SmartDialog.showToast('未获取到新规则：${res.error ?? "请检查网络或自定义链接"}');
      }
    } finally {
      if (mounted) setState(() => _updatingRules = false);
    }
  }

  Future<void> _editCustomRuleUrl() async {
    final manager = BiliQualityRulesManager.instance;
    final controller = TextEditingController(text: manager.customUrl);
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('自定义评分规则链接'),
        content: TextField(
          controller: controller,
          maxLines: 3,
          decoration: const InputDecoration(
            hintText: '留空则按默认顺序使用 Gitee → jsDelivr → GitHub 镜像',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () {
              controller.clear();
              Navigator.of(ctx).pop(true);
            },
            child: const Text('清空'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('保存并拉取'),
          ),
        ],
      ),
    );
    final nextUrl = controller.text.trim();
    controller.dispose();
    if (saved == true) {
      await manager.setCustomUrl(nextUrl);
      if (mounted) setState(() {});
      await _refreshExternalRules();
    }
  }

  Future<void> _importRuleJsonDialog() async {
    final controller = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('粘贴 JSON 导入评分规则'),
        content: TextField(
          controller: controller,
          maxLines: 8,
          decoration: const InputDecoration(
            hintText: '粘贴完整的 quality_scoring_rules.json 内容（schemaVersion = 1）',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('导入生效'),
          ),
        ],
      ),
    );
    final raw = controller.text;
    controller.dispose();
    if (confirmed == true) {
      final ok = await BiliQualityRulesManager.instance.importFromJsonText(raw);
      if (ok) {
        SmartDialog.showToast(
          '已导入外部规则 v${BiliQualityRulesManager.instance.activeVersion}',
        );
        if (mounted) setState(() {});
      } else {
        SmartDialog.showToast('JSON 格式或校验失败，已保持原规则不变');
      }
    }
  }

  Future<void> _resetToBuiltinRules() async {
    await BiliQualityRulesManager.instance.resetToBuiltin();
    SmartDialog.showToast(
      '已恢复内置默认规则 v${BiliQualityRulesManager.instance.activeVersion}',
    );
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
              '仅在接口返回完整播放、点赞、收藏、评论数据的页面提供品质评分与徽章展示。'
              '关闭对应开关后将跳过评分计算，点击或长按徽章可查看三层评分拆解明细。',
              style: TextStyle(
                fontSize: 12.5,
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ),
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
          const Divider(height: 24),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
            child: Text(
              '外部评分规则（免更新 APK 热更新）',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: colorScheme.primary,
              ),
            ),
          ),
          ListTile(
            title: Text(
              '当前生效规则：v${BiliQualityRulesManager.instance.activeVersion}',
            ),
            subtitle: Text(
              '来源：${BiliQualityRulesManager.instance.activeSource}'
              '${BiliQualityRulesManager.instance.updatedAt.isNotEmpty ? '\n规则时间：${BiliQualityRulesManager.instance.updatedAt}' : ''}',
              style: TextStyle(
                fontSize: 12,
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            trailing: _updatingRules
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : TextButton(
                    onPressed: _refreshExternalRules,
                    child: const Text('立即更新'),
                  ),
          ),
          ListTile(
            title: const Text('自定义规则 JSON 链接'),
            subtitle: Text(
              BiliQualityRulesManager.instance.customUrl.isNotEmpty
                  ? BiliQualityRulesManager.instance.customUrl
                  : '默认多源自动降级：Gitee 国内镜像 → jsDelivr → GitHub Raw',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            onTap: _editCustomRuleUrl,
          ),
          ListTile(
            title: const Text('粘贴 JSON 导入规则（离线兜底）'),
            subtitle: Text(
              '无法访问外部链接时，可直接粘贴 quality_scoring_rules.json 生效',
              style: TextStyle(
                fontSize: 12,
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            onTap: _importRuleJsonDialog,
          ),
          if (BiliQualityRulesManager.instance.isUsingExternal)
            ListTile(
              title: const Text('恢复内置默认规则'),
              subtitle: Text(
                '清除本地缓存的外部规则，回退至 APK 内置默认版本',
                style: TextStyle(
                  fontSize: 12,
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              onTap: _resetToBuiltinRules,
            ),
        ],
      ),
    );
  }
}
