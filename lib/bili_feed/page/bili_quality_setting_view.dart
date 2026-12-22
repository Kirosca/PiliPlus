import 'package:PiliPlus/bili_feed/core/bili_quality_rules_config.dart';
import 'package:PiliPlus/bili_feed/core/bili_quality_rules_updater.dart';
import 'package:PiliPlus/bili_feed/core/bili_quality_scoring.dart';
import 'package:PiliPlus/common/widgets/scaffold/simple_scaffold.dart';
import 'package:PiliPlus/common/widgets/video_card/quality_badge.dart';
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
  void _showRulesUpdateSheet() {
    bool checking = false;
    int selectedTab = 0; // 0: 更新记录, 1: 评分体系
    showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.85,
      ),
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheetState) {
          final colorScheme = ColorScheme.of(context);
          final bottomInset = MediaQuery.viewPaddingOf(context).bottom;

          Future<void> onCheck() async {
            if (checking) return;
            setSheetState(() => checking = true);
            try {
              final result =
                  await BiliQualityRulesUpdater.checkForUpdatesNow();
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
              if (sheetContext.mounted) {
                setSheetState(() => checking = false);
              }
            }
          }

          return Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + bottomInset),
            child: Obx(() {
              BiliQualityRulesUpdater.stateVersion.value;
              final config = BiliQualityRulesUpdater.activeConfig;
              final version = config.rulesVersion;
              final pending = BiliQualityRulesUpdater.pendingNextLaunchVersion;
              final isLatest = BiliQualityRulesUpdater.isLatestConfirmed;
              final ruleVerText = pending != null
                  ? '规则 v$version（新版本 v$pending 待生效）'
                  : isLatest
                  ? '规则 v$version（最新版）'
                  : '规则 v$version';

              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              '📐 评分规则与体系',
                              style: TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '引擎 v$qualityScoringVersion · $ruleVerText',
                              style: TextStyle(
                                fontSize: 12,
                                color: colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      FilledButton.tonalIcon(
                        onPressed: checking ? null : onCheck,
                        style: FilledButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                        ),
                        icon: checking
                            ? const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.refresh_rounded, size: 16),
                        label: Text(checking ? '检查中' : '检查更新'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  SegmentedButton<int>(
                    segments: const [
                      ButtonSegment<int>(
                        value: 0,
                        icon: Icon(Icons.history_rounded, size: 16),
                        label: Text('更新记录'),
                      ),
                      ButtonSegment<int>(
                        value: 1,
                        icon: Icon(Icons.analytics_outlined, size: 16),
                        label: Text('评分体系'),
                      ),
                    ],
                    selected: {selectedTab},
                    onSelectionChanged: (s) =>
                        setSheetState(() => selectedTab = s.first),
                  ),
                  const SizedBox(height: 12),
                  Flexible(
                    child: SingleChildScrollView(
                      child: selectedTab == 0
                          ? _buildChangelogSection(config, colorScheme)
                          : _buildScoringSystemSection(config, colorScheme),
                    ),
                  ),
                ],
              );
            }),
          );
        },
      ),
    );
  }

  Widget _buildChangelogSection(
    BiliQualityRulesConfig config,
    ColorScheme colorScheme,
  ) {
    final entries = config.changelog;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (int i = 0; i < entries.length; i++) ...[
          if (i > 0) const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.45),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      'v${entries[i].version}',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: i == 0
                            ? colorScheme.primary
                            : colorScheme.onSurface,
                      ),
                    ),
                    if (entries[i].date.isNotEmpty) ...[
                      const SizedBox(width: 8),
                      Text(
                        entries[i].date,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 6),
                for (final change in entries[i].changes)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 3),
                    child: Text(
                      '• $change',
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.45,
                        color: colorScheme.onSurface,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  static const Map<String, String> _tierLabels = {
    'q-hall-of-fame': 'T0 顶峰',
    'q-viral-short': 'T0/T1 短片',
    'q-hardcore': 'T1 收藏向',
    'q-high-reputation': 'T1 好评向',
    'q-balanced-masterpiece': 'T1.5 六边形',
    'q-hidden-gem': '小众破格',
    'q-routine': 'T3 基准兜底',
    'q-opinion-storm': '热度 · 弹幕+评论',
    'q-heated-debate': '热度 · 评论向',
    'q-danmaku-carnival': '热度 · 弹幕向',
    'q-warning': '避坑预警',
    'q-low-sample': '置信度保护',
  };

  Widget _buildScoringSystemSection(
    BiliQualityRulesConfig config,
    ColorScheme colorScheme,
  ) {
    final optionByKey = {
      for (final opt in qualityFilterOptions)
        if (!opt.isAll) opt.key: opt,
    };

    Widget buildGroupHeader(String title) {
      return Padding(
        padding: const EdgeInsets.only(top: 12, bottom: 8),
        child: Text(
          title,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            color: colorScheme.primary,
          ),
        ),
      );
    }

    Widget buildTierCard({
      required String keyName,
      required String label,
      required String criteria,
      bool isWarning = false,
    }) {
      final tierTag = _tierLabels[keyName];
      final band = config.tierBands[keyName];
      return Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.all(11),
        decoration: BoxDecoration(
          color: isWarning
              ? colorScheme.errorContainer.withValues(alpha: 0.35)
              : colorScheme.surfaceContainerHighest.withValues(alpha: 0.4),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                QualityBadge.buildLabelText(
                  label,
                  baseStyle: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: colorScheme.onSurface,
                  ),
                ),
                if (tierTag != null) ...[
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 1.5,
                    ),
                    decoration: BoxDecoration(
                      color: isWarning
                          ? colorScheme.error.withValues(alpha: 0.14)
                          : colorScheme.secondaryContainer.withValues(
                              alpha: 0.75,
                            ),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      tierTag,
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w600,
                        color: isWarning
                            ? colorScheme.error
                            : colorScheme.onSecondaryContainer,
                      ),
                    ),
                  ),
                ],
                const Spacer(),
                if (band != null)
                  Text(
                    '${band.min}~${band.max} 分',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: isWarning
                          ? colorScheme.error
                          : colorScheme.primary,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              criteria,
              style: TextStyle(
                fontSize: 11.5,
                height: 1.45,
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            if (!isWarning && keyName != 'q-low-sample') ...[
              const SizedBox(height: 4),
              Text(
                '赛道权重：${formatTrackWeights(keyName, config: config)}',
                style: TextStyle(
                  fontSize: 11,
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ],
        ),
      );
    }

    const pyramidKeys = [
      'q-hall-of-fame',
      'q-viral-short',
      'q-hardcore',
      'q-high-reputation',
      'q-balanced-masterpiece',
      'q-hidden-gem',
      'q-routine',
    ];
    const heatKeys = [
      'q-opinion-storm',
      'q-heated-debate',
      'q-danmaku-carnival',
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: colorScheme.secondaryContainer.withValues(alpha: 0.45),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '三层品质评分模型（v$qualityScoringVersion）',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: colorScheme.onSecondaryContainer,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                '综合分 = 品级稀有度底分 + 赛道表现浮动分 + 词条加减分（上限 +${config.scoreModel.maxBonusTotal}，最终锚定在各品级区间内）。\n'
                '互动率经时长（基准 ${config.metrics.durBaseMinutes.toStringAsFixed(0)} 分钟）与高播放量稀释修正，并做贝叶斯平滑防止极小样本虚高。',
                style: TextStyle(
                  fontSize: 12,
                  height: 1.5,
                  color: colorScheme.onSecondaryContainer,
                ),
              ),
            ],
          ),
        ),
        buildGroupHeader('一、正向内容质量金字塔（7 级）'),
        for (final key in pyramidKeys)
          if (optionByKey[key] case final opt?)
            buildTierCard(
              keyName: opt.key,
              label: opt.label,
              criteria: opt.criteria,
            ),
        buildGroupHeader('二、互动与话题热度象限（3 级）'),
        for (final key in heatKeys)
          if (optionByKey[key] case final opt?)
            buildTierCard(
              keyName: opt.key,
              label: opt.label,
              criteria: opt.criteria,
            ),
        buildGroupHeader('三、置信度与避坑预警（2 级）'),
        buildTierCard(
          keyName: 'q-warning',
          label: '⚠️ 谨慎观看',
          criteria: '播放 ≥ 3000 但赞播比与藏播比同时低于避坑线，提示高播放低口碑、含金量偏低。',
          isWarning: true,
        ),
        if (optionByKey['q-low-sample'] case final lowSample?)
          buildTierCard(
            keyName: lowSample.key,
            label: lowSample.label,
            criteria: lowSample.criteria,
          ),
      ],
    );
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
      appBar: AppBar(
        title: const Text('视频品质评分'),
        actions: [
          Obx(() {
            BiliQualityRulesUpdater.stateVersion.value;
            final hasPending =
                BiliQualityRulesUpdater.pendingNextLaunchVersion != null;
            return IconButton(
              tooltip: '评分规则热更新',
              onPressed: _showRulesUpdateSheet,
              icon: Badge(
                isLabelVisible: hasPending,
                child: const Icon(Icons.cloud_sync_outlined),
              ),
            );
          }),
          const SizedBox(width: 4),
        ],
      ),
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
        ],
      ),
    );
  }
}
