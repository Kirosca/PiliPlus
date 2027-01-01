import 'dart:async';

import 'package:PiliPlus/bili_feed/core/bili_feed_request_scheduler.dart';
import 'package:PiliPlus/bili_feed/core/bili_route_history_observer.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_channel.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_group.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_preset_templates.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_rule.dart';
import 'package:PiliPlus/bili_feed/page/bili_feed_controller.dart';
import 'package:PiliPlus/bili_feed/page/bili_feed_setting_view.dart';
import 'package:PiliPlus/common/widgets/dialog/export_import.dart';
import 'package:PiliPlus/common/widgets/dialog/simple_dialog_option.dart';
import 'package:PiliPlus/common/widgets/scaffold/simple_scaffold.dart';
import 'package:PiliPlus/models/common/nav_bar_config.dart';
import 'package:PiliPlus/pages/home/controller.dart';
import 'package:PiliPlus/pages/main/controller.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:PiliPlus/utils/utils.dart';
import 'package:flutter/services.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

/// 顶层拖拽载荷（独立频道或一级分组父卡）
class _DraggedTopItem {
  final BiliFeedTopLevelItem item;
  final int fromIndex;

  const _DraggedTopItem({
    required this.item,
    required this.fromIndex,
  });
}

/// 选推频道管理页：支持新建、重命名、启停、可视化文件夹分组、拖拽排序/悬停合并、多选合并、删除及进入规则设置
class BiliFeedChannelsPage extends StatefulWidget {
  const BiliFeedChannelsPage({super.key});

  @override
  State<BiliFeedChannelsPage> createState() => _BiliFeedChannelsPageState();
}

class _BiliFeedChannelsPageState extends State<BiliFeedChannelsPage> {
  static const Duration _kMergeHoverDelay = Duration(milliseconds: 280);

  List<BiliFeedChannel> channels = [];
  List<BiliFeedGroup> groups = [];
  final Map<String, List<BiliFeedRule>> _channelRules = {};
  final Set<String> _deletedChannelIds = {};
  final Set<String> _expandedGroupIds = {};
  bool _hasChanged = false;

  // 顶层拖拽排序 + 悬停合并状态
  String? _draggingKey;
  int? _hoverInsertIndex;
  String? _pendingMergeKey;
  String? _activeMergeTargetKey;
  Timer? _mergeHoverTimer;

  List<BiliFeedTopLevelItem> get _topLevelItems =>
      BiliFeedStorage.buildTopLevelItems(channels, groups);

  /// 一键返回首页（不切具体选推 Tab，仅切回首页底部导航并弹出中间页）
  void _jumpToHome() {
    if (_hasChanged) {
      _syncHomeTabs();
      _hasChanged = false;
    }
    if (Get.isRegistered<MainController>()) {
      final mainCtr = Get.find<MainController>();
      final homeNavIdx = mainCtr.navigationBars.indexOf(NavigationBarType.home);
      if (homeNavIdx == -1) {
        SmartDialog.showToast(CuratedChannelJumpResult.homeNavHidden.message);
        return;
      }
      if (mainCtr.selectedIndex.value != homeNavIdx) {
        mainCtr.setIndex(homeNavIdx, animate: false);
      }
      mainCtr.barOffset?.value = 0.0;
    }
    if (Get.isRegistered<HomeController>()) {
      Get.find<HomeController>().showTopBar?.value = true;
    }
    BiliRouteHistoryObserver.instance.popDirectlyToFirst(context);
  }

  @override
  void initState() {
    super.initState();
    _loadChannels();
  }

  @override
  void dispose() {
    _mergeHoverTimer?.cancel();
    if (_hasChanged) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _syncHomeTabs();
      });
    }
    super.dispose();
  }

  void _clearDragState() {
    _mergeHoverTimer?.cancel();
    _mergeHoverTimer = null;
    if (_draggingKey != null ||
        _hoverInsertIndex != null ||
        _pendingMergeKey != null ||
        _activeMergeTargetKey != null) {
      setState(() {
        _draggingKey = null;
        _hoverInsertIndex = null;
        _pendingMergeKey = null;
        _activeMergeTargetKey = null;
      });
    }
  }

  void _cancelPendingMerge() {
    _mergeHoverTimer?.cancel();
    _mergeHoverTimer = null;
    _pendingMergeKey = null;
    if (_activeMergeTargetKey != null) {
      setState(() {
        _activeMergeTargetKey = null;
      });
    }
  }

  void _scheduleMergeHover(String targetKey) {
    if (_activeMergeTargetKey == targetKey) return;
    if (_pendingMergeKey == targetKey && _mergeHoverTimer?.isActive == true) {
      return;
    }
    _mergeHoverTimer?.cancel();
    _pendingMergeKey = targetKey;
    if (_hoverInsertIndex != null) {
      setState(() {
        _hoverInsertIndex = null;
      });
    }
    _mergeHoverTimer = Timer(_kMergeHoverDelay, () {
      if (!mounted || _pendingMergeKey != targetKey || _draggingKey == null) {
        return;
      }
      HapticFeedback.selectionClick();
      setState(() {
        _activeMergeTargetKey = targetKey;
        _hoverInsertIndex = null;
      });
    });
  }

  /// 立即清理已删除/关闭频道的控制器并热更新首页 TabBar
  void _syncHomeTabs() {
    final bool isCovered = BiliRouteHistoryObserver.instance.isCoveredByPageRoute;
    for (final id in _deletedChannelIds) {
      BiliFeedRequestScheduler.instance.cancelChannel(id);
      if (!isCovered) {
        final tag = 'curated_$id';
        if (Get.isRegistered<BiliFeedController>(tag: tag)) {
          Get.delete<BiliFeedController>(tag: tag, force: true);
        }
      }
    }
    _deletedChannelIds.clear();
    final disabledGroupIds = <String>{
      for (final g in groups)
        if (!g.enabled) g.id,
    };
    for (final ch in channels) {
      final hiddenByGroup =
          ch.groupId != null && disabledGroupIds.contains(ch.groupId);
      if (!ch.enabled || hiddenByGroup) {
        BiliFeedRequestScheduler.instance.cancelChannel(ch.id);
        if (!isCovered) {
          final tag = 'curated_${ch.id}';
          if (Get.isRegistered<BiliFeedController>(tag: tag)) {
            Get.delete<BiliFeedController>(tag: tag, force: true);
          }
        }
      }
    }
    if (Get.isRegistered<HomeController>()) {
      Get.find<HomeController>().reloadTabs();
      _hasChanged = false;
    }
  }

  void _refreshChannelRules() {
    _channelRules
      ..clear()
      ..addEntries(
        channels.map(
          (ch) => MapEntry(
            ch.id,
            BiliFeedStorage.getRules(channelId: ch.id),
          ),
        ),
      );
  }

  void _loadChannels() {
    channels = BiliFeedStorage.getChannels();
    groups = BiliFeedStorage.getGroups();
    _refreshChannelRules();
    final validGroupIds = groups.map((g) => g.id).toSet();
    _expandedGroupIds.removeWhere((id) => !validGroupIds.contains(id));
    setState(() {});
  }

  Future<void> _saveState({List<BiliFeedTopLevelItem>? topItems}) async {
    _hasChanged = true;
    final saved = topItems != null
        ? await BiliFeedStorage.saveTopLevelItems(topItems)
        : await BiliFeedStorage.saveChannelsAndGroups(
            channels: channels,
            groups: groups,
          );
    channels = saved.channels;
    groups = saved.groups;
    final validGroupIds = groups.map((g) => g.id).toSet();
    _expandedGroupIds.removeWhere((id) => !validGroupIds.contains(id));
    _syncHomeTabs();
  }

  void _openChannelRules(BiliFeedChannel channel) {
    Navigator.of(context)
        .push(
          MaterialPageRoute(
            builder: (_) => BiliFeedSettingPage(
              channelId: channel.id,
              channelName: channel.name,
              entrySource: BiliFeedSettingEntrySource.channelsPage,
            ),
          ),
        )
        .then((_) {
          if (!mounted) return;
          final myRoute = ModalRoute.of(context);
          if (myRoute == null || !myRoute.isActive) return;
          channels = BiliFeedStorage.getChannels();
          groups = BiliFeedStorage.getGroups();
          _refreshChannelRules();
          setState(() {});
        });
  }

  Future<void> _addPresetTemplate(BiliFeedPresetTemplate template) async {
    var ts = DateTime.now().millisecondsSinceEpoch;
    while (channels.any((c) => c.id == '${ts}_${template.id}')) {
      ts++;
    }
    final id = '${ts}_${template.id}';
    final channel = template.buildChannel(
      id: id,
      order: BiliFeedStorage.nextTopLevelOrder(channels, groups),
    );
    final initialRules = template.buildRules(id);
    await BiliFeedStorage.saveRules(initialRules, channelId: id);
    channels.add(channel);
    _channelRules[id] = initialRules;
    await _saveState();
    if (mounted) {
      setState(() {});
    }
    SmartDialog.showToast('已添加频道「${template.name}」');
  }

  Future<void> _addPresetCategoryBatch(BiliFeedPresetCategory category) async {
    final result = await addPresetCategoryAsGroup(category);
    channels = BiliFeedStorage.getChannels();
    groups = BiliFeedStorage.getGroups();
    _refreshChannelRules();
    _expandedGroupIds.add(result.group.id);
    _hasChanged = true;
    _syncHomeTabs();
    if (mounted) {
      setState(() {});
    }
    SmartDialog.showToast(
      '已创建分组「${result.group.name}」（${result.addedChannels.length} 个频道）',
    );
  }

  /// 查找该模板对应的频道；若多次添加过同一模板，按创建时间戳优先返回最后一次添加的那份
  BiliFeedChannel? _findLatestMatchedChannel(BiliFeedPresetTemplate tpl) {
    final suffix = '_${tpl.id}';
    BiliFeedChannel? latestTemplateMatch;
    int latestTs = -1;
    BiliFeedChannel? latestNameMatch;

    for (final c in channels) {
      if (c.id.endsWith(suffix)) {
        final tsPrefix = c.id.substring(0, c.id.length - suffix.length);
        final ts = int.tryParse(tsPrefix) ?? -1;
        if (latestTemplateMatch == null || ts >= latestTs) {
          latestTs = ts;
          latestTemplateMatch = c;
        }
      } else if (c.name.trim() == tpl.name) {
        latestNameMatch = c;
      }
    }
    return latestTemplateMatch ?? latestNameMatch;
  }

  void _showPresetTemplatesSheet() {
    final addingIds = <String>{};
    bool isAddingCategory = false;
    BiliFeedPresetCategory? selectedCategory;
    final listController = ScrollController();
    showModalBottomSheet(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.9,
      ),
      builder: (sheetCtx) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            final colorScheme = ColorScheme.of(context);
            final viewPadding = MediaQuery.viewPaddingOf(context);
            final visibleTemplates = selectedCategory == null
                ? biliFeedPresetTemplates
                : biliFeedPresetTemplates
                      .where((t) => t.category == selectedCategory)
                      .toList(growable: false);
            final nextCategoryGroupName = selectedCategory == null
                ? null
                : BiliFeedGroup.uniqueNameWithSuffix(
                    selectedCategory!.shortGroupName,
                    groups.map((g) => g.name),
                  );

            void selectCategory(BiliFeedPresetCategory? category) {
              if (selectedCategory == category) return;
              selectedCategory = category;
              setSheetState(() {});
              if (listController.hasClients) {
                listController.jumpTo(0);
              }
            }

            Future<void> triggerAdd(
              BiliFeedPresetTemplate tpl, {
              required bool needConfirm,
            }) async {
              if (addingIds.contains(tpl.id) || isAddingCategory) return;
              if (needConfirm) {
                final confirmed = await showDialog<bool>(
                  context: context,
                  builder: (dialogCtx) => AlertDialog(
                    title: const Text('重复添加模板'),
                    content: Text(
                      '当前已有「${tpl.name}」模板频道，确定要再添加一份默认模板吗？',
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.of(dialogCtx).pop(false),
                        child: const Text('取消'),
                      ),
                      FilledButton(
                        onPressed: () => Navigator.of(dialogCtx).pop(true),
                        child: const Text('再添加'),
                      ),
                    ],
                  ),
                );
                if (confirmed != true || !sheetCtx.mounted) return;
              }
              addingIds.add(tpl.id);
              setSheetState(() {});
              try {
                await _addPresetTemplate(tpl);
              } finally {
                addingIds.remove(tpl.id);
                if (sheetCtx.mounted) {
                  setSheetState(() {});
                }
              }
            }

            Future<void> triggerAddCategory() async {
              final cat = selectedCategory;
              if (cat == null || isAddingCategory) return;
              final baseGroupName = cat.shortGroupName;
              final hasSameNameGroup = groups.any(
                (g) => g.name.trim() == baseGroupName,
              );
              if (hasSameNameGroup) {
                final nextName = BiliFeedGroup.uniqueNameWithSuffix(
                  baseGroupName,
                  groups.map((g) => g.name),
                );
                final confirmed = await showDialog<bool>(
                  context: context,
                  builder: (dialogCtx) => AlertDialog(
                    title: const Text('重复添加分类分组'),
                    content: Text(
                      '当前已有「$baseGroupName」一级分组，确定要再新建「$nextName」（共 ${visibleTemplates.length} 套模板副本）吗？',
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.of(dialogCtx).pop(false),
                        child: const Text('取消'),
                      ),
                      FilledButton(
                        onPressed: () => Navigator.of(dialogCtx).pop(true),
                        child: const Text('再添加'),
                      ),
                    ],
                  ),
                );
                if (confirmed != true || !sheetCtx.mounted) return;
              }
              isAddingCategory = true;
              setSheetState(() {});
              try {
                await _addPresetCategoryBatch(cat);
              } finally {
                isAddingCategory = false;
                if (sheetCtx.mounted) {
                  setSheetState(() {});
                }
              }
            }

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        '预设频道模板库',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '一键添加开箱即用的精选选推频道，添加后可随时自由编辑规则或删除。',
                        style: TextStyle(
                          fontSize: 12,
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                  child: Row(
                    spacing: 8,
                    children: [
                      ChoiceChip(
                        label: const Text('全部'),
                        selected: selectedCategory == null,
                        onSelected: (_) => selectCategory(null),
                        visualDensity: VisualDensity.compact,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      for (final cat in BiliFeedPresetCategory.values)
                        ChoiceChip(
                          label: Text(cat.label),
                          selected: selectedCategory == cat,
                          onSelected: (_) => selectCategory(cat),
                          visualDensity: VisualDensity.compact,
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                        ),
                    ],
                  ),
                ),
                if (selectedCategory != null && nextCategoryGroupName != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: colorScheme.primaryContainer.withValues(
                          alpha: 0.45,
                        ),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.create_new_folder_outlined,
                            size: 18,
                            color: colorScheme.primary,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '打包为一级分组「$nextCategoryGroupName」（共 ${visibleTemplates.length} 套）',
                              style: TextStyle(
                                fontSize: 12.5,
                                color: colorScheme.onSurface,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          FilledButton.tonal(
                            key: ValueKey(
                              'preset_batch_add_${selectedCategory!.name}',
                            ),
                            onPressed: isAddingCategory
                                ? null
                                : triggerAddCategory,
                            style: FilledButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                              ),
                            ),
                            child: Text(isAddingCategory ? '添加中…' : '一键添加'),
                          ),
                        ],
                      ),
                    ),
                  ),
                const Divider(height: 1),
                Expanded(
                  child: ListView.separated(
                    controller: listController,
                    padding: EdgeInsets.fromLTRB(
                      16,
                      12,
                      16,
                      16 + viewPadding.bottom,
                    ),
                    itemCount: visibleTemplates.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 10),
                    itemBuilder: (context, index) {
                      final tpl = visibleTemplates[index];
                      final matchedChannel = _findLatestMatchedChannel(tpl);
                      final isAdded = matchedChannel != null;
                      final isAdding = addingIds.contains(tpl.id);
                      final badges = tpl.filterBadges;
                      return Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: colorScheme.surfaceContainerHighest.withValues(
                            alpha: 0.35,
                          ),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Wrap(
                                        spacing: 6,
                                        runSpacing: 4,
                                        crossAxisAlignment:
                                            WrapCrossAlignment.center,
                                        children: [
                                          Text(
                                            tpl.name,
                                            style: const TextStyle(
                                              fontSize: 14.5,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                          if (isAdded)
                                            _buildMetaBadge(
                                              colorScheme,
                                              label: '已添加',
                                              highlight: true,
                                            ),
                                        ],
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        tpl.description,
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: colorScheme.onSurfaceVariant,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                if (isAdded) ...[
                                  TextButton(
                                    onPressed: isAdding || isAddingCategory
                                        ? null
                                        : () {
                                            final target = matchedChannel;
                                            Navigator.of(sheetCtx).pop();
                                            _openChannelRules(target);
                                          },
                                    style: TextButton.styleFrom(
                                      visualDensity: VisualDensity.compact,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                      ),
                                    ),
                                    child: const Text('去编辑'),
                                  ),
                                  const SizedBox(width: 4),
                                  OutlinedButton(
                                    onPressed: isAdding || isAddingCategory
                                        ? null
                                        : () => triggerAdd(
                                            tpl,
                                            needConfirm: true,
                                          ),
                                    style: OutlinedButton.styleFrom(
                                      visualDensity: VisualDensity.compact,
                                    ),
                                    child: const Text('再添加'),
                                  ),
                                ] else
                                  FilledButton.tonal(
                                    onPressed: isAdding || isAddingCategory
                                        ? null
                                        : () => triggerAdd(
                                            tpl,
                                            needConfirm: false,
                                          ),
                                    style: FilledButton.styleFrom(
                                      visualDensity: VisualDensity.compact,
                                    ),
                                    child: const Text('添加'),
                                  ),
                              ],
                            ),
                            if (badges.isNotEmpty) ...[
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 6,
                                runSpacing: 4,
                                children: [
                                  for (final b in badges)
                                    _buildMetaBadge(
                                      colorScheme,
                                      label: b,
                                      highlight: b == '仅精选',
                                    ),
                                ],
                              ),
                            ],
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: [
                                for (final kw in tpl.keywords)
                                  _buildRuleChip(colorScheme, label: kw),
                              ],
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ],
            );
          },
        );
      },
    ).whenComplete(
      () => Future<void>.delayed(
        const Duration(milliseconds: 300),
        listController.dispose,
      ),
    );
  }

  void _addChannel() {
    final nameController = TextEditingController();
    BiliFeedChannelType selectedType = BiliFeedChannelType.keyword;
    bool isSubmitting = false;

    showDialog(
      context: context,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            final colorScheme = Theme.of(ctx).colorScheme;

            Future<void> submit() async {
              if (isSubmitting) return;
              final name = nameController.text.trim();
              if (name.isEmpty) {
                SmartDialog.showToast('请输入频道名称');
                return;
              }
              if (!BiliFeedChannel.isNameWithinLimit(name)) {
                SmartDialog.showToast(
                  '频道名称最多 ${BiliFeedChannel.maxNameFullWidth} 个汉字（英文/数字 2 个计 1 字）',
                );
                return;
              }
              isSubmitting = true;
              setDialogState(() {});
              try {
                final id = DateTime.now().millisecondsSinceEpoch.toString();
                final channel = BiliFeedChannel(
                  id: id,
                  name: name,
                  enabled: true,
                  order: BiliFeedStorage.nextTopLevelOrder(channels, groups),
                  channelTypeName: selectedType == BiliFeedChannelType.upSpace
                      ? BiliFeedChannelType.upSpace.name
                      : null,
                );
                final initialRules = <BiliFeedRule>[];
                await BiliFeedStorage.saveRules(
                  initialRules,
                  channelId: id,
                );
                channels.add(channel);
                _channelRules[id] = initialRules;
                await _saveState();
                if (dialogCtx.mounted) {
                  Navigator.of(dialogCtx).pop();
                }
                if (!mounted) return;
                setState(() {});
                _openChannelRules(channel);
              } catch (_) {
                isSubmitting = false;
                if (ctx.mounted) {
                  setDialogState(() {});
                }
                rethrow;
              }
            }

            return AlertDialog(
              title: const Text('新建选推频道'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SegmentedButton<BiliFeedChannelType>(
                    segments: const [
                      ButtonSegment<BiliFeedChannelType>(
                        value: BiliFeedChannelType.keyword,
                        icon: Icon(Icons.search_rounded, size: 16),
                        label: Text('关键词'),
                      ),
                      ButtonSegment<BiliFeedChannelType>(
                        value: BiliFeedChannelType.upSpace,
                        icon: Icon(Icons.person_outline_rounded, size: 16),
                        label: Text('UP主'),
                      ),
                    ],
                    selected: {selectedType},
                    showSelectedIcon: false,
                    onSelectionChanged: isSubmitting
                        ? null
                        : (selection) {
                            if (selection.isEmpty) return;
                            setDialogState(() {
                              selectedType = selection.first;
                            });
                          },
                  ),
                  const SizedBox(height: 8),
                  Text(
                    selectedType == BiliFeedChannelType.upSpace
                        ? '搜索添加指定UP主，获取全部投稿'
                        : '通过-#@等语法规则筛选全站视频',
                    style: TextStyle(
                      fontSize: 12,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 12),
                  ValueListenableBuilder<TextEditingValue>(
                    valueListenable: nameController,
                    builder: (_, value, _) => TextField(
                      controller: nameController,
                      autofocus: true,
                      inputFormatters: const [_FullWidthNameInputFormatter()],
                      textInputAction: TextInputAction.done,
                      onSubmitted: (_) => submit(),
                      decoration: InputDecoration(
                        labelText: '频道名称（显示在首页顶部）',
                        counterText: _formatNameCounter(value.text),
                        border: const OutlineInputBorder(),
                      ),
                    ),
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: isSubmitting
                      ? null
                      : () => Navigator.of(dialogCtx).pop(),
                  child: const Text('取消'),
                ),
                FilledButton(
                  onPressed: isSubmitting ? null : submit,
                  child: const Text('创建'),
                ),
              ],
            );
          },
        );
      },
    ).whenComplete(
      () => Future<void>.delayed(
        const Duration(milliseconds: 300),
        nameController.dispose,
      ),
    );
  }

  void _renameChannel(BiliFeedChannel channel) {
    final nameController = TextEditingController(text: channel.name);
    bool isSubmitting = false;
    showDialog(
      context: context,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            Future<void> submit() async {
              if (isSubmitting) return;
              final newName = nameController.text.trim();
              if (newName.isEmpty) {
                SmartDialog.showToast('频道名称不能为空');
                return;
              }
              if (!BiliFeedChannel.isNameWithinLimit(newName)) {
                SmartDialog.showToast(
                  '频道名称最多 ${BiliFeedChannel.maxNameFullWidth} 个汉字（英文/数字 2 个计 1 字）',
                );
                return;
              }
              isSubmitting = true;
              setDialogState(() {});
              try {
                channel.name = newName;
                await _saveState();
                if (dialogCtx.mounted) {
                  Navigator.of(dialogCtx).pop();
                }
                if (!mounted) return;
                setState(() {});
              } catch (_) {
                isSubmitting = false;
                if (ctx.mounted) {
                  setDialogState(() {});
                }
                rethrow;
              }
            }

            return AlertDialog(
              title: const Text('修改频道名称'),
              content: ValueListenableBuilder<TextEditingValue>(
                valueListenable: nameController,
                builder: (_, value, _) => TextField(
                  controller: nameController,
                  autofocus: true,
                  inputFormatters: const [_FullWidthNameInputFormatter()],
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => submit(),
                  decoration: InputDecoration(
                    labelText: '频道名称',
                    counterText: _formatNameCounter(value.text),
                    border: const OutlineInputBorder(),
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: isSubmitting
                      ? null
                      : () => Navigator.of(dialogCtx).pop(),
                  child: const Text('取消'),
                ),
                FilledButton(
                  onPressed: isSubmitting ? null : submit,
                  child: const Text('保存'),
                ),
              ],
            );
          },
        );
      },
    ).whenComplete(
      () => Future<void>.delayed(
        const Duration(milliseconds: 300),
        nameController.dispose,
      ),
    );
  }

  void _renameGroup(BiliFeedGroup group) {
    final nameController = TextEditingController(text: group.name);
    bool isSubmitting = false;
    showDialog(
      context: context,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            Future<void> submit() async {
              if (isSubmitting) return;
              final newName = nameController.text.trim();
              if (newName.isEmpty) {
                SmartDialog.showToast('分组名称不能为空');
                return;
              }
              if (!BiliFeedChannel.isNameWithinLimit(newName)) {
                SmartDialog.showToast(
                  '分组名称最多 ${BiliFeedChannel.maxNameFullWidth} 个汉字（英文/数字 2 个计 1 字）',
                );
                return;
              }
              isSubmitting = true;
              setDialogState(() {});
              try {
                group.name = newName;
                await _saveState();
                if (dialogCtx.mounted) {
                  Navigator.of(dialogCtx).pop();
                }
                if (!mounted) return;
                setState(() {});
              } catch (_) {
                isSubmitting = false;
                if (ctx.mounted) {
                  setDialogState(() {});
                }
                rethrow;
              }
            }

            return AlertDialog(
              title: const Text('重命名一级分组'),
              content: ValueListenableBuilder<TextEditingValue>(
                valueListenable: nameController,
                builder: (_, value, _) => TextField(
                  controller: nameController,
                  autofocus: true,
                  inputFormatters: const [_FullWidthNameInputFormatter()],
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => submit(),
                  decoration: InputDecoration(
                    labelText: '一级 Tab 名称',
                    counterText: _formatNameCounter(value.text),
                    border: const OutlineInputBorder(),
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: isSubmitting
                      ? null
                      : () => Navigator.of(dialogCtx).pop(),
                  child: const Text('取消'),
                ),
                FilledButton(
                  onPressed: isSubmitting ? null : submit,
                  child: const Text('保存'),
                ),
              ],
            );
          },
        );
      },
    ).whenComplete(
      () => Future<void>.delayed(
        const Duration(milliseconds: 300),
        nameController.dispose,
      ),
    );
  }

  /// 拖动两个独立频道合并后弹窗设置新的一级分组名称
  void _promptCreateGroupFromMerge({
    required BiliFeedChannel dragged,
    required BiliFeedChannel target,
  }) {
    final nameController = TextEditingController();
    bool isSubmitting = false;
    showDialog(
      context: context,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            Future<void> submit() async {
              if (isSubmitting) return;
              final groupName = nameController.text.trim();
              if (groupName.isEmpty) {
                SmartDialog.showToast('请输入一级分组名称');
                return;
              }
              if (!BiliFeedChannel.isNameWithinLimit(groupName)) {
                SmartDialog.showToast(
                  '分组名称最多 ${BiliFeedChannel.maxNameFullWidth} 个汉字（英文/数字 2 个计 1 字）',
                );
                return;
              }
              isSubmitting = true;
              setDialogState(() {});
              try {
                final merged = BiliFeedGroupOps.mergeTwoStandalone(
                  currentTopItems: _topLevelItems,
                  draggedChannelId: dragged.id,
                  targetChannelId: target.id,
                  groupName: groupName,
                );
                _expandedGroupIds.add(merged.group.id);
                await _saveState(topItems: merged.topItems);
                if (dialogCtx.mounted) {
                  Navigator.of(dialogCtx).pop();
                }
                if (!mounted) return;
                setState(() {});
                SmartDialog.showToast('已合并为一级分组「${merged.group.name}」');
              } catch (_) {
                isSubmitting = false;
                if (ctx.mounted) {
                  setDialogState(() {});
                }
                rethrow;
              }
            }

            return AlertDialog(
              title: const Text('设置一级选推名称'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '将「${target.name}」与「${dragged.name}」合并为同一个一级 Tab，点进后通过悬浮二级栏切换。',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: ColorScheme.of(ctx).onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 12),
                  ValueListenableBuilder<TextEditingValue>(
                    valueListenable: nameController,
                    builder: (_, value, _) => TextField(
                      controller: nameController,
                      autofocus: true,
                      inputFormatters: const [_FullWidthNameInputFormatter()],
                      textInputAction: TextInputAction.done,
                      onSubmitted: (_) => submit(),
                      decoration: InputDecoration(
                        labelText: '一级 Tab 名称',
                        hintText: '例如：知识、国风',
                        counterText: _formatNameCounter(value.text),
                        border: const OutlineInputBorder(),
                      ),
                    ),
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: isSubmitting
                      ? null
                      : () => Navigator.of(dialogCtx).pop(),
                  child: const Text('取消'),
                ),
                FilledButton(
                  onPressed: isSubmitting ? null : submit,
                  child: const Text('合并'),
                ),
              ],
            );
          },
        );
      },
    ).whenComplete(
      () => Future<void>.delayed(
        const Duration(milliseconds: 300),
        nameController.dispose,
      ),
    );
  }

  Future<void> _addStandaloneToExistingGroup({
    required BiliFeedChannel dragged,
    required BiliFeedGroup targetGroup,
  }) async {
    final nextTop = BiliFeedGroupOps.addStandaloneToGroup(
      currentTopItems: _topLevelItems,
      draggedChannelId: dragged.id,
      targetGroupId: targetGroup.id,
    );
    _expandedGroupIds.add(targetGroup.id);
    await _saveState(topItems: nextTop);
    if (mounted) {
      setState(() {});
      SmartDialog.showToast('已将「${dragged.name}」加入「${targetGroup.name}」');
    }
  }

  Future<void> _removeChannelFromGroup(BiliFeedChannel channel) async {
    final nextTop = BiliFeedGroupOps.removeChannelFromGroup(
      currentTopItems: _topLevelItems,
      channelId: channel.id,
    );
    await _saveState(topItems: nextTop);
    if (mounted) {
      setState(() {});
      SmartDialog.showToast('已将「${channel.name}」移出分组');
    }
  }

  Future<void> _dissolveGroup(BiliFeedGroup group) async {
    final nextTop = BiliFeedGroupOps.dissolveGroup(
      currentTopItems: _topLevelItems,
      groupId: group.id,
    );
    _expandedGroupIds.remove(group.id);
    await _saveState(topItems: nextTop);
    if (mounted) {
      setState(() {});
      SmartDialog.showToast('已解散分组「${group.name}」，所有频道已恢复独立');
    }
  }

  void _deleteGroupAndChannels(BiliFeedGroupItem groupItem) {
    final remainingCount = channels.length - groupItem.channels.length;
    if (remainingCount < 1) {
      SmartDialog.showToast('至少保留一个选推频道（若不需要可关闭开关或先解散分组）');
      return;
    }
    bool isSubmitting = false;
    showDialog(
      context: context,
      builder: (dialogCtx) {
        final colorScheme = Theme.of(dialogCtx).colorScheme;
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            return AlertDialog(
              title: const Text('删除分组及全部子频道'),
              content: Text(
                '确定删除「${groupItem.group.name}」及其包含的 ${groupItem.channels.length} 个选推频道吗？规则与缓存将被清空。',
              ),
              actions: [
                TextButton(
                  onPressed: isSubmitting
                      ? null
                      : () => Navigator.of(dialogCtx).pop(),
                  child: const Text('取消'),
                ),
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: colorScheme.error,
                    foregroundColor: colorScheme.onError,
                  ),
                  onPressed: isSubmitting
                      ? null
                      : () async {
                          if (isSubmitting) return;
                          isSubmitting = true;
                          setDialogState(() {});
                          if (dialogCtx.mounted) {
                            Navigator.of(dialogCtx).pop();
                          }
                          final removeIds = groupItem.channels
                              .map((c) => c.id)
                              .toSet();
                          channels.removeWhere((c) => removeIds.contains(c.id));
                          groups.removeWhere((g) => g.id == groupItem.group.id);
                          _expandedGroupIds.remove(groupItem.group.id);
                          for (final id in removeIds) {
                            _channelRules.remove(id);
                            _deletedChannelIds.add(id);
                            BiliFeedRequestScheduler.instance.cancelChannel(id);
                            await BiliFeedStorage.deleteChannelData(id);
                          }
                          await _saveState();
                          if (mounted) {
                            setState(() {});
                            SmartDialog.showToast(
                              '已删除分组「${groupItem.group.name}」',
                            );
                          }
                        },
                  child: const Text('删除'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  /// 一屏多选合并弹窗（支持新建分组或并入已有分组，并允许从其他分组直接迁入）
  /// 管理单个分组的成员（仅展示「本组已有成员」+「未分组的独立选推」，不展示其他分组成员，避免误拆别的组）
  void _showManageGroupMembersDialog(BiliFeedGroup group) {
    final groupMembers = <BiliFeedChannel>[];
    final standaloneChannels = <BiliFeedChannel>[];
    for (final ch in channels) {
      if (ch.groupId == group.id) {
        groupMembers.add(ch);
      } else if (ch.groupId == null) {
        standaloneChannels.add(ch);
      }
    }
    final candidateChannels = <BiliFeedChannel>[
      ...groupMembers,
      ...standaloneChannels,
    ];
    final selectedChannelIds = <String>{
      for (final ch in groupMembers) ch.id,
    };
    bool isSubmitting = false;

    showDialog(
      context: context,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            final colorScheme = ColorScheme.of(ctx);

            Future<void> submit() async {
              if (isSubmitting) return;
              isSubmitting = true;
              setDialogState(() {});
              try {
                final result = BiliFeedGroupOps.applyMultiSelectMerge(
                  currentTopItems: _topLevelItems,
                  selectedChannelIds: selectedChannelIds,
                  targetGroupId: group.id,
                );
                if (result.targetGroup != null) {
                  _expandedGroupIds.add(result.targetGroup!.id);
                }
                await _saveState(topItems: result.topItems);
                if (dialogCtx.mounted) {
                  Navigator.of(dialogCtx).pop();
                }
                if (!mounted) return;
                setState(() {});
                if (result.targetGroup != null) {
                  SmartDialog.showToast(
                    '已更新「${result.targetGroup!.name}」（${selectedChannelIds.length} 个频道）',
                  );
                } else {
                  SmartDialog.showToast('「${group.name}」已清空并自动解散');
                }
              } catch (_) {
                isSubmitting = false;
                if (ctx.mounted) {
                  setDialogState(() {});
                }
                rethrow;
              }
            }

            return AlertDialog(
              title: Text('管理「${group.name}」成员'),
              content: SizedBox(
                width: 360,
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.sizeOf(ctx).height * 0.62,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        '勾选加入「${group.name}」，取消勾选将移出为独立一级 Tab（仅显示本组成员与未分组选推）',
                        style: TextStyle(
                          fontSize: 12,
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Text(
                            '可选频道（可多选）',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                          const Spacer(),
                          Text(
                            '已选 ${selectedChannelIds.length}',
                            style: TextStyle(
                              fontSize: 12,
                              color: colorScheme.primary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Flexible(
                        child: ListView.builder(
                          shrinkWrap: true,
                          itemCount: candidateChannels.length,
                          itemBuilder: (context, idx) {
                            final ch = candidateChannels[idx];
                            final checked = selectedChannelIds.contains(ch.id);
                            final isCurrentMember = ch.groupId == group.id;
                            return CheckboxListTile(
                              value: checked,
                              dense: true,
                              controlAffinity: ListTileControlAffinity.leading,
                              contentPadding: EdgeInsets.zero,
                              visualDensity: VisualDensity.compact,
                              title: Row(
                                children: [
                                  Flexible(
                                    child: Text(
                                      ch.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontSize: 14),
                                    ),
                                  ),
                                  if (isCurrentMember) ...[
                                    const SizedBox(width: 6),
                                    _buildMetaBadge(
                                      colorScheme,
                                      label: '本组',
                                      highlight: true,
                                    ),
                                  ],
                                ],
                              ),
                              onChanged: isSubmitting
                                  ? null
                                  : (val) {
                                      setDialogState(() {
                                        if (val == true) {
                                          selectedChannelIds.add(ch.id);
                                        } else {
                                          selectedChannelIds.remove(ch.id);
                                        }
                                      });
                                    },
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: isSubmitting
                      ? null
                      : () => Navigator.of(dialogCtx).pop(),
                  child: const Text('取消'),
                ),
                FilledButton(
                  onPressed: isSubmitting ? null : submit,
                  child: const Text('确定'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  /// 独立选推多选合并弹窗（仅展示未分组的独立选推，支持合并为新建一级分组或直接并入已有分组）
  void _showMergeStandaloneToGroupDialog(BiliFeedChannel initialChannel) {
    final standaloneChannels = channels
        .where((ch) => ch.groupId == null)
        .toList(growable: false);
    String? selectedGroupId;
    final nameController = TextEditingController();
    final selectedChannelIds = <String>{initialChannel.id};
    bool isSubmitting = false;

    showDialog(
      context: context,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            final colorScheme = ColorScheme.of(ctx);
            final isCreatingNew = selectedGroupId == null;
            final targetGroupName = selectedGroupId != null
                ? groups
                      .where((g) => g.id == selectedGroupId)
                      .map((g) => g.name)
                      .firstOrNull
                : null;

            Future<void> submit() async {
              if (isSubmitting) return;
              if (selectedChannelIds.isEmpty) {
                SmartDialog.showToast('请至少选择一个选推频道');
                return;
              }
              if (isCreatingNew) {
                final newName = nameController.text.trim();
                if (newName.isEmpty) {
                  SmartDialog.showToast('请输入一级分组名称');
                  return;
                }
                if (!BiliFeedChannel.isNameWithinLimit(newName)) {
                  SmartDialog.showToast(
                    '分组名称最多 ${BiliFeedChannel.maxNameFullWidth} 个汉字（英文/数字 2 个计 1 字）',
                  );
                  return;
                }
              }
              isSubmitting = true;
              setDialogState(() {});
              try {
                // 并入已有分组时保留该组原有成员，仅把勾选的独立选推追加进去
                final finalSelectedIds = <String>{...selectedChannelIds};
                if (selectedGroupId != null) {
                  for (final ch in channels) {
                    if (ch.groupId == selectedGroupId) {
                      finalSelectedIds.add(ch.id);
                    }
                  }
                }
                final result = BiliFeedGroupOps.applyMultiSelectMerge(
                  currentTopItems: _topLevelItems,
                  selectedChannelIds: finalSelectedIds,
                  targetGroupId: selectedGroupId,
                  newGroupName: isCreatingNew
                      ? nameController.text.trim()
                      : null,
                );
                if (result.targetGroup != null) {
                  _expandedGroupIds.add(result.targetGroup!.id);
                }
                await _saveState(topItems: result.topItems);
                if (dialogCtx.mounted) {
                  Navigator.of(dialogCtx).pop();
                }
                if (!mounted) return;
                setState(() {});
                if (result.targetGroup != null) {
                  SmartDialog.showToast(
                    isCreatingNew
                        ? '已合并到一级分组「${result.targetGroup!.name}」（${selectedChannelIds.length} 个频道）'
                        : '已将 ${selectedChannelIds.length} 个频道并入「${result.targetGroup!.name}」',
                  );
                }
              } catch (_) {
                isSubmitting = false;
                if (ctx.mounted) {
                  setDialogState(() {});
                }
                rethrow;
              }
            }

            return AlertDialog(
              title: const Text('合并到一级分组'),
              content: SizedBox(
                width: 360,
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.sizeOf(ctx).height * 0.62,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        '目标一级分组',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          ChoiceChip(
                            label: const Text('+ 新建分组'),
                            selected: isCreatingNew,
                            onSelected: isSubmitting
                                ? null
                                : (_) => setDialogState(
                                    () => selectedGroupId = null,
                                  ),
                            visualDensity: VisualDensity.compact,
                            materialTapTargetSize:
                                MaterialTapTargetSize.shrinkWrap,
                          ),
                          for (final g in groups)
                            ChoiceChip(
                              label: Text(g.name),
                              selected: selectedGroupId == g.id,
                              onSelected: isSubmitting
                                  ? null
                                  : (_) => setDialogState(
                                      () => selectedGroupId = g.id,
                                    ),
                              visualDensity: VisualDensity.compact,
                              materialTapTargetSize:
                                  MaterialTapTargetSize.shrinkWrap,
                            ),
                        ],
                      ),
                      if (isCreatingNew) ...[
                        const SizedBox(height: 10),
                        ValueListenableBuilder<TextEditingValue>(
                          valueListenable: nameController,
                          builder: (_, value, _) => TextField(
                            controller: nameController,
                            autofocus: groups.isEmpty,
                            inputFormatters: const [
                              _FullWidthNameInputFormatter(),
                            ],
                            textInputAction: TextInputAction.done,
                            decoration: InputDecoration(
                              isDense: true,
                              labelText: '新一级 Tab 名称',
                              hintText: '例如：知识、国风',
                              counterText: _formatNameCounter(value.text),
                              border: const OutlineInputBorder(),
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              targetGroupName != null
                                  ? '选择要并入「$targetGroupName」的独立选推（可多选）'
                                  : '选择要合在一起的独立选推（可多选）',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            '已选 ${selectedChannelIds.length}',
                            style: TextStyle(
                              fontSize: 12,
                              color: colorScheme.primary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Flexible(
                        child: ListView.builder(
                          shrinkWrap: true,
                          itemCount: standaloneChannels.length,
                          itemBuilder: (context, idx) {
                            final ch = standaloneChannels[idx];
                            final checked = selectedChannelIds.contains(ch.id);
                            return CheckboxListTile(
                              value: checked,
                              dense: true,
                              controlAffinity: ListTileControlAffinity.leading,
                              contentPadding: EdgeInsets.zero,
                              visualDensity: VisualDensity.compact,
                              title: Text(
                                ch.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 14),
                              ),
                              onChanged: isSubmitting
                                  ? null
                                  : (val) {
                                      setDialogState(() {
                                        if (val == true) {
                                          selectedChannelIds.add(ch.id);
                                        } else {
                                          selectedChannelIds.remove(ch.id);
                                        }
                                      });
                                    },
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: isSubmitting
                      ? null
                      : () => Navigator.of(dialogCtx).pop(),
                  child: const Text('取消'),
                ),
                FilledButton(
                  onPressed: isSubmitting ? null : submit,
                  child: const Text('确定'),
                ),
              ],
            );
          },
        );
      },
    ).whenComplete(
      () => Future<void>.delayed(
        const Duration(milliseconds: 300),
        nameController.dispose,
      ),
    );
  }

  /// 将单个组内子频道移到其他已有分组或新建分组（只迁移当前这 1 个子频道，不误伤其他组）
  void _showMoveSubChannelToGroupDialog(BiliFeedChannel channel) {
    final otherGroups = groups
        .where((g) => g.id != channel.groupId)
        .toList(growable: false);
    String? selectedGroupId = otherGroups.isNotEmpty
        ? otherGroups.first.id
        : null;
    final nameController = TextEditingController();
    bool isSubmitting = false;

    showDialog(
      context: context,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            final colorScheme = ColorScheme.of(ctx);
            final isCreatingNew = selectedGroupId == null;

            Future<void> submit() async {
              if (isSubmitting) return;
              if (isCreatingNew) {
                final newName = nameController.text.trim();
                if (newName.isEmpty) {
                  SmartDialog.showToast('请输入一级分组名称');
                  return;
                }
                if (!BiliFeedChannel.isNameWithinLimit(newName)) {
                  SmartDialog.showToast(
                    '分组名称最多 ${BiliFeedChannel.maxNameFullWidth} 个汉字（英文/数字 2 个计 1 字）',
                  );
                  return;
                }
              }
              isSubmitting = true;
              setDialogState(() {});
              try {
                final finalSelectedIds = <String>{channel.id};
                if (selectedGroupId != null) {
                  for (final ch in channels) {
                    if (ch.groupId == selectedGroupId) {
                      finalSelectedIds.add(ch.id);
                    }
                  }
                }
                final result = BiliFeedGroupOps.applyMultiSelectMerge(
                  currentTopItems: _topLevelItems,
                  selectedChannelIds: finalSelectedIds,
                  targetGroupId: selectedGroupId,
                  newGroupName: isCreatingNew
                      ? nameController.text.trim()
                      : null,
                );
                if (result.targetGroup != null) {
                  _expandedGroupIds.add(result.targetGroup!.id);
                }
                await _saveState(topItems: result.topItems);
                if (dialogCtx.mounted) {
                  Navigator.of(dialogCtx).pop();
                }
                if (!mounted) return;
                setState(() {});
                if (result.targetGroup != null) {
                  SmartDialog.showToast(
                    '已将「${channel.name}」移入「${result.targetGroup!.name}」',
                  );
                }
              } catch (_) {
                isSubmitting = false;
                if (ctx.mounted) {
                  setDialogState(() {});
                }
                rethrow;
              }
            }

            return AlertDialog(
              title: const Text('移到其他分组'),
              content: SizedBox(
                width: 340,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      '将「${channel.name}」移动到：',
                      style: TextStyle(
                        fontSize: 13,
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        ChoiceChip(
                          label: const Text('+ 新建分组'),
                          selected: isCreatingNew,
                          onSelected: isSubmitting
                              ? null
                              : (_) => setDialogState(
                                  () => selectedGroupId = null,
                                ),
                          visualDensity: VisualDensity.compact,
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                        ),
                        for (final g in otherGroups)
                          ChoiceChip(
                            label: Text(g.name),
                            selected: selectedGroupId == g.id,
                            onSelected: isSubmitting
                                ? null
                                : (_) => setDialogState(
                                    () => selectedGroupId = g.id,
                                  ),
                            visualDensity: VisualDensity.compact,
                            materialTapTargetSize:
                                MaterialTapTargetSize.shrinkWrap,
                          ),
                      ],
                    ),
                    if (isCreatingNew) ...[
                      const SizedBox(height: 10),
                      ValueListenableBuilder<TextEditingValue>(
                        valueListenable: nameController,
                        builder: (_, value, _) => TextField(
                          controller: nameController,
                          autofocus: otherGroups.isEmpty,
                          inputFormatters: const [
                            _FullWidthNameInputFormatter(),
                          ],
                          textInputAction: TextInputAction.done,
                          decoration: InputDecoration(
                            isDense: true,
                            labelText: '新一级 Tab 名称',
                            hintText: '例如：知识、国风',
                            counterText: _formatNameCounter(value.text),
                            border: const OutlineInputBorder(),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: isSubmitting
                      ? null
                      : () => Navigator.of(dialogCtx).pop(),
                  child: const Text('取消'),
                ),
                FilledButton(
                  onPressed: isSubmitting ? null : submit,
                  child: const Text('确定'),
                ),
              ],
            );
          },
        );
      },
    ).whenComplete(
      () => Future<void>.delayed(
        const Duration(milliseconds: 300),
        nameController.dispose,
      ),
    );
  }

  void _deleteChannel(BiliFeedChannel target) {
    if (channels.length <= 1) {
      SmartDialog.showToast('至少保留一个选推频道（若不需要可在开关关闭）');
      return;
    }
    bool isSubmitting = false;
    showDialog(
      context: context,
      builder: (dialogCtx) {
        final colorScheme = Theme.of(dialogCtx).colorScheme;
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            return AlertDialog(
              title: const Text('删除选推频道'),
              content: Text('确定要删除「${target.name}」吗？该频道下的全部规则与缓存将被清空。'),
              actions: [
                TextButton(
                  onPressed: isSubmitting
                      ? null
                      : () => Navigator.of(dialogCtx).pop(),
                  child: const Text('取消'),
                ),
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: colorScheme.error,
                    foregroundColor: colorScheme.onError,
                  ),
                  onPressed: isSubmitting
                      ? null
                      : () async {
                          if (isSubmitting) return;
                          isSubmitting = true;
                          setDialogState(() {});
                          if (dialogCtx.mounted) {
                            Navigator.of(dialogCtx).pop();
                          }
                          final removeIdx = channels.indexWhere(
                            (c) => c.id == target.id,
                          );
                          if (removeIdx < 0) return;
                          channels.removeAt(removeIdx);
                          _channelRules.remove(target.id);
                          _deletedChannelIds.add(target.id);
                          BiliFeedRequestScheduler.instance.cancelChannel(
                            target.id,
                          );
                          await BiliFeedStorage.deleteChannelData(target.id);
                          await _saveState();
                          if (mounted) {
                            setState(() {});
                            SmartDialog.showToast('已删除「${target.name}」');
                          }
                        },
                  child: const Text('删除'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Future<void> _handleImportAllChannels(dynamic json) async {
    final imported = await BiliFeedStorage.importAllChannelsData(json);
    final importedIds = imported.map((n) => n.id).toSet();
    final removedIds = <String>[
      for (final ch in channels)
        if (!importedIds.contains(ch.id)) ch.id,
    ];
    final bool isCovered = BiliRouteHistoryObserver.instance.isCoveredByPageRoute;
    for (final id in removedIds) {
      BiliFeedRequestScheduler.instance.cancelChannel(id);
      if (!isCovered) {
        final tag = 'curated_$id';
        if (Get.isRegistered<BiliFeedController>(tag: tag)) {
          Get.delete<BiliFeedController>(tag: tag, force: true);
        }
      }
      _deletedChannelIds.add(id);
      await BiliFeedStorage.deleteChannelData(id);
    }
    for (final ch in imported) {
      BiliFeedRequestScheduler.instance.cancelChannel(ch.id);
      await BiliFeedStorage.clearLastFeedItems(channelId: ch.id);
      await BiliFeedStorage.resetRulePages(channelId: ch.id);
      final tag = 'curated_${ch.id}';
      if (Get.isRegistered<BiliFeedController>(tag: tag)) {
        Get.find<BiliFeedController>(tag: tag).markNeedReload();
      }
    }
    channels = imported;
    groups = BiliFeedStorage.getGroups();
    _expandedGroupIds.clear();
    _refreshChannelRules();
    _hasChanged = true;
    _syncHomeTabs();
    if (mounted) {
      setState(() {});
    }
  }

  Future<void> _handleImportSingleChannel(dynamic json) async {
    await BiliFeedStorage.importSingleChannelAsNew(json);
    channels = BiliFeedStorage.getChannels();
    groups = BiliFeedStorage.getGroups();
    _refreshChannelRules();
    _hasChanged = true;
    _syncHomeTabs();
    if (mounted) {
      setState(() {});
    }
  }

  void _exportSingleChannel(BiliFeedChannel channel) {
    String exportJson() => Utils.jsonEncoder.convert(
      BiliFeedStorage.exportSingleChannelPackage(
        channel.id,
        channel: channel,
        rules: _channelRules[channel.id],
      ),
    );
    showDialog<void>(
      context: context,
      builder: (dialogCtx) {
        const style = TextStyle(fontSize: 15);
        return SimpleDialog(
          clipBehavior: .hardEdge,
          title: Text('导出频道「${channel.name}」'),
          children: [
            DialogOption(
              child: const Text('导出至剪贴板', style: style),
              onPressed: () {
                Navigator.of(dialogCtx).pop();
                exportToClipBoard(onExport: exportJson);
              },
            ),
            DialogOption(
              child: const Text('导出文件至本地', style: style),
              onPressed: () {
                Navigator.of(dialogCtx).pop();
                exportToLocalFile(
                  onExport: exportJson,
                  localFileName: () => 'curated_feed_channel_${channel.id}',
                );
              },
            ),
          ],
        );
      },
    );
  }

  void _showImportExport() {
    final pageContext = context;
    String exportAllJson() =>
        Utils.jsonEncoder.convert(BiliFeedStorage.exportAllChannelsBundle());

    showDialog<void>(
      context: context,
      builder: (dialogCtx) {
        const style = TextStyle(fontSize: 15);
        final dividerColor = ColorScheme.of(
          dialogCtx,
        ).outline.withValues(alpha: 0.1);
        return SimpleDialog(
          clipBehavior: .hardEdge,
          title: const Text('导入/导出选推频道'),
          children: [
            DialogOption(
              child: const Text('导出至剪贴板', style: style),
              onPressed: () {
                Navigator.of(dialogCtx).pop();
                exportToClipBoard(onExport: exportAllJson);
              },
            ),
            DialogOption(
              child: const Text('导出文件至本地', style: style),
              onPressed: () {
                Navigator.of(dialogCtx).pop();
                exportToLocalFile(
                  onExport: exportAllJson,
                  localFileName: () => 'curated_feed_channels',
                );
              },
            ),
            Divider(height: 1, color: dividerColor),
            DialogOption(
              child: const Text('从剪贴板导入单个频道', style: style),
              onPressed: () {
                Navigator.of(dialogCtx).pop();
                importFromClipBoard<dynamic>(
                  pageContext,
                  title: '单个选推频道',
                  onExport: exportAllJson,
                  onImport: _handleImportSingleChannel,
                );
              },
            ),
            DialogOption(
              child: const Text('从本地文件导入单个频道', style: style),
              onPressed: () {
                Navigator.of(dialogCtx).pop();
                importFromLocalFile<dynamic>(
                  onImport: _handleImportSingleChannel,
                );
              },
            ),
            Divider(height: 1, color: dividerColor),
            DialogOption(
              child: const Text('从剪贴板导入全部频道', style: style),
              onPressed: () {
                Navigator.of(dialogCtx).pop();
                importFromClipBoard<dynamic>(
                  pageContext,
                  title: '全部选推频道',
                  onExport: exportAllJson,
                  onImport: _handleImportAllChannels,
                );
              },
            ),
            DialogOption(
              child: const Text('从本地文件导入全部频道', style: style),
              onPressed: () {
                Navigator.of(dialogCtx).pop();
                importFromLocalFile<dynamic>(
                  onImport: _handleImportAllChannels,
                );
              },
            ),
          ],
        );
      },
    );
  }

  Future<void> _reorderTopLevel(int fromIndex, int insertIndex) async {
    final items = List<BiliFeedTopLevelItem>.from(_topLevelItems);
    if (fromIndex < 0 || fromIndex >= items.length) return;
    var target = insertIndex.clamp(0, items.length);
    if (fromIndex == target || fromIndex + 1 == target) return;
    final moved = items.removeAt(fromIndex);
    if (fromIndex < target) {
      target -= 1;
    }
    items.insert(target, moved);
    // 先同步更新内存态并刷新 UI，避免等待磁盘落盘期间拖拽项回弹闪烁
    final normalized = BiliFeedStorage.normalizeTopLevelItems(items);
    setState(() {
      channels = normalized.channels;
      groups = normalized.groups;
    });
    await _saveState(topItems: items);
  }

  Future<void> _reorderWithinGroup(
    String groupId,
    int oldIndex,
    int newIndex,
  ) async {
    final items = List<BiliFeedTopLevelItem>.from(_topLevelItems);
    final groupIdx = items.indexWhere(
      (e) => e is BiliFeedGroupItem && e.group.id == groupId,
    );
    if (groupIdx < 0) return;
    final groupItem = items[groupIdx] as BiliFeedGroupItem;
    final members = List<BiliFeedChannel>.from(groupItem.channels);
    var targetIdx = newIndex;
    if (oldIndex < targetIdx) {
      targetIdx -= 1;
    }
    if (oldIndex < 0 ||
        oldIndex >= members.length ||
        targetIdx < 0 ||
        targetIdx >= members.length ||
        oldIndex == targetIdx) {
      return;
    }
    final moved = members.removeAt(oldIndex);
    members.insert(targetIdx, moved);
    items[groupIdx] = BiliFeedGroupItem(
      group: groupItem.group,
      channels: members,
    );
    // ReorderableListView 要求 onReorder 同帧同步更新数据并 setState，避免落手后先闪回原位再跳到新位
    final normalized = BiliFeedStorage.normalizeTopLevelItems(items);
    setState(() {
      channels = normalized.channels;
      groups = normalized.groups;
    });
    await _saveState(topItems: items);
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = ColorScheme.of(context);
    final viewPadding = MediaQuery.viewPaddingOf(context);
    final topItems = _topLevelItems;

    return SimpleScaffold(
      appBar: AppBar(
        title: const Text('选推频道管理'),
        actions: [
          IconButton(
            icon: const Icon(Icons.home_outlined),
            tooltip: '返回首页',
            onPressed: _jumpToHome,
          ),
          IconButton(
            icon: const Icon(Icons.auto_awesome_mosaic_outlined),
            tooltip: '预设频道模板库',
            onPressed: _showPresetTemplatesSheet,
          ),
          IconButton(
            icon: const Icon(Icons.import_export_outlined),
            tooltip: '导入/导出频道文件',
            onPressed: _showImportExport,
          ),
          const SizedBox(width: 4),
        ],
      ),
      fab: Padding(
        padding: EdgeInsets.only(
          right: kFloatingActionButtonMargin + viewPadding.right,
          bottom: kFloatingActionButtonMargin + viewPadding.bottom,
        ),
        child: FloatingActionButton.extended(
          onPressed: _addChannel,
          icon: const Icon(Icons.add),
          label: const Text('新建选推'),
        ),
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final cardWidth = (constraints.maxWidth - 32).clamp(200.0, 960.0);
          return ListView(
            padding: EdgeInsets.only(bottom: 84 + viewPadding.bottom),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
                child: Text(
                  '1. 纯净无算法，点击频道卡片可配置规则\n'
                  '2. 拖到卡片缝隙可排序；将独立频道悬停在另一卡片中央松手可合并为一级分组',
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.5,
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
              _buildDropGapSlot(
                colorScheme: colorScheme,
                insertIndex: 0,
              ),
              for (int i = 0; i < topItems.length; i++) ...[
                _buildDraggableTopItem(
                  colorScheme: colorScheme,
                  item: topItems[i],
                  index: i,
                  cardWidth: cardWidth,
                ),
                _buildDropGapSlot(
                  colorScheme: colorScheme,
                  insertIndex: i + 1,
                ),
              ],
            ],
          );
        },
      ),
    );
  }

  Widget _buildDropGapSlot({
    required ColorScheme colorScheme,
    required int insertIndex,
  }) {
    final isDraggingAny = _draggingKey != null;
    final isHighlighted = _hoverInsertIndex == insertIndex;
    return DragTarget<_DraggedTopItem>(
      onWillAcceptWithDetails: (details) {
        final from = details.data.fromIndex;
        return from != insertIndex && from + 1 != insertIndex;
      },
      onMove: (_) {
        _cancelPendingMerge();
        if (_hoverInsertIndex != insertIndex) {
          setState(() {
            _hoverInsertIndex = insertIndex;
          });
        }
      },
      onLeave: (_) {
        if (_hoverInsertIndex == insertIndex) {
          setState(() {
            _hoverInsertIndex = null;
          });
        }
      },
      onAcceptWithDetails: (details) {
        final from = details.data.fromIndex;
        _clearDragState();
        _reorderTopLevel(from, insertIndex);
      },
      builder: (context, candidateData, rejectedData) {
        return AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          height: isHighlighted ? 14 : (isDraggingAny ? 10 : 8),
          margin: const EdgeInsets.symmetric(horizontal: 20),
          alignment: Alignment.center,
          child: isHighlighted
              ? Container(
                  height: 3,
                  decoration: BoxDecoration(
                    color: colorScheme.primary,
                    borderRadius: BorderRadius.circular(2),
                  ),
                )
              : null,
        );
      },
    );
  }

  Widget _buildDraggableTopItem({
    required ColorScheme colorScheme,
    required BiliFeedTopLevelItem item,
    required int index,
    required double cardWidth,
  }) {
    final dragData = _DraggedTopItem(item: item, fromIndex: index);
    final isSelfDragging = _draggingKey == item.stableKey;
    final isMergeHighlighted = _activeMergeTargetKey == item.stableKey;

    Widget buildDragHandle() {
      return Draggable<_DraggedTopItem>(
        data: dragData,
        feedback: _buildDragFeedback(
          colorScheme: colorScheme,
          item: item,
          width: cardWidth,
        ),
        onDragStarted: () {
          HapticFeedback.lightImpact();
          setState(() {
            _draggingKey = item.stableKey;
          });
        },
        onDragEnd: (_) => _clearDragState(),
        onDraggableCanceled: (_, _) => _clearDragState(),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
          child: Icon(
            Icons.drag_indicator_rounded,
            size: 20,
            color: colorScheme.onSurfaceVariant,
          ),
        ),
      );
    }

    final Widget coreCard = switch (item) {
      BiliFeedStandaloneItem(:final channel) => _buildChannelCard(
        colorScheme: colorScheme,
        channel: channel,
        rules: _channelRules[channel.id] ?? const <BiliFeedRule>[],
        dragHandle: buildDragHandle(),
        isMergeHighlighted: isMergeHighlighted,
        mergePromptText: '松手合并为一级分组',
      ),
      BiliFeedGroupItem() => _buildGroupFolderCard(
        colorScheme: colorScheme,
        groupItem: item,
        dragHandle: buildDragHandle(),
        isMergeHighlighted: isMergeHighlighted,
      ),
    };

    return Builder(
      builder: (targetContext) => DragTarget<_DraggedTopItem>(
        onWillAcceptWithDetails: (details) =>
            details.data.item.stableKey != item.stableKey,
        onMove: (details) {
          final renderBox = targetContext.findRenderObject() as RenderBox?;
          final draggedIsStandalone =
              details.data.item is BiliFeedStandaloneItem;
          final canMerge = draggedIsStandalone;

          if (renderBox != null &&
              renderBox.hasSize &&
              renderBox.size.height > 0) {
            final localDy = renderBox
                .globalToLocal(details.offset + const Offset(0, 28))
                .dy;
            final ratio = localDy / renderBox.size.height;
            if (!canMerge) {
              _cancelPendingMerge();
              final nextInsert = ratio < 0.5 ? index : index + 1;
              if (_hoverInsertIndex != nextInsert) {
                setState(() {
                  _hoverInsertIndex = nextInsert;
                });
              }
              return;
            }
            if (ratio < 0.22) {
              _cancelPendingMerge();
              if (_hoverInsertIndex != index) {
                setState(() {
                  _hoverInsertIndex = index;
                });
              }
            } else if (ratio > 0.78) {
              _cancelPendingMerge();
              if (_hoverInsertIndex != index + 1) {
                setState(() {
                  _hoverInsertIndex = index + 1;
                });
              }
            } else {
              _scheduleMergeHover(item.stableKey);
            }
          } else if (canMerge) {
            _scheduleMergeHover(item.stableKey);
          }
        },
        onLeave: (_) {
          if (_pendingMergeKey == item.stableKey ||
              _activeMergeTargetKey == item.stableKey) {
            _cancelPendingMerge();
          }
        },
        onAcceptWithDetails: (details) {
          final dragged = details.data;
          final shouldMerge =
              _activeMergeTargetKey == item.stableKey &&
              dragged.item is BiliFeedStandaloneItem;
          final fallbackInsert = _hoverInsertIndex;
          _clearDragState();

          if (shouldMerge) {
            final draggedCh = (dragged.item as BiliFeedStandaloneItem).channel;
            switch (item) {
              case BiliFeedStandaloneItem(:final channel):
                _promptCreateGroupFromMerge(
                  dragged: draggedCh,
                  target: channel,
                );
              case BiliFeedGroupItem(:final group):
                _addStandaloneToExistingGroup(
                  dragged: draggedCh,
                  targetGroup: group,
                );
            }
            return;
          }

          final targetInsert =
              fallbackInsert ?? (dragged.fromIndex < index ? index + 1 : index);
          _reorderTopLevel(dragged.fromIndex, targetInsert);
        },
        builder: (context, candidateData, rejectedData) {
          return LongPressDraggable<_DraggedTopItem>(
            data: dragData,
            delay: const Duration(milliseconds: 220),
            feedback: _buildDragFeedback(
              colorScheme: colorScheme,
              item: item,
              width: cardWidth,
            ),
            onDragStarted: () {
              HapticFeedback.lightImpact();
              setState(() {
                _draggingKey = item.stableKey;
              });
            },
            onDragEnd: (_) => _clearDragState(),
            onDraggableCanceled: (_, _) => _clearDragState(),
            child: AnimatedOpacity(
              duration: const Duration(milliseconds: 140),
              opacity: isSelfDragging ? 0.32 : 1.0,
              child: coreCard,
            ),
          );
        },
      ),
    );
  }

  Widget _buildDragFeedback({
    required ColorScheme colorScheme,
    required BiliFeedTopLevelItem item,
    required double width,
  }) {
    final String title;
    final String subtitle;
    final IconData icon;
    switch (item) {
      case BiliFeedStandaloneItem(:final channel):
        title = channel.name;
        final count = (_channelRules[channel.id] ?? const []).length;
        subtitle = channel.isUpSpaceChannel ? '$count 位UP主' : '$count 条规则';
        icon = channel.isUpSpaceChannel
            ? Icons.people_outline_rounded
            : Icons.tune_rounded;
      case BiliFeedGroupItem(:final group, :final channels):
        title = group.name;
        subtitle = '一级分组 · ${channels.length} 个频道';
        icon = Icons.folder_rounded;
    }

    return Material(
      elevation: 6,
      borderRadius: BorderRadius.circular(12),
      color: colorScheme.surfaceContainerHigh,
      child: SizedBox(
        width: width,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              Icon(icon, size: 20, color: colorScheme.primary),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: 12,
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                Icons.drag_indicator_rounded,
                size: 20,
                color: colorScheme.primary,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildGroupFolderCard({
    required ColorScheme colorScheme,
    required BiliFeedGroupItem groupItem,
    required Widget dragHandle,
    required bool isMergeHighlighted,
  }) {
    final group = groupItem.group;
    final members = groupItem.channels;
    final enabledCount = groupItem.enabledChannels.length;
    final isExpanded = _expandedGroupIds.contains(group.id);

    return Card(
      key: ValueKey('group_card_${group.id}'),
      margin: const EdgeInsets.symmetric(horizontal: 16),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: isMergeHighlighted
            ? BorderSide(color: colorScheme.primary, width: 2)
            : BorderSide(
                color: colorScheme.outlineVariant.withValues(alpha: 0.45),
                width: 0.8,
              ),
      ),
      color: isMergeHighlighted
          ? colorScheme.primaryContainer.withValues(alpha: 0.35)
          : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: () {
              setState(() {
                if (isExpanded) {
                  _expandedGroupIds.remove(group.id);
                } else {
                  _expandedGroupIds.add(group.id);
                }
              });
            },
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 10, 4, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      dragHandle,
                      const SizedBox(width: 4),
                      Icon(
                        isExpanded
                            ? Icons.folder_open_rounded
                            : Icons.folder_rounded,
                        size: 20,
                        color: group.enabled
                            ? colorScheme.primary
                            : colorScheme.outline,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              spacing: 6,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Text(
                                  group.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w600,
                                    color: group.enabled
                                        ? null
                                        : colorScheme.outline,
                                  ),
                                ),
                                _buildMetaBadge(
                                  colorScheme,
                                  label: '一级分组',
                                  highlight: group.enabled,
                                ),
                                if (isMergeHighlighted)
                                  _buildMergeHintBadge(
                                    colorScheme,
                                    '松手加入「${group.name}」',
                                  ),
                              ],
                            ),
                            const SizedBox(height: 2),
                            Text(
                              enabledCount == members.length
                                  ? '${members.length} 个子频道'
                                  : '$enabledCount/${members.length} 个子频道启用',
                              style: TextStyle(
                                fontSize: 12,
                                color: colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Transform.scale(
                        scale: 0.85,
                        child: Switch(
                          value: group.enabled,
                          onChanged: (val) {
                            group.enabled = val;
                            _saveState();
                            setState(() {});
                          },
                        ),
                      ),
                      PopupMenuButton<String>(
                        tooltip: '分组操作',
                        icon: Icon(
                          Icons.more_vert_rounded,
                          size: 20,
                          color: colorScheme.onSurfaceVariant,
                        ),
                        onSelected: (action) {
                          switch (action) {
                            case 'members':
                              _showManageGroupMembersDialog(group);
                            case 'rename':
                              _renameGroup(group);
                            case 'dissolve':
                              _dissolveGroup(group);
                            case 'delete':
                              _deleteGroupAndChannels(groupItem);
                          }
                        },
                        itemBuilder: (context) => [
                          const PopupMenuItem(
                            value: 'members',
                            child: Row(
                              spacing: 8,
                              children: [
                                Icon(Icons.checklist_rounded, size: 18),
                                Text('管理成员（多选）'),
                              ],
                            ),
                          ),
                          const PopupMenuItem(
                            value: 'rename',
                            child: Row(
                              spacing: 8,
                              children: [
                                Icon(Icons.edit_outlined, size: 18),
                                Text('重命名分组'),
                              ],
                            ),
                          ),
                          const PopupMenuItem(
                            value: 'dissolve',
                            child: Row(
                              spacing: 8,
                              children: [
                                Icon(Icons.folder_off_outlined, size: 18),
                                Text('解散分组'),
                              ],
                            ),
                          ),
                          PopupMenuItem(
                            value: 'delete',
                            child: Row(
                              spacing: 8,
                              children: [
                                Icon(
                                  Icons.delete_outline,
                                  size: 18,
                                  color: colorScheme.error,
                                ),
                                Text(
                                  '删除分组及频道',
                                  style: TextStyle(color: colorScheme.error),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      Icon(
                        isExpanded
                            ? Icons.keyboard_arrow_up_rounded
                            : Icons.keyboard_arrow_down_rounded,
                        size: 20,
                        color: colorScheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 4),
                    ],
                  ),
                  if (!isExpanded && members.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Padding(
                      padding: const EdgeInsets.only(left: 34, right: 12),
                      child: Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final ch in members)
                            _buildRuleChip(
                              colorScheme,
                              label: ch.name,
                              dimmed: !group.enabled || !ch.enabled,
                            ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          if (isExpanded) ...[
            Divider(
              height: 1,
              color: colorScheme.outlineVariant.withValues(alpha: 0.35),
            ),
            Container(
              color: colorScheme.surfaceContainerHighest.withValues(
                alpha: 0.22,
              ),
              padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
              child: ReorderableListView.builder(
                shrinkWrap: true,
                buildDefaultDragHandles: false,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: members.length,
                onReorder: (oldIdx, newIdx) =>
                    _reorderWithinGroup(group.id, oldIdx, newIdx),
                itemBuilder: (context, subIdx) {
                  final subCh = members[subIdx];
                  return _buildSubChannelTile(
                    key: ValueKey('sub_ch_${subCh.id}'),
                    colorScheme: colorScheme,
                    channel: subCh,
                    groupEnabled: group.enabled,
                    rules: _channelRules[subCh.id] ?? const <BiliFeedRule>[],
                    subIndex: subIdx,
                  );
                },
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSubChannelTile({
    required Key key,
    required ColorScheme colorScheme,
    required BiliFeedChannel channel,
    required bool groupEnabled,
    required List<BiliFeedRule> rules,
    required int subIndex,
  }) {
    final qualityEnabled = Pref.qualityBadgeEnabled;
    final enabledRules = rules.where((r) => r.enabled).toList();
    final effectiveEnabled = groupEnabled && channel.enabled;

    return Card(
      key: key,
      elevation: 0,
      margin: const EdgeInsets.symmetric(vertical: 3),
      color: colorScheme.surface.withValues(alpha: 0.92),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _openChannelRules(channel),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(6, 8, 2, 8),
          child: Row(
            children: [
              ReorderableDragStartListener(
                index: subIndex,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 4,
                  ),
                  child: Icon(
                    Icons.drag_handle_rounded,
                    size: 18,
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 5,
                      runSpacing: 3,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          channel.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: effectiveEnabled
                                ? null
                                : colorScheme.outline,
                          ),
                        ),
                        if (channel.isUpSpaceChannel)
                          _buildMetaBadge(
                            colorScheme,
                            label: 'UP主',
                            highlight: true,
                          ),
                        if (qualityEnabled && channel.curatedOnlyEnabled)
                          _buildMetaBadge(
                            colorScheme,
                            label: '仅精选',
                            highlight: true,
                          ),
                        if (channel.hasCustomSortOrder)
                          _buildMetaBadge(
                            colorScheme,
                            label: channel.resolvedSortOrder.desc,
                            highlight: true,
                          ),
                        if (channel.hasActiveSearchFilter)
                          for (final tag in channel.activeFilterTags)
                            _buildMetaBadge(
                              colorScheme,
                              label: tag,
                              highlight: true,
                            ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      channel.isUpSpaceChannel
                          ? rules.isEmpty
                                ? '暂无UP主 · 点击添加'
                                : enabledRules.length == rules.length
                                ? '${rules.length} 位UP主'
                                : '${enabledRules.length}/${rules.length} 位UP主启用'
                          : rules.isEmpty
                          ? '暂无规则 · 点击配置'
                          : enabledRules.length == rules.length
                          ? '${rules.length} 条规则'
                          : '${enabledRules.length}/${rules.length} 条规则启用',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              Transform.scale(
                scale: 0.78,
                child: Switch(
                  value: channel.enabled,
                  onChanged: (val) {
                    channel.enabled = val;
                    _saveState();
                    setState(() {});
                  },
                ),
              ),
              _buildChannelPopupMenu(
                colorScheme: colorScheme,
                channel: channel,
                qualityEnabled: qualityEnabled,
                isInGroup: true,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _toggleChannelCuratedOnly(BiliFeedChannel channel) async {
    final next = !channel.curatedOnlyEnabled;
    channel.onlyCuratedQuality = next;
    await BiliFeedStorage.saveChannels(channels);
    final tag = 'curated_${channel.id}';
    if (Get.isRegistered<BiliFeedController>(tag: tag)) {
      Get.find<BiliFeedController>(tag: tag).onlyCuratedQuality.value = next;
    }
    if (mounted) {
      setState(() {});
    }
  }

  Widget _buildChannelPopupMenu({
    required ColorScheme colorScheme,
    required BiliFeedChannel channel,
    required bool qualityEnabled,
    required bool isInGroup,
  }) {
    return PopupMenuButton<String>(
      tooltip: '更多操作',
      icon: Icon(
        Icons.more_vert_rounded,
        size: 20,
        color: colorScheme.onSurfaceVariant,
      ),
      onSelected: (action) {
        switch (action) {
          case 'rules':
            _openChannelRules(channel);
          case 'merge':
            if (isInGroup) {
              _showMoveSubChannelToGroupDialog(channel);
            } else {
              _showMergeStandaloneToGroupDialog(channel);
            }
          case 'ungroup':
            _removeChannelFromGroup(channel);
          case 'curated':
            _toggleChannelCuratedOnly(channel);
          case 'export':
            _exportSingleChannel(channel);
          case 'rename':
            _renameChannel(channel);
          case 'delete':
            _deleteChannel(channel);
        }
      },
      itemBuilder: (context) => [
        PopupMenuItem(
          value: 'rules',
          child: Row(
            spacing: 8,
            children: [
              Icon(
                channel.isUpSpaceChannel
                    ? Icons.people_outline_rounded
                    : Icons.tune_rounded,
                size: 18,
              ),
              Text(channel.isUpSpaceChannel ? '管理UP主' : '配置规则'),
            ],
          ),
        ),
        PopupMenuItem(
          value: 'merge',
          child: Row(
            spacing: 8,
            children: [
              const Icon(Icons.create_new_folder_outlined, size: 18),
              Text(isInGroup ? '移到其他分组' : '合并为一级分组'),
            ],
          ),
        ),
        if (isInGroup)
          const PopupMenuItem(
            value: 'ungroup',
            child: Row(
              spacing: 8,
              children: [
                Icon(Icons.drive_file_move_outline, size: 18),
                Text('移出分组'),
              ],
            ),
          ),
        if (qualityEnabled)
          PopupMenuItem(
            value: 'curated',
            child: Row(
              spacing: 8,
              children: [
                Icon(
                  channel.curatedOnlyEnabled
                      ? Icons.verified_rounded
                      : Icons.verified_outlined,
                  size: 18,
                  color: channel.curatedOnlyEnabled
                      ? colorScheme.primary
                      : null,
                ),
                Text(
                  channel.curatedOnlyEnabled ? '关闭「仅精选」' : '开启「仅精选」',
                ),
              ],
            ),
          ),
        const PopupMenuItem(
          value: 'export',
          child: Row(
            spacing: 8,
            children: [
              Icon(Icons.file_upload_outlined, size: 18),
              Text('导出频道'),
            ],
          ),
        ),
        const PopupMenuItem(
          value: 'rename',
          child: Row(
            spacing: 8,
            children: [
              Icon(Icons.edit_outlined, size: 18),
              Text('重命名'),
            ],
          ),
        ),
        PopupMenuItem(
          value: 'delete',
          child: Row(
            spacing: 8,
            children: [
              Icon(
                Icons.delete_outline,
                size: 18,
                color: colorScheme.error,
              ),
              Text(
                '删除频道',
                style: TextStyle(color: colorScheme.error),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildChannelCard({
    required ColorScheme colorScheme,
    required BiliFeedChannel channel,
    required List<BiliFeedRule> rules,
    required Widget dragHandle,
    required bool isMergeHighlighted,
    required String mergePromptText,
  }) {
    final qualityEnabled = Pref.qualityBadgeEnabled;
    final enabledRules = rules.where((r) => r.enabled).toList();
    final previewSource = enabledRules.isNotEmpty ? enabledRules : rules;
    final previewRules = previewSource.take(3).toList();
    final overflowCount = rules.length - previewRules.length;

    return Card(
      key: ValueKey(channel.id),
      margin: const EdgeInsets.symmetric(horizontal: 16),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: isMergeHighlighted
            ? BorderSide(color: colorScheme.primary, width: 2)
            : BorderSide.none,
      ),
      color: isMergeHighlighted
          ? colorScheme.primaryContainer.withValues(alpha: 0.35)
          : null,
      child: InkWell(
        onTap: () => _openChannelRules(channel),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 10, 4, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  dragHandle,
                  const SizedBox(width: 6),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              channel.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                                color: channel.enabled
                                    ? null
                                    : colorScheme.outline,
                              ),
                            ),
                            if (isMergeHighlighted)
                              _buildMergeHintBadge(
                                colorScheme,
                                mergePromptText,
                              ),
                            if (channel.isUpSpaceChannel)
                              _buildMetaBadge(
                                colorScheme,
                                label: 'UP主',
                                highlight: true,
                              ),
                            if (!channel.isUpSpaceChannel &&
                                !channel.filterSyntaxEnabled)
                              _buildMetaBadge(
                                colorScheme,
                                label: '语法已关',
                              ),
                            if (qualityEnabled && channel.curatedOnlyEnabled)
                              _buildMetaBadge(
                                colorScheme,
                                label: '仅精选',
                                highlight: true,
                              ),
                            if (channel.hasCustomSortOrder)
                              _buildMetaBadge(
                                colorScheme,
                                label: channel.resolvedSortOrder.desc,
                                highlight: true,
                              ),
                            if (channel.hasActiveSearchFilter)
                              for (final tag in channel.activeFilterTags)
                                _buildMetaBadge(
                                  colorScheme,
                                  label: tag,
                                  highlight: true,
                                ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          channel.isUpSpaceChannel
                              ? rules.isEmpty
                                    ? '暂无UP主 · 点击添加'
                                    : enabledRules.length == rules.length
                                    ? '${rules.length} 位UP主'
                                    : '${enabledRules.length}/${rules.length} 位UP主启用'
                              : rules.isEmpty
                              ? '暂无规则 · 点击配置'
                              : enabledRules.length == rules.length
                              ? '${rules.length} 条规则'
                              : '${enabledRules.length}/${rules.length} 条规则启用',
                          style: TextStyle(
                            fontSize: 12,
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Transform.scale(
                    scale: 0.85,
                    child: Switch(
                      value: channel.enabled,
                      onChanged: (val) {
                        channel.enabled = val;
                        _saveState();
                        setState(() {});
                      },
                    ),
                  ),
                  _buildChannelPopupMenu(
                    colorScheme: colorScheme,
                    channel: channel,
                    qualityEnabled: qualityEnabled,
                    isInGroup: false,
                  ),
                ],
              ),
              if (previewRules.isNotEmpty) ...[
                const SizedBox(height: 8),
                Padding(
                  padding: const EdgeInsets.only(left: 34, right: 12),
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final rule in previewRules)
                        _buildRuleChip(
                          colorScheme,
                          label: rule.keyword,
                          dimmed: !channel.enabled || !rule.enabled,
                        ),
                      if (overflowCount > 0)
                        _buildRuleChip(
                          colorScheme,
                          label: '+$overflowCount',
                          dimmed: true,
                        ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMergeHintBadge(ColorScheme colorScheme, String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: colorScheme.primary,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w600,
          color: colorScheme.onPrimary,
        ),
      ),
    );
  }

  Widget _buildMetaBadge(
    ColorScheme colorScheme, {
    required String label,
    bool highlight = false,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: highlight
            ? colorScheme.secondaryContainer
            : colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10.5,
          color: highlight
              ? colorScheme.onSecondaryContainer
              : colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }

  Widget _buildRuleChip(
    ColorScheme colorScheme, {
    required String label,
    bool dimmed = false,
  }) {
    return Container(
      constraints: const BoxConstraints(maxWidth: 160),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest.withValues(
          alpha: dimmed ? 0.35 : 0.65,
        ),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 11.5,
          color: dimmed ? colorScheme.outline : colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }

  static String _formatNameCounter(String text) {
    final units = BiliFeedChannel.nameWidthUnits(text);
    final display = units.isEven ? '${units ~/ 2}' : '${units / 2}';
    return '$display/${BiliFeedChannel.maxNameFullWidth} 字';
  }
}

/// 限制频道与分组名称输入不超过 3 个全角字符宽度（兼容中文输入法拼音组合）
class _FullWidthNameInputFormatter extends TextInputFormatter {
  const _FullWidthNameInputFormatter();

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    if (newValue.composing.isValid && !newValue.composing.isCollapsed) {
      return newValue;
    }
    if (BiliFeedChannel.isNameWithinLimit(newValue.text)) {
      return newValue;
    }
    final wasComposing =
        oldValue.composing.isValid && !oldValue.composing.isCollapsed;
    final isMultiCharEdit =
        (newValue.text.length - oldValue.text.length).abs() > 1;
    if (wasComposing ||
        isMultiCharEdit ||
        !BiliFeedChannel.isNameWithinLimit(oldValue.text)) {
      final truncated = BiliFeedChannel.truncateName(newValue.text);
      return TextEditingValue(
        text: truncated,
        selection: TextSelection.collapsed(offset: truncated.length),
      );
    }
    return oldValue;
  }
}

typedef CuratedFeedChannelsPage = BiliFeedChannelsPage;
