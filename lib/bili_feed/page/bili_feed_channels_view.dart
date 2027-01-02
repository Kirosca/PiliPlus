import 'dart:async';

import 'package:PiliPlus/bili_feed/core/bili_feed_request_scheduler.dart';
import 'package:PiliPlus/bili_feed/core/bili_preset_templates_updater.dart';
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
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

/// 统一拖拽载荷：支持顶层独立频道、一级分组父卡以及组内子频道（组内排序 / 拖出到外面 / 跨组迁移 / 合并新组）
sealed class _DragPayload {
  String get dragKey;

  const _DragPayload();
}

/// 顶层拖拽载荷（独立频道或一级分组父卡）
class _DraggedTopItem extends _DragPayload {
  final BiliFeedTopLevelItem item;
  final int fromIndex;

  const _DraggedTopItem({
    required this.item,
    required this.fromIndex,
  });

  @override
  String get dragKey => item.stableKey;
}

/// 分组内子频道拖拽载荷
class _DraggedSubChannel extends _DragPayload {
  final BiliFeedChannel channel;
  final String fromGroupId;
  final int fromSubIndex;

  const _DraggedSubChannel({
    required this.channel,
    required this.fromGroupId,
    required this.fromSubIndex,
  });

  @override
  String get dragKey => 'sub_${channel.id}';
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

  // 批量管理模式状态
  bool _isBatchMode = false;
  final Set<String> _selectedBatchChannelIds = {};

  bool get _isAllBatchSelected =>
      channels.isNotEmpty && _selectedBatchChannelIds.length == channels.length;

  bool get _isAllGroupsExpanded =>
      groups.isNotEmpty &&
      groups.every((g) => _expandedGroupIds.contains(g.id));

  // 统一拖拽排序 + 跨组迁移 + 悬停合并状态
  String? _draggingKey;
  bool _draggingIsSubChannel = false;
  Offset? _lastDragGlobalPos;
  String? _hoverOwnerKey;
  int? _hoverInsertIndex;
  String? _hoverSubGroupId;
  int? _hoverSubInsertIndex;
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

  bool _isEffectiveTopInsert(_DragPayload dragged, int insertIndex) {
    if (dragged is _DraggedTopItem) {
      return dragged.fromIndex != insertIndex &&
          dragged.fromIndex + 1 != insertIndex;
    }
    return true;
  }

  bool _isEffectiveSubInsert(
    _DragPayload dragged,
    String groupId,
    int subInsertIndex,
  ) {
    if (dragged is _DraggedSubChannel && dragged.fromGroupId == groupId) {
      return dragged.fromSubIndex != subInsertIndex &&
          dragged.fromSubIndex + 1 != subInsertIndex;
    }
    return true;
  }

  void _clearDragState() {
    _mergeHoverTimer?.cancel();
    _mergeHoverTimer = null;
    _lastDragGlobalPos = null;
    if (_draggingKey != null ||
        _draggingIsSubChannel ||
        _hoverOwnerKey != null ||
        _hoverInsertIndex != null ||
        _hoverSubGroupId != null ||
        _hoverSubInsertIndex != null ||
        _pendingMergeKey != null ||
        _activeMergeTargetKey != null) {
      setState(() {
        _draggingKey = null;
        _draggingIsSubChannel = false;
        _hoverOwnerKey = null;
        _hoverInsertIndex = null;
        _hoverSubGroupId = null;
        _hoverSubInsertIndex = null;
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

  void _clearHoverByOwner(String ownerKey) {
    if (_hoverOwnerKey != ownerKey) return;
    _hoverOwnerKey = null;
    if (_hoverInsertIndex != null ||
        _hoverSubGroupId != null ||
        _hoverSubInsertIndex != null) {
      setState(() {
        _hoverInsertIndex = null;
        _hoverSubGroupId = null;
        _hoverSubInsertIndex = null;
      });
    }
  }

  void _setTopHoverInsert(String ownerKey, int insertIndex) {
    _cancelPendingMerge();
    _hoverOwnerKey = ownerKey;
    if (_hoverInsertIndex != insertIndex ||
        _hoverSubGroupId != null ||
        _hoverSubInsertIndex != null) {
      setState(() {
        _hoverInsertIndex = insertIndex;
        _hoverSubGroupId = null;
        _hoverSubInsertIndex = null;
      });
    }
  }

  void _setSubHoverInsert(
    String ownerKey,
    String groupId,
    int subInsertIndex,
  ) {
    _cancelPendingMerge();
    _hoverOwnerKey = ownerKey;
    if (_hoverSubGroupId != groupId ||
        _hoverSubInsertIndex != subInsertIndex ||
        _hoverInsertIndex != null) {
      setState(() {
        _hoverSubGroupId = groupId;
        _hoverSubInsertIndex = subInsertIndex;
        _hoverInsertIndex = null;
      });
    }
  }

  void _scheduleMergeHover(String targetKey) {
    if (targetKey == _draggingKey) return;
    if (_activeMergeTargetKey == targetKey) return;
    if (_pendingMergeKey == targetKey && _mergeHoverTimer?.isActive == true) {
      return;
    }
    _mergeHoverTimer?.cancel();
    _pendingMergeKey = targetKey;
    _hoverOwnerKey = null;
    if (_hoverInsertIndex != null ||
        _hoverSubGroupId != null ||
        _hoverSubInsertIndex != null) {
      setState(() {
        _hoverInsertIndex = null;
        _hoverSubGroupId = null;
        _hoverSubInsertIndex = null;
      });
    }
    _mergeHoverTimer = Timer(_kMergeHoverDelay, () {
      if (!mounted || _pendingMergeKey != targetKey || _draggingKey == null) {
        return;
      }
      HapticFeedback.selectionClick();
      setState(() {
        _activeMergeTargetKey = targetKey;
        _hoverOwnerKey = null;
        _hoverInsertIndex = null;
        _hoverSubGroupId = null;
        _hoverSubInsertIndex = null;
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
    final validChannelIds = channels.map((c) => c.id).toSet();
    _selectedBatchChannelIds.removeWhere((id) => !validChannelIds.contains(id));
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
    final validChannelIds = channels.map((c) => c.id).toSet();
    _selectedBatchChannelIds.removeWhere((id) => !validChannelIds.contains(id));
    try {
      _syncHomeTabs();
    } catch (e, st) {
      if (kDebugMode) {
        debugPrint('BiliFeedChannelsPage _syncHomeTabs failed: $e\n$st');
      }
    }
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

  Future<void> _addAllPresetCategoriesBatch(
    List<BiliFeedPresetCategory> categories,
  ) async {
    if (categories.isEmpty) return;
    final result = await addPresetCategoriesAsGroups(categories);
    channels = BiliFeedStorage.getChannels();
    groups = BiliFeedStorage.getGroups();
    _refreshChannelRules();
    _hasChanged = true;
    _syncHomeTabs();
    if (mounted) {
      setState(() {});
    }
    SmartDialog.showToast(
      '已创建 ${result.groups.length} 个分组（共 ${result.addedChannels.length} 个频道）',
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
    bool isAddingAllCategories = false;
    bool isCheckingUpdates = false;
    BiliFeedPresetCategory? addingCategory;
    BiliFeedPresetCategory? selectedCategory;
    bool showSearchBar = false;
    String searchQuery = '';
    final searchController = TextEditingController();
    final searchFocusNode = FocusNode();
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
        return Obx(() {
          BiliPresetTemplatesUpdater.stateVersion.value;
          return StatefulBuilder(
          builder: (context, setSheetState) {
            final colorScheme = ColorScheme.of(context);
            final viewPadding = MediaQuery.viewPaddingOf(context);
            final trimmedQuery = searchQuery.trim();
            final isSearching = trimmedQuery.isNotEmpty;
            final isBatchAdding =
                isAddingAllCategories || addingCategory != null;
            final visibleTemplates = filterPresetTemplates(
              category: selectedCategory,
              query: searchQuery,
            );

            // 按当前列数将模板分组为「分类小标题」+「每行 N 列卡片」（全部与单分类统一带小标题）
            List<Object> buildRows(int columns) {
              final rows = <Object>[];
              void appendChunked(List<BiliFeedPresetTemplate> items) {
                for (int i = 0; i < items.length; i += columns) {
                  final end = (i + columns).clamp(0, items.length);
                  rows.add(items.sublist(i, end));
                }
              }

              final cats = selectedCategory == null
                  ? BiliFeedPresetCategory.values
                  : [selectedCategory!];
              for (final cat in cats) {
                final items = visibleTemplates
                    .where((t) => t.category == cat)
                    .toList(growable: false);
                if (items.isEmpty) continue;
                rows.add((category: cat, count: items.length));
                appendChunked(items);
              }
              return rows;
            }

            void selectCategory(BiliFeedPresetCategory? category) {
              if (selectedCategory == category) return;
              selectedCategory = category;
              setSheetState(() {});
              if (listController.hasClients) {
                listController.jumpTo(0);
              }
            }

            void updateSearchQuery(String value) {
              if (searchQuery == value) return;
              searchQuery = value;
              setSheetState(() {});
              if (listController.hasClients) {
                listController.jumpTo(0);
              }
            }

            void toggleSearchBar() {
              showSearchBar = !showSearchBar;
              if (showSearchBar) {
                setSheetState(() {});
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (sheetCtx.mounted && showSearchBar) {
                    searchFocusNode.requestFocus();
                  }
                });
              } else {
                searchFocusNode.unfocus();
                final hadQuery =
                    searchQuery.isNotEmpty || searchController.text.isNotEmpty;
                if (hadQuery) {
                  searchController.clear();
                  searchQuery = '';
                }
                setSheetState(() {});
                if (hadQuery && listController.hasClients) {
                  listController.jumpTo(0);
                }
              }
            }

            Future<void> triggerAdd(
              BiliFeedPresetTemplate tpl, {
              required bool needConfirm,
            }) async {
              if (addingIds.contains(tpl.id) || isBatchAdding) return;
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

            Future<void> triggerAddCategory(BiliFeedPresetCategory cat) async {
              if (isBatchAdding) return;
              final catCount = activeBiliFeedPresetTemplates
                  .where((t) => t.category == cat)
                  .length;
              final baseGroupName = cat.shortGroupName;
              final nextName = BiliFeedGroup.uniqueNameWithSuffix(
                baseGroupName,
                groups.map((g) => g.name),
              );
              if (nextName != baseGroupName) {
                final confirmed = await showDialog<bool>(
                  context: context,
                  builder: (dialogCtx) => AlertDialog(
                    title: const Text('重复添加分类分组'),
                    content: Text(
                      '当前已有「$baseGroupName」一级分组，再添加将命名为「$nextName」（共 $catCount 套模板副本），确定继续吗？',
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
              addingCategory = cat;
              setSheetState(() {});
              try {
                await _addPresetCategoryBatch(cat);
              } finally {
                addingCategory = null;
                if (sheetCtx.mounted) {
                  setSheetState(() {});
                }
              }
            }

            Future<void> triggerAddAllCategories() async {
              if (isBatchAdding) return;
              const allCats = BiliFeedPresetCategory.values;
              final activeTemplates = activeBiliFeedPresetTemplates;
              int countOf(BiliFeedPresetCategory cat) =>
                  activeTemplates.where((t) => t.category == cat).length;
              String formatCats(Iterable<BiliFeedPresetCategory> cats) => cats
                  .map((c) => '${c.shortGroupName}(${countOf(c)})')
                  .join('、');

              final existingNames = groups.map((g) => g.name.trim()).toSet();
              final existingCats = allCats
                  .where((c) => existingNames.contains(c.shortGroupName))
                  .toList(growable: false);
              final missingCats = allCats
                  .where((c) => !existingNames.contains(c.shortGroupName))
                  .toList(growable: false);

              late final String dialogTitle;
              late final String dialogContent;
              late final String confirmLabel;
              late final List<BiliFeedPresetCategory> targetCats;

              if (existingCats.isEmpty) {
                targetCats = allCats;
                dialogTitle = '一键分组添加全部模板';
                dialogContent =
                    '将按 ${allCats.length} 个分类创建一级分组：${formatCats(allCats)}，共 ${activeTemplates.length} 套模板。确定添加吗？';
                confirmLabel = '确认添加';
              } else if (missingCats.isNotEmpty) {
                targetCats = missingCats;
                final missingTotal = missingCats.fold<int>(
                  0,
                  (sum, c) => sum + countOf(c),
                );
                dialogTitle = '补齐缺失分类分组';
                dialogContent =
                    '检测到已有「${existingCats.map((c) => c.shortGroupName).join('、')}」，本次将自动跳过并补齐其余 ${missingCats.length} 个分类：${formatCats(missingCats)}（共 $missingTotal 套），确定继续吗？';
                confirmLabel = '补齐添加';
              } else {
                targetCats = allCats;
                final simulatedNames = Set<String>.of(existingNames);
                final nextNames = <String>[];
                for (final c in allCats) {
                  final next = BiliFeedGroup.uniqueNameWithSuffix(
                    c.shortGroupName,
                    simulatedNames,
                  );
                  simulatedNames.add(next);
                  nextNames.add(next);
                }
                dialogTitle = '重复添加全部分类分组';
                dialogContent =
                    '全部 ${allCats.length} 个分类分组均已存在，再添加将分别新建编号副本（${nextNames.join('、')}，共 ${activeTemplates.length} 套），确定继续吗？';
                confirmLabel = '全部再添加';
              }

              final confirmed = await showDialog<bool>(
                context: context,
                builder: (dialogCtx) => AlertDialog(
                  title: Text(dialogTitle),
                  content: Text(dialogContent),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.of(dialogCtx).pop(false),
                      child: const Text('取消'),
                    ),
                    FilledButton(
                      onPressed: () => Navigator.of(dialogCtx).pop(true),
                      child: Text(confirmLabel),
                    ),
                  ],
                ),
              );
              if (confirmed != true || !sheetCtx.mounted) return;

              isAddingAllCategories = true;
              setSheetState(() {});
              try {
                await _addAllPresetCategoriesBatch(targetCats);
              } finally {
                isAddingAllCategories = false;
                if (sheetCtx.mounted) {
                  setSheetState(() {});
                }
              }
            }

            void showTemplatePreview(BiliFeedPresetTemplate tpl) {
              final matchedChannel = _findLatestMatchedChannel(tpl);
              final isAdded = matchedChannel != null;
              final badges = tpl.filterBadges;
              showDialog<void>(
                context: context,
                builder: (dialogCtx) {
                  final dlgScheme = ColorScheme.of(dialogCtx);
                  return AlertDialog(
                    title: Row(
                      children: [
                        Expanded(
                          child: Wrap(
                            spacing: 6,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                tpl.name,
                                style: const TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              _buildMetaBadge(
                                dlgScheme,
                                label: tpl.category.label,
                              ),
                              if (isAdded)
                                _buildMetaBadge(
                                  dlgScheme,
                                  label: '已添加',
                                  highlight: true,
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    content: SizedBox(
                      width: double.maxFinite,
                      child: SingleChildScrollView(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              tpl.description,
                              style: TextStyle(
                                fontSize: 13,
                                height: 1.45,
                                color: dlgScheme.onSurfaceVariant,
                              ),
                            ),
                            if (badges.isNotEmpty) ...[
                              const SizedBox(height: 10),
                              Wrap(
                                spacing: 6,
                                runSpacing: 4,
                                children: [
                                  for (final b in badges)
                                    _buildMetaBadge(
                                      dlgScheme,
                                      label: b,
                                      highlight: b == '仅精选',
                                    ),
                                ],
                              ),
                            ],
                            const SizedBox(height: 12),
                            Text(
                              '包含规则（${tpl.keywords.length} 条）',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: dlgScheme.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(height: 8),
                            for (int i = 0; i < tpl.keywords.length; i++) ...[
                              if (i > 0) const SizedBox(height: 6),
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 7,
                                ),
                                decoration: BoxDecoration(
                                  color: dlgScheme.surfaceContainerHighest
                                      .withValues(alpha: 0.45),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  tpl.keywords[i],
                                  style: TextStyle(
                                    fontSize: 12,
                                    height: 1.4,
                                    color: dlgScheme.onSurface,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.of(dialogCtx).pop(),
                        child: const Text('关闭'),
                      ),
                      if (isAdded) ...[
                        TextButton(
                          onPressed: () {
                            Navigator.of(dialogCtx).pop();
                            Navigator.of(sheetCtx).pop();
                            _openChannelRules(matchedChannel);
                          },
                          child: const Text('去编辑'),
                        ),
                        FilledButton.tonal(
                          onPressed: () {
                            Navigator.of(dialogCtx).pop();
                            triggerAdd(tpl, needConfirm: true);
                          },
                          child: const Text('再添加'),
                        ),
                      ] else
                        FilledButton(
                          onPressed: () {
                            Navigator.of(dialogCtx).pop();
                            triggerAdd(tpl, needConfirm: false);
                          },
                          child: const Text('添加'),
                        ),
                    ],
                  );
                },
              );
            }

            Widget buildCompactTemplateCard(BiliFeedPresetTemplate tpl) {
              final matchedChannel = _findLatestMatchedChannel(tpl);
              final isAdded = matchedChannel != null;
              final isAdding = addingIds.contains(tpl.id);
              final badges = tpl.filterBadges;
              return Material(
                color: colorScheme.surfaceContainerHighest.withValues(
                  alpha: 0.35,
                ),
                borderRadius: BorderRadius.circular(12),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => showTemplatePreview(tpl),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(11, 10, 11, 10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Expanded(
                              child: Wrap(
                                spacing: 5,
                                runSpacing: 3,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  Text(
                                    tpl.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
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
                            ),
                            Icon(
                              Icons.info_outline_rounded,
                              size: 14,
                              color: colorScheme.outline.withValues(
                                alpha: 0.65,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          tpl.description,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
                            height: 1.35,
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 7),
                        Wrap(
                          spacing: 4,
                          runSpacing: 4,
                          children: [
                            if (badges.isNotEmpty)
                              for (final b in badges)
                                _buildMetaBadge(
                                  colorScheme,
                                  label: b,
                                  highlight: b == '仅精选',
                                )
                            else
                              _buildMetaBadge(
                                colorScheme,
                                label: '${tpl.keywords.length}条规则',
                              ),
                          ],
                        ),
                        const Spacer(),
                        const SizedBox(height: 9),
                        if (isAdded)
                          Row(
                            spacing: 6,
                            children: [
                              Expanded(
                                child: SizedBox(
                                  height: 30,
                                  child: TextButton(
                                    onPressed: isAdding || isBatchAdding
                                        ? null
                                        : () {
                                            final target = matchedChannel;
                                            Navigator.of(sheetCtx).pop();
                                            _openChannelRules(target);
                                          },
                                    style: TextButton.styleFrom(
                                      padding: EdgeInsets.zero,
                                      tapTargetSize:
                                          MaterialTapTargetSize.shrinkWrap,
                                      textStyle: const TextStyle(fontSize: 12),
                                    ),
                                    child: const Text('去编辑'),
                                  ),
                                ),
                              ),
                              Expanded(
                                child: SizedBox(
                                  height: 30,
                                  child: OutlinedButton(
                                    onPressed: isAdding || isBatchAdding
                                        ? null
                                        : () => triggerAdd(
                                            tpl,
                                            needConfirm: true,
                                          ),
                                    style: OutlinedButton.styleFrom(
                                      padding: EdgeInsets.zero,
                                      tapTargetSize:
                                          MaterialTapTargetSize.shrinkWrap,
                                      textStyle: const TextStyle(fontSize: 12),
                                    ),
                                    child: Text(isAdding ? '添加中' : '再添加'),
                                  ),
                                ),
                              ),
                            ],
                          )
                        else
                          SizedBox(
                            width: double.infinity,
                            height: 30,
                            child: FilledButton.tonal(
                              onPressed: isAdding || isBatchAdding
                                  ? null
                                  : () => triggerAdd(
                                      tpl,
                                      needConfirm: false,
                                    ),
                              style: FilledButton.styleFrom(
                                padding: EdgeInsets.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                textStyle: const TextStyle(fontSize: 12.5),
                              ),
                              child: Text(isAdding ? '添加中…' : '添加'),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              );
            }

            Future<void> triggerCheckTemplateUpdates() async {
              if (isCheckingUpdates || isBatchAdding) return;
              isCheckingUpdates = true;
              setSheetState(() {});
              try {
                final result =
                    await BiliPresetTemplatesUpdater.checkForUpdatesNow();
                if (!sheetCtx.mounted) return;

                final outdated = BiliPresetTemplatesUpdater.findOutdatedChannels(
                  channels: channels,
                  channelRules: _channelRules,
                );

                switch (result.status) {
                  case PresetTemplatesCheckStatus.updated:
                    SmartDialog.showToast(
                      '模板防噪词库已热更新至 v${result.version}'
                      '${result.sourceName != null ? '（${result.sourceName}）' : ''}',
                    );
                  case PresetTemplatesCheckStatus.alreadyLatest:
                    if (outdated.isEmpty) {
                      SmartDialog.showToast(
                        '当前已是最新模板词库（v${result.version}）',
                      );
                    }
                  case PresetTemplatesCheckStatus.failed:
                    SmartDialog.showToast('检查模板更新失败，请稍后重试');
                    return;
                }

                if (outdated.isEmpty || !mounted || !sheetCtx.mounted) return;

                final previewNames = outdated
                    .take(5)
                    .map((e) => e.channel.name)
                    .join('、');
                final suffix = outdated.length > 5
                    ? ' 等 ${outdated.length} 个频道'
                    : '';
                final confirmed = await showDialog<bool>(
                  context: context,
                  builder: (dialogCtx) => AlertDialog(
                    title: const Text('同步最新防噪规则'),
                    content: Text(
                      '检测到已添加的预设频道「$previewNames$suffix」有新的防噪规则更新（v${result.version}）。\n\n'
                      '同步后仅更新预设规则词，你手动添加的自定义规则与开关状态将完整保留。确定同步吗？',
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.of(dialogCtx).pop(false),
                        child: const Text('暂不同步'),
                      ),
                      FilledButton(
                        onPressed: () => Navigator.of(dialogCtx).pop(true),
                        child: const Text('同步防噪规则'),
                      ),
                    ],
                  ),
                );
                if (confirmed != true || !mounted) return;

                final syncResult = await BiliPresetTemplatesUpdater
                    .syncChannelsWithActiveTemplates(channels: channels);
                if (!mounted) return;
                _refreshChannelRules();
                for (final entry in outdated) {
                  final tag = 'curated_${entry.channel.id}';
                  if (Get.isRegistered<BiliFeedController>(tag: tag)) {
                    Get.find<BiliFeedController>(tag: tag).markNeedReload();
                  }
                }
                setState(() {});
                if (sheetCtx.mounted) {
                  setSheetState(() {});
                }
                SmartDialog.showToast(
                  '已为 ${syncResult.updatedChannelCount} 个频道同步 ${syncResult.updatedRuleCount} 条防噪规则',
                );
              } finally {
                isCheckingUpdates = false;
                if (sheetCtx.mounted) {
                  setSheetState(() {});
                }
              }
            }

            final templateVerText = BiliPresetTemplatesUpdater.isUsingCachedRules
                ? 'v${BiliPresetTemplatesUpdater.activeVersion} 热更'
                : 'v${BiliPresetTemplatesUpdater.activeVersion}';

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(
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
                            const SizedBox(height: 2),
                            Text(
                              '点击卡片可预览完整规则',
                              style: TextStyle(
                                fontSize: 11.5,
                                color: colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 4),
                      IconButton(
                        key: const ValueKey('preset_toggle_search'),
                        tooltip: showSearchBar ? '收起搜索' : '搜索模板',
                        onPressed: toggleSearchBar,
                        isSelected: showSearchBar,
                        icon: Icon(
                          showSearchBar
                              ? Icons.search_off_rounded
                              : Icons.search_rounded,
                          size: 20,
                        ),
                        style: IconButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          foregroundColor: showSearchBar
                              ? colorScheme.primary
                              : colorScheme.onSurfaceVariant,
                          backgroundColor: showSearchBar
                              ? colorScheme.primaryContainer.withValues(
                                  alpha: 0.55,
                                )
                              : null,
                        ),
                      ),
                      const SizedBox(width: 4),
                      FilledButton.tonalIcon(
                        key: const ValueKey('preset_batch_add_all'),
                        onPressed: isBatchAdding
                            ? null
                            : triggerAddAllCategories,
                        icon: const Icon(
                          Icons.library_add_outlined,
                          size: 15,
                        ),
                        label: Text(
                          isAddingAllCategories ? '添加中…' : '全部分组添加',
                        ),
                        style: FilledButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                          ),
                          textStyle: const TextStyle(fontSize: 12),
                        ),
                      ),
                    ],
                  ),
                ),
                if (showSearchBar)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                    child: TextField(
                      controller: searchController,
                      focusNode: searchFocusNode,
                      onChanged: updateSearchQuery,
                      textInputAction: TextInputAction.search,
                      textAlignVertical: TextAlignVertical.center,
                      decoration: InputDecoration(
                        isDense: true,
                        hintText: '搜索模板名称、简介或关键词',
                        hintStyle: TextStyle(
                          fontSize: 13,
                          color: colorScheme.onSurfaceVariant,
                        ),
                        prefixIcon: const Icon(Icons.search_rounded, size: 19),
                        prefixIconConstraints: const BoxConstraints.tightFor(
                          width: 38,
                          height: 36,
                        ),
                        suffixIcon: isSearching
                            ? IconButton(
                                tooltip: '清空搜索',
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints.tightFor(
                                  width: 36,
                                  height: 36,
                                ),
                                style: IconButton.styleFrom(
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                ),
                                icon: const Icon(Icons.close_rounded, size: 18),
                                onPressed: () {
                                  searchController.clear();
                                  updateSearchQuery('');
                                },
                              )
                            : null,
                        suffixIconConstraints: const BoxConstraints.tightFor(
                          width: 36,
                          height: 36,
                        ),
                        filled: true,
                        fillColor: colorScheme.surfaceContainerHighest
                            .withValues(
                              alpha: 0.45,
                            ),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: BorderSide.none,
                        ),
                      ),
                      style: const TextStyle(fontSize: 13.5),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      ChoiceChip(
                        label: const Text('全部'),
                        selected: selectedCategory == null,
                        showCheckmark: false,
                        onSelected: (_) => selectCategory(null),
                        labelPadding: const EdgeInsets.symmetric(horizontal: 6),
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        visualDensity: VisualDensity.compact,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      for (final cat in BiliFeedPresetCategory.values)
                        ChoiceChip(
                          label: Text(cat.shortGroupName),
                          selected: selectedCategory == cat,
                          showCheckmark: false,
                          onSelected: (_) => selectCategory(cat),
                          labelPadding: const EdgeInsets.symmetric(
                            horizontal: 6,
                          ),
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          visualDensity: VisualDensity.compact,
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                        ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: visibleTemplates.isEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.search_off_rounded,
                                  size: 36,
                                  color: colorScheme.outline,
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  selectedCategory == null
                                      ? '未找到匹配「$trimmedQuery」的模板'
                                      : '「${selectedCategory!.label}」中未找到匹配「$trimmedQuery」的模板',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: colorScheme.onSurfaceVariant,
                                  ),
                                ),
                                const SizedBox(height: 10),
                                Wrap(
                                  spacing: 8,
                                  children: [
                                    if (selectedCategory != null)
                                      FilledButton.tonal(
                                        onPressed: () => selectCategory(null),
                                        style: FilledButton.styleFrom(
                                          visualDensity: VisualDensity.compact,
                                        ),
                                        child: const Text('在全部中搜索'),
                                      ),
                                    TextButton(
                                      onPressed: () {
                                        searchController.clear();
                                        updateSearchQuery('');
                                      },
                                      style: TextButton.styleFrom(
                                        visualDensity: VisualDensity.compact,
                                      ),
                                      child: const Text('清空搜索'),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        )
                      : LayoutBuilder(
                          builder: (context, constraints) {
                            final columns = constraints.maxWidth >= 640 ? 3 : 2;
                            final rows = buildRows(columns);
                            return ListView.builder(
                              controller: listController,
                              keyboardDismissBehavior:
                                  ScrollViewKeyboardDismissBehavior.onDrag,
                              padding: EdgeInsets.fromLTRB(
                                16,
                                12,
                                16,
                                16 + viewPadding.bottom,
                              ),
                              itemCount: rows.length + 1,
                              itemBuilder: (context, index) {
                                if (index == rows.length) {
                                  return Padding(
                                    padding: const EdgeInsets.only(
                                      top: 16,
                                      bottom: 4,
                                    ),
                                    child: Center(
                                      child: InkWell(
                                        key: const ValueKey(
                                          'preset_check_update',
                                        ),
                                        borderRadius: BorderRadius.circular(
                                          999,
                                        ),
                                        onTap:
                                            isCheckingUpdates || isBatchAdding
                                            ? null
                                            : triggerCheckTemplateUpdates,
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 10,
                                            vertical: 6,
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Text(
                                                '预设模板词库 $templateVerText · '
                                                '${isCheckingUpdates ? '检查更新中…' : '检查更新'}',
                                                style: TextStyle(
                                                  fontSize: 11.5,
                                                  color:
                                                      BiliPresetTemplatesUpdater
                                                          .isUsingCachedRules
                                                      ? colorScheme.primary
                                                      : colorScheme
                                                            .onSurfaceVariant,
                                                ),
                                              ),
                                              const SizedBox(width: 4),
                                              SizedBox(
                                                width: 15,
                                                height: 15,
                                                child: Center(
                                                  child: isCheckingUpdates
                                                      ? const SizedBox(
                                                          width: 10.5,
                                                          height: 10.5,
                                                          child:
                                                              CircularProgressIndicator(
                                                                strokeWidth:
                                                                    1.5,
                                                                padding:
                                                                    EdgeInsets
                                                                        .zero,
                                                              ),
                                                        )
                                                      : Icon(
                                                          Icons.refresh_rounded,
                                                          size: 15,
                                                          color: colorScheme
                                                              .primary,
                                                        ),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                                  );
                                }
                                final entry = rows[index];
                                if (entry
                                    is ({
                                      BiliFeedPresetCategory category,
                                      int count,
                                    })) {
                                  final isThisAdding =
                                      addingCategory == entry.category;
                                  return Padding(
                                    padding: EdgeInsets.only(
                                      top: index == 0 ? 0 : 14,
                                      bottom: 8,
                                    ),
                                    child: Row(
                                      children: [
                                        Container(
                                          width: 3,
                                          height: 13,
                                          decoration: BoxDecoration(
                                            color: colorScheme.primary,
                                            borderRadius: BorderRadius.circular(
                                              2,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 7),
                                        Expanded(
                                          child: Text(
                                            '${entry.category.label}（${entry.count}）',
                                            style: TextStyle(
                                              fontSize: 13,
                                              fontWeight: FontWeight.w600,
                                              color:
                                                  colorScheme.onSurfaceVariant,
                                            ),
                                          ),
                                        ),
                                        if (!isSearching)
                                          TextButton.icon(
                                            key: ValueKey(
                                              'preset_batch_add_${entry.category.name}',
                                            ),
                                            onPressed: isBatchAdding
                                                ? null
                                                : () => triggerAddCategory(
                                                    entry.category,
                                                  ),
                                            icon: const Icon(
                                              Icons.create_new_folder_outlined,
                                              size: 14,
                                            ),
                                            label: Text(
                                              isThisAdding ? '添加中…' : '一键添加',
                                            ),
                                            style: TextButton.styleFrom(
                                              visualDensity:
                                                  VisualDensity.compact,
                                              tapTargetSize:
                                                  MaterialTapTargetSize
                                                      .shrinkWrap,
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 8,
                                                    vertical: 2,
                                                  ),
                                              minimumSize: const Size(0, 26),
                                              textStyle: const TextStyle(
                                                fontSize: 12,
                                                fontWeight: FontWeight.w500,
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                  );
                                }

                                final rowItems =
                                    entry as List<BiliFeedPresetTemplate>;
                                final isNextRow =
                                    index + 1 < rows.length &&
                                    rows[index + 1]
                                        is List<BiliFeedPresetTemplate>;
                                return Padding(
                                  padding: EdgeInsets.only(
                                    bottom: isNextRow ? 10 : 0,
                                  ),
                                  child: IntrinsicHeight(
                                    child: Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      spacing: 10,
                                      children: [
                                        for (final tpl in rowItems)
                                          Expanded(
                                            child: buildCompactTemplateCard(
                                              tpl,
                                            ),
                                          ),
                                        for (
                                          int i = rowItems.length;
                                          i < columns;
                                          i++
                                        )
                                          const Expanded(
                                            child: SizedBox.shrink(),
                                          ),
                                      ],
                                    ),
                                  ),
                                );
                              },
                            );
                          },
                        ),
                ),
              ],
            );
          },
        );
        });
      },
    ).whenComplete(
      () => Future<void>.delayed(
        const Duration(milliseconds: 300),
        () {
          searchController.dispose();
          searchFocusNode.dispose();
          listController.dispose();
        },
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
                        labelText: '分组名称（最多 3 个字）',
                        hintText: '例如：视野、国风、自选',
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

  void _enterBatchMode() {
    if (channels.isEmpty) return;
    _clearDragState();
    setState(() {
      _isBatchMode = true;
      _selectedBatchChannelIds.clear();
    });
  }

  void _exitBatchMode() {
    if (!_isBatchMode) return;
    setState(() {
      _isBatchMode = false;
      _selectedBatchChannelIds.clear();
    });
  }

  void _toggleBatchChannel(String channelId) {
    setState(() {
      if (!_selectedBatchChannelIds.add(channelId)) {
        _selectedBatchChannelIds.remove(channelId);
      }
    });
  }

  bool? _groupBatchCheckState(BiliFeedGroupItem groupItem) {
    if (groupItem.channels.isEmpty) return false;
    final selectedCount = groupItem.channels
        .where((c) => _selectedBatchChannelIds.contains(c.id))
        .length;
    if (selectedCount == 0) return false;
    if (selectedCount == groupItem.channels.length) return true;
    return null;
  }

  void _toggleBatchGroup(BiliFeedGroupItem groupItem) {
    final ids = groupItem.channels.map((c) => c.id);
    final allSelected =
        groupItem.channels.isNotEmpty &&
        groupItem.channels.every(
          (c) => _selectedBatchChannelIds.contains(c.id),
        );
    setState(() {
      if (allSelected) {
        _selectedBatchChannelIds.removeAll(ids);
      } else {
        _selectedBatchChannelIds.addAll(ids);
      }
    });
  }

  void _toggleSelectAllBatch() {
    setState(() {
      if (_isAllBatchSelected) {
        _selectedBatchChannelIds.clear();
      } else {
        _selectedBatchChannelIds
          ..clear()
          ..addAll(channels.map((c) => c.id));
      }
    });
  }

  void _toggleExpandAllGroups() {
    setState(() {
      if (_isAllGroupsExpanded) {
        _expandedGroupIds.clear();
      } else {
        _expandedGroupIds
          ..clear()
          ..addAll(groups.map((g) => g.id));
      }
    });
  }

  /// 清空全部频道并重置为 1 个全新的默认空白「选推」频道（0 条规则）
  Future<void> _resetAllChannelsToBlankDefault() async {
    final allOldIds = channels.map((c) => c.id).toList(growable: false);
    for (final id in allOldIds) {
      _channelRules.remove(id);
      _deletedChannelIds.add(id);
      BiliFeedRequestScheduler.instance.cancelChannel(id);
      await BiliFeedStorage.deleteChannelData(id);
    }
    final freshDefault = BiliFeedChannel(
      id: BiliFeedStorage.defaultChannelId,
      name: '选推',
      enabled: true,
      order: 0,
    );
    await BiliFeedStorage.saveRules(
      const <BiliFeedRule>[],
      channelId: freshDefault.id,
    );
    channels = [freshDefault];
    groups = <BiliFeedGroup>[];
    _expandedGroupIds.clear();
    _channelRules
      ..clear()
      ..[freshDefault.id] = <BiliFeedRule>[];
    _isBatchMode = false;
    _selectedBatchChannelIds.clear();
    await _saveState();
  }

  Future<void> _batchSetEnabled(bool enabled) async {
    if (_selectedBatchChannelIds.isEmpty) return;
    final selectedIds = Set<String>.of(_selectedBatchChannelIds);
    final topItems = _topLevelItems;
    final changedCount = BiliFeedGroupOps.setChannelsEnabled(
      currentTopItems: topItems,
      selectedChannelIds: selectedIds,
      enabled: enabled,
    );
    await _saveState(topItems: topItems);
    if (!mounted) return;
    setState(_selectedBatchChannelIds.clear);
    final actionText = enabled ? '启用' : '关闭';
    SmartDialog.showToast(
      changedCount > 0
          ? '已$actionText ${selectedIds.length} 个频道'
          : '所选频道均已处于$actionText状态',
    );
  }

  void _batchDeleteSelected() {
    if (_selectedBatchChannelIds.isEmpty) return;
    final selectedIds = Set<String>.of(_selectedBatchChannelIds);
    final deleteAll = selectedIds.length >= channels.length;
    final preview = BiliFeedGroupOps.removeChannels(
      currentTopItems: _topLevelItems,
      channelIdsToRemove: selectedIds,
    );
    final removedGroupCount = preview.removedGroupNames.length;
    bool isSubmitting = false;

    showDialog(
      context: context,
      builder: (dialogCtx) {
        final colorScheme = Theme.of(dialogCtx).colorScheme;
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            final String title = deleteAll
                ? '清空全部频道并重置'
                : '批量删除选推频道';
            final String content = deleteAll
                ? '已选中全部 ${channels.length} 个频道，确定清空并重置为 1 个默认空白选推吗？全部规则与缓存将被清空。'
                : removedGroupCount > 0
                ? '确定删除选中的 ${selectedIds.length} 个频道（含 $removedGroupCount 个整组）吗？规则与缓存将被清空。'
                : '确定删除选中的 ${selectedIds.length} 个频道吗？规则与缓存将被清空。';
            return AlertDialog(
              title: Text(title),
              content: Text(content),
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
                          if (deleteAll) {
                            try {
                              await _resetAllChannelsToBlankDefault();
                              if (mounted) {
                                SmartDialog.showToast('已清空全部频道并重置为默认选推');
                              }
                            } finally {
                              if (mounted) {
                                setState(() {});
                              }
                            }
                            return;
                          }
                          try {
                            final result = BiliFeedGroupOps.removeChannels(
                              currentTopItems: _topLevelItems,
                              channelIdsToRemove: selectedIds,
                            );
                            for (final id in result.removedChannelIds) {
                              _channelRules.remove(id);
                              _deletedChannelIds.add(id);
                              BiliFeedRequestScheduler.instance.cancelChannel(
                                id,
                              );
                              await BiliFeedStorage.deleteChannelData(id);
                            }
                            _selectedBatchChannelIds.clear();
                            await _saveState(topItems: result.topItems);
                            if (mounted) {
                              SmartDialog.showToast(
                                '已删除 ${result.removedChannelIds.length} 个频道',
                              );
                            }
                          } finally {
                            if (mounted) {
                              setState(() {});
                            }
                          }
                        },
                  child: Text(deleteAll ? '清空并重置' : '删除'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _batchMergeToGroup() {
    if (_selectedBatchChannelIds.isEmpty) return;
    final selectedIds = Set<String>.of(_selectedBatchChannelIds);
    final nameController = TextEditingController();
    String? targetGroupId;
    bool createNewGroup = true;
    String? errorText;

    showDialog(
      context: context,
      builder: (dialogCtx) {
        final colorScheme = Theme.of(dialogCtx).colorScheme;
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            return AlertDialog(
              title: Text('将 ${selectedIds.length} 个频道合并到分组'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (groups.isNotEmpty) ...[
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          ChoiceChip(
                            label: const Text('新建分组'),
                            selected: createNewGroup,
                            onSelected: (_) => setDialogState(() {
                              createNewGroup = true;
                              errorText = null;
                            }),
                          ),
                          for (final g in groups)
                            ChoiceChip(
                              label: Text(g.name),
                              selected: !createNewGroup && targetGroupId == g.id,
                              onSelected: (_) => setDialogState(() {
                                createNewGroup = false;
                                targetGroupId = g.id;
                                errorText = null;
                              }),
                            ),
                        ],
                      ),
                      const SizedBox(height: 12),
                    ],
                    if (createNewGroup)
                      TextField(
                        controller: nameController,
                        autofocus: true,
                        inputFormatters: const [_FullWidthNameInputFormatter()],
                        decoration: InputDecoration(
                          labelText: '新分组名称（最多 3 个字）',
                          hintText: '例如：视野、国风、自选',
                          errorText: errorText,
                          counterText: _formatNameCounter(nameController.text),
                          border: const OutlineInputBorder(),
                        ),
                        onChanged: (_) => setDialogState(() {
                          errorText = null;
                        }),
                      )
                    else
                      Text(
                        '所选频道将追加并入所选分组，原组成员保持不变。',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogCtx).pop(),
                  child: const Text('取消'),
                ),
                FilledButton(
                  onPressed: () async {
                    if (createNewGroup) {
                      final trimmed = nameController.text.trim();
                      if (trimmed.isEmpty) {
                        setDialogState(() => errorText = '请输入分组名称');
                        return;
                      }
                      Navigator.of(dialogCtx).pop();
                      final result = BiliFeedGroupOps.applyMultiSelectMerge(
                        currentTopItems: _topLevelItems,
                        selectedChannelIds: selectedIds,
                        newGroupName: trimmed,
                      );
                      if (result.targetGroup != null) {
                        _expandedGroupIds.add(result.targetGroup!.id);
                      }
                      _selectedBatchChannelIds.clear();
                      await _saveState(topItems: result.topItems);
                      if (mounted) {
                        setState(() {});
                        SmartDialog.showToast(
                          '已合并 ${selectedIds.length} 个频道到新分组「${result.targetGroup?.name ?? trimmed}」',
                        );
                      }
                    } else {
                      final gid = targetGroupId;
                      if (gid == null) return;
                      Navigator.of(dialogCtx).pop();
                      final currentTop = _topLevelItems;
                      final mergedIds = Set<String>.of(selectedIds);
                      for (final item in currentTop) {
                        if (item is BiliFeedGroupItem && item.group.id == gid) {
                          mergedIds.addAll(item.channels.map((c) => c.id));
                          break;
                        }
                      }
                      final result = BiliFeedGroupOps.applyMultiSelectMerge(
                        currentTopItems: currentTop,
                        selectedChannelIds: mergedIds,
                        targetGroupId: gid,
                      );
                      _expandedGroupIds.add(gid);
                      _selectedBatchChannelIds.clear();
                      await _saveState(topItems: result.topItems);
                      if (mounted) {
                        setState(() {});
                        SmartDialog.showToast(
                          '已并入分组「${result.targetGroup?.name ?? ''}」',
                        );
                      }
                    }
                  },
                  child: const Text('确定'),
                ),
              ],
            );
          },
        );
      },
    ).whenComplete(nameController.dispose);
  }

  Future<void> _toggleAllGroupMembersEnabled(
    BiliFeedGroupItem groupItem,
  ) async {
    final members = groupItem.channels;
    if (members.isEmpty) return;
    final allEnabled = members.every((c) => c.enabled);
    final nextEnabled = !allEnabled;
    for (final ch in members) {
      ch.enabled = nextEnabled;
    }
    await _saveState();
    if (!mounted) return;
    setState(() {});
    final actionText = nextEnabled ? '启用' : '关闭';
    SmartDialog.showToast(
      '已全部$actionText「${groupItem.group.name}」内 ${members.length} 个子频道',
    );
  }

  void _deleteGroupAndChannels(BiliFeedGroupItem groupItem) {
    final remainingCount = channels.length - groupItem.channels.length;
    final deleteAll = remainingCount < 1;
    bool isSubmitting = false;
    showDialog(
      context: context,
      builder: (dialogCtx) {
        final colorScheme = Theme.of(dialogCtx).colorScheme;
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            return AlertDialog(
              title: Text(
                deleteAll ? '删除最后一组并重置' : '删除分组及全部子频道',
              ),
              content: Text(
                deleteAll
                    ? '「${groupItem.group.name}」包含当前全部 ${groupItem.channels.length} 个频道，确定删除并重置为 1 个默认空白选推吗？规则与缓存将被清空。'
                    : '确定删除「${groupItem.group.name}」及其包含的 ${groupItem.channels.length} 个选推频道吗？规则与缓存将被清空。',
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
                          if (deleteAll) {
                            await _resetAllChannelsToBlankDefault();
                            if (mounted) {
                              setState(() {});
                              SmartDialog.showToast(
                                '已删除分组「${groupItem.group.name}」并重置为默认选推',
                              );
                            }
                            return;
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
                  child: Text(deleteAll ? '删除并重置' : '删除'),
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
                              labelText: '新分组名称（最多 3 个字）',
                              hintText: '例如：视野、国风、自选',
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
                            labelText: '新分组名称（最多 3 个字）',
                            hintText: '例如：视野、国风、自选',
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

  Future<void> _moveChannelToTopLevelAt({
    required BiliFeedChannel channel,
    required int insertIndex,
  }) async {
    final result = BiliFeedGroupOps.extractChannelToTopLevelAt(
      currentTopItems: _topLevelItems,
      channelId: channel.id,
      insertIndex: insertIndex,
    );
    final normalized = BiliFeedStorage.normalizeTopLevelItems(result.topItems);
    setState(() {
      channels = normalized.channels;
      groups = normalized.groups;
    });
    await _saveState(topItems: result.topItems);
    if (mounted) {
      final extra = result.dissolvedGroupName != null
          ? '（「${result.dissolvedGroupName}」已自动解散）'
          : '';
      SmartDialog.showToast('已将「${channel.name}」移出为独立一级 Tab$extra');
    }
  }

  Future<void> _moveChannelIntoGroupAt({
    required BiliFeedChannel channel,
    required String targetGroupId,
    int? insertSubIndex,
  }) async {
    final fromGroupId = channel.groupId;
    final targetGroup = groups
        .where((g) => g.id == targetGroupId)
        .firstOrNull;
    if (targetGroup == null) return;
    final result = BiliFeedGroupOps.moveChannelIntoGroupAt(
      currentTopItems: _topLevelItems,
      channelId: channel.id,
      targetGroupId: targetGroupId,
      insertSubIndex: insertSubIndex,
    );
    _expandedGroupIds.add(targetGroupId);
    final normalized = BiliFeedStorage.normalizeTopLevelItems(result.topItems);
    setState(() {
      channels = normalized.channels;
      groups = normalized.groups;
    });
    await _saveState(topItems: result.topItems);
    if (mounted && fromGroupId != targetGroupId) {
      final extra = result.dissolvedGroupName != null
          ? '（「${result.dissolvedGroupName}」已自动解散）'
          : '';
      SmartDialog.showToast(
        '已将「${channel.name}」加入「${targetGroup.name}」$extra',
      );
    }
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

  @override
  Widget build(BuildContext context) {
    final colorScheme = ColorScheme.of(context);
    final viewPadding = MediaQuery.viewPaddingOf(context);
    final topItems = _topLevelItems;
    final selectedCount = _selectedBatchChannelIds.length;

    return PopScope(
      canPop: !_isBatchMode,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _isBatchMode) {
          _exitBatchMode();
        }
      },
      child: SimpleScaffold(
        appBar: _isBatchMode
            ? AppBar(
                leading: IconButton(
                  icon: const Icon(Icons.close_rounded),
                  tooltip: '退出批量管理',
                  onPressed: _exitBatchMode,
                ),
                title: Text('已选 $selectedCount / ${channels.length}'),
                actions: [
                  if (groups.isNotEmpty)
                    TextButton(
                      onPressed: _toggleExpandAllGroups,
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        minimumSize: const Size(0, 36),
                      ),
                      child: Text(_isAllGroupsExpanded ? '全部收起' : '全部展开'),
                    ),
                  TextButton(
                    onPressed: _toggleSelectAllBatch,
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      minimumSize: const Size(0, 36),
                    ),
                    child: Text(_isAllBatchSelected ? '取消全选' : '全部选中'),
                  ),
                  const SizedBox(width: 4),
                ],
              )
            : AppBar(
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
                    icon: const Icon(Icons.checklist_rounded),
                    tooltip: '批量管理',
                    onPressed: channels.isEmpty ? null : _enterBatchMode,
                  ),
                  IconButton(
                    icon: const Icon(Icons.import_export_outlined),
                    tooltip: '导入/导出频道文件',
                    onPressed: _showImportExport,
                  ),
                  const SizedBox(width: 4),
                ],
              ),
        fab: _isBatchMode
            ? null
            : Padding(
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
        body: Column(
          children: [
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final cardWidth = (constraints.maxWidth - 32).clamp(
                    200.0,
                    960.0,
                  );
                  return ListView(
                    padding: EdgeInsets.only(
                      bottom: _isBatchMode ? 16 : 84 + viewPadding.bottom,
                    ),
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
                        child: Text(
                          _isBatchMode
                              ? '点击勾选频道或分组；勾选分组将联动全选组内子频道，点分组标题可展开挑删'
                              : '1. 纯净无算法，点击频道卡片可配置规则\n'
                                    '2. 拖到缝隙可排序或移出分组；悬停另一卡片中央松手可合并或跨组迁移',
                          style: TextStyle(
                            fontSize: 12.5,
                            height: 1.5,
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                      if (_isBatchMode)
                        const SizedBox(height: 6)
                      else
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
                        if (_isBatchMode)
                          const SizedBox(height: 8)
                        else
                          _buildDropGapSlot(
                            colorScheme: colorScheme,
                            insertIndex: i + 1,
                          ),
                      ],
                    ],
                  );
                },
              ),
            ),
            if (_isBatchMode) _buildBatchBottomBar(colorScheme, viewPadding),
          ],
        ),
      ),
    );
  }

  Widget _buildBatchBottomBar(ColorScheme colorScheme, EdgeInsets viewPadding) {
    final selectedCount = _selectedBatchChannelIds.length;
    final hasSelection = selectedCount > 0;
    final isDeleteAll = hasSelection && selectedCount >= channels.length;

    Widget buildAction({
      required IconData icon,
      required String label,
      required VoidCallback? onTap,
      bool isDanger = false,
    }) {
      final enabled = onTap != null;
      final Color fg = !enabled
          ? colorScheme.onSurface.withValues(alpha: 0.36)
          : isDanger
          ? colorScheme.error
          : colorScheme.onSurface;
      return Expanded(
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 21, color: fg),
                const SizedBox(height: 3),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: isDanger && enabled
                        ? FontWeight.w600
                        : FontWeight.w500,
                    color: fg,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Material(
      color: colorScheme.surfaceContainerLow,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Divider(
            height: 1,
            color: colorScheme.outlineVariant.withValues(alpha: 0.5),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(
              8,
              4,
              8,
              6 + viewPadding.bottom,
            ),
            child: Row(
              children: [
                buildAction(
                  icon: Icons.visibility_outlined,
                  label: '启用',
                  onTap: hasSelection ? () => _batchSetEnabled(true) : null,
                ),
                buildAction(
                  icon: Icons.visibility_off_outlined,
                  label: '关闭',
                  onTap: hasSelection ? () => _batchSetEnabled(false) : null,
                ),
                buildAction(
                  icon: Icons.create_new_folder_outlined,
                  label: '合并分组',
                  onTap: hasSelection ? _batchMergeToGroup : null,
                ),
                buildAction(
                  icon: Icons.delete_outline_rounded,
                  label: isDeleteAll
                      ? '清空重置'
                      : hasSelection
                      ? '删除($selectedCount)'
                      : '删除',
                  onTap: hasSelection ? _batchDeleteSelected : null,
                  isDanger: true,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDropGapSlot({
    required ColorScheme colorScheme,
    required int insertIndex,
  }) {
    final ownerKey = 'top_gap_$insertIndex';
    final isDraggingAny = _draggingKey != null;
    final isHighlighted = _hoverInsertIndex == insertIndex;
    final showExtractBadge = isHighlighted && _draggingIsSubChannel;
    // 拖拽期间保持固定高度（不随高亮动态增高），避免下方卡片抖动偏离手指
    final double slotHeight = isDraggingAny
        ? (_draggingIsSubChannel ? 18 : 12)
        : 8;

    return DragTarget<_DragPayload>(
      onWillAcceptWithDetails: (details) =>
          _isEffectiveTopInsert(details.data, insertIndex),
      onMove: (details) {
        if (_isEffectiveTopInsert(details.data, insertIndex)) {
          _setTopHoverInsert(ownerKey, insertIndex);
        } else {
          _clearHoverByOwner(ownerKey);
        }
      },
      onLeave: (_) => _clearHoverByOwner(ownerKey),
      onAcceptWithDetails: (details) {
        final data = details.data;
        _clearDragState();
        switch (data) {
          case _DraggedTopItem(:final fromIndex):
            _reorderTopLevel(fromIndex, insertIndex);
          case _DraggedSubChannel(:final channel):
            _moveChannelToTopLevelAt(
              channel: channel,
              insertIndex: insertIndex,
            );
        }
      },
      builder: (context, candidateData, rejectedData) {
        return SizedBox(
          height: slotHeight,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Stack(
              clipBehavior: Clip.none,
              alignment: Alignment.center,
              children: [
                if (isHighlighted)
                  Container(
                    height: 3,
                    decoration: BoxDecoration(
                      color: colorScheme.primary,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                if (showExtractBadge)
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: colorScheme.surface,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: _buildMergeHintBadge(
                        colorScheme,
                        '松手移出为独立一级 Tab',
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildSubDropGapSlot({
    required ColorScheme colorScheme,
    required String groupId,
    required int subInsertIndex,
  }) {
    final ownerKey = 'sub_gap_${groupId}_$subInsertIndex';
    final isDraggingChannel =
        _draggingKey != null &&
        (_draggingIsSubChannel || _draggingKey!.startsWith('ch_'));
    final isHighlighted =
        _hoverSubGroupId == groupId && _hoverSubInsertIndex == subInsertIndex;
    // 拖拽期间保持固定高度，杜绝悬停导致子项上下跳动
    final double slotHeight = isDraggingChannel ? 10 : 6;

    return DragTarget<_DragPayload>(
      onWillAcceptWithDetails: (details) {
        final data = details.data;
        switch (data) {
          case _DraggedSubChannel():
            return _isEffectiveSubInsert(data, groupId, subInsertIndex);
          case _DraggedTopItem(:final item):
            return item is BiliFeedStandaloneItem;
        }
      },
      onMove: (details) {
        final data = details.data;
        if (data is _DraggedTopItem && data.item is! BiliFeedStandaloneItem) {
          return;
        }
        if (_isEffectiveSubInsert(data, groupId, subInsertIndex)) {
          _setSubHoverInsert(ownerKey, groupId, subInsertIndex);
        } else {
          _clearHoverByOwner(ownerKey);
        }
      },
      onLeave: (_) => _clearHoverByOwner(ownerKey),
      onAcceptWithDetails: (details) {
        final data = details.data;
        _clearDragState();
        final BiliFeedChannel? ch = switch (data) {
          _DraggedSubChannel(:final channel) => channel,
          _DraggedTopItem(item: BiliFeedStandaloneItem(:final channel)) =>
            channel,
          _ => null,
        };
        if (ch != null) {
          _moveChannelIntoGroupAt(
            channel: ch,
            targetGroupId: groupId,
            insertSubIndex: subInsertIndex,
          );
        }
      },
      builder: (context, candidateData, rejectedData) {
        return SizedBox(
          height: slotHeight,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Center(
              child: isHighlighted
                  ? Container(
                      height: 3,
                      decoration: BoxDecoration(
                        color: colorScheme.primary,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    )
                  : null,
            ),
          ),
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
    final ownerKey = 'top_card_${item.stableKey}';

    Widget buildDragHandle() {
      return Draggable<_DragPayload>(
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
            _draggingIsSubChannel = false;
          });
        },
        onDragUpdate: (d) => _lastDragGlobalPos = d.globalPosition,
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

    if (_isBatchMode) {
      switch (item) {
        case BiliFeedGroupItem():
          return _buildGroupFolderCard(
            colorScheme: colorScheme,
            groupItem: item,
            topIndex: index,
            cardWidth: cardWidth,
            dragData: dragData,
            dragHandle: const SizedBox.shrink(),
            isMergeHighlighted: false,
          );
        case BiliFeedStandaloneItem(:final channel):
          return _buildChannelCard(
            colorScheme: colorScheme,
            channel: channel,
            rules: _channelRules[channel.id] ?? const <BiliFeedRule>[],
            dragHandle: const SizedBox.shrink(),
            isMergeHighlighted: false,
            mergePromptText: '',
          );
      }
    }

    switch (item) {
      case BiliFeedGroupItem():
        // 分组卡片将 LongPressDraggable 与合并 DragTarget 限定在头部，避免与展开态子频道拖拽抢手势
        return AnimatedOpacity(
          duration: const Duration(milliseconds: 140),
          opacity: isSelfDragging ? 0.32 : 1.0,
          child: _buildGroupFolderCard(
            colorScheme: colorScheme,
            groupItem: item,
            topIndex: index,
            cardWidth: cardWidth,
            dragData: dragData,
            dragHandle: buildDragHandle(),
            isMergeHighlighted: isMergeHighlighted,
          ),
        );
      case BiliFeedStandaloneItem(:final channel):
        final coreCard = _buildChannelCard(
          colorScheme: colorScheme,
          channel: channel,
          rules: _channelRules[channel.id] ?? const <BiliFeedRule>[],
          dragHandle: buildDragHandle(),
          isMergeHighlighted: isMergeHighlighted,
          mergePromptText: '松手合并为一级分组',
        );
        return Builder(
          builder: (targetContext) => DragTarget<_DragPayload>(
            onWillAcceptWithDetails: (details) =>
                details.data.dragKey != item.stableKey,
            onMove: (details) {
              final dragged = details.data;
              if (dragged.dragKey == item.stableKey) return;
              final renderBox = targetContext.findRenderObject() as RenderBox?;
              final canMerge =
                  dragged is _DraggedSubChannel ||
                  (dragged is _DraggedTopItem &&
                      dragged.item is BiliFeedStandaloneItem);
              final pointerPos =
                  _lastDragGlobalPos ?? (details.offset + const Offset(0, 28));

              if (renderBox != null &&
                  renderBox.hasSize &&
                  renderBox.size.height > 0) {
                final localDy = renderBox.globalToLocal(pointerPos).dy;
                final ratio = localDy / renderBox.size.height;
                if (!canMerge) {
                  final nextInsert = ratio < 0.5 ? index : index + 1;
                  if (_isEffectiveTopInsert(dragged, nextInsert)) {
                    _setTopHoverInsert(ownerKey, nextInsert);
                  } else {
                    _clearHoverByOwner(ownerKey);
                  }
                  return;
                }
                if (ratio < 0.25) {
                  if (_isEffectiveTopInsert(dragged, index)) {
                    _setTopHoverInsert(ownerKey, index);
                  } else {
                    _clearHoverByOwner(ownerKey);
                  }
                } else if (ratio > 0.75) {
                  if (_isEffectiveTopInsert(dragged, index + 1)) {
                    _setTopHoverInsert(ownerKey, index + 1);
                  } else {
                    _clearHoverByOwner(ownerKey);
                  }
                } else {
                  _scheduleMergeHover(item.stableKey);
                }
              } else if (canMerge) {
                _scheduleMergeHover(item.stableKey);
              }
            },
            onLeave: (_) {
              _clearHoverByOwner(ownerKey);
              if (_pendingMergeKey == item.stableKey ||
                  _activeMergeTargetKey == item.stableKey) {
                _cancelPendingMerge();
              }
            },
            onAcceptWithDetails: (details) {
              final dragged = details.data;
              final draggedCh = switch (dragged) {
                _DraggedSubChannel(:final channel) => channel,
                _DraggedTopItem(
                  item: BiliFeedStandaloneItem(:final channel),
                ) =>
                  channel,
                _ => null,
              };
              final shouldMerge =
                  _activeMergeTargetKey == item.stableKey && draggedCh != null;
              final previewInsert = _hoverInsertIndex;
              _clearDragState();

              // 严格所见即所得：仅执行屏幕上实际高亮预示的合并或插入位置
              if (shouldMerge) {
                _promptCreateGroupFromMerge(
                  dragged: draggedCh,
                  target: channel,
                );
                return;
              }
              if (previewInsert == null) return;

              switch (dragged) {
                case _DraggedTopItem(:final fromIndex):
                  _reorderTopLevel(fromIndex, previewInsert);
                case _DraggedSubChannel(channel: final subCh):
                  _moveChannelToTopLevelAt(
                    channel: subCh,
                    insertIndex: previewInsert,
                  );
              }
            },
            builder: (context, candidateData, rejectedData) {
              return LongPressDraggable<_DragPayload>(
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
                    _draggingIsSubChannel = false;
                  });
                },
                onDragUpdate: (d) => _lastDragGlobalPos = d.globalPosition,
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
  }

  Widget _buildSubDragFeedback({
    required ColorScheme colorScheme,
    required BiliFeedChannel channel,
    required double width,
  }) {
    final count = (_channelRules[channel.id] ?? const []).length;
    final subtitle = channel.isUpSpaceChannel ? '$count 位UP主' : '$count 条规则';
    final icon = channel.isUpSpaceChannel
        ? Icons.people_outline_rounded
        : Icons.tune_rounded;

    return Material(
      elevation: 6,
      borderRadius: BorderRadius.circular(12),
      color: colorScheme.surfaceContainerHigh,
      child: SizedBox(
        width: width,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(
            children: [
              Icon(icon, size: 18, color: colorScheme.primary),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      channel.name,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                Icons.drag_handle_rounded,
                size: 18,
                color: colorScheme.primary,
              ),
            ],
          ),
        ),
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
    required int topIndex,
    required double cardWidth,
    required _DraggedTopItem dragData,
    required Widget dragHandle,
    required bool isMergeHighlighted,
  }) {
    final group = groupItem.group;
    final members = groupItem.channels;
    final enabledCount = groupItem.enabledChannels.length;
    final isExpanded = _expandedGroupIds.contains(group.id);
    final batchCheckState = _isBatchMode
        ? _groupBatchCheckState(groupItem)
        : false;
    final batchSelectedCount = _isBatchMode
        ? members
              .where((c) => _selectedBatchChannelIds.contains(c.id))
              .length
        : 0;
    final isBatchAnySelected = _isBatchMode && batchSelectedCount > 0;

    final Widget headerContent = InkWell(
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
                if (_isBatchMode)
                  Checkbox(
                    tristate: true,
                    value: batchCheckState,
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    onChanged: (_) => _toggleBatchGroup(groupItem),
                  )
                else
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
                              color: group.enabled ? null : colorScheme.outline,
                              decoration: group.enabled
                                  ? null
                                  : TextDecoration.lineThrough,
                            ),
                          ),
                          _buildMetaBadge(
                            colorScheme,
                            label: '一级分组',
                            highlight: group.enabled,
                          ),
                          if (isBatchAnySelected)
                            _buildMetaBadge(
                              colorScheme,
                              label: '已选 $batchSelectedCount/${members.length}',
                              highlight: true,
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
                if (!_isBatchMode) ...[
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
                        case 'toggle_all_members':
                          _toggleAllGroupMembersEnabled(groupItem);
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
                    itemBuilder: (context) {
                      final allMembersEnabled =
                          members.isNotEmpty && enabledCount == members.length;
                      return [
                        PopupMenuItem(
                          value: 'toggle_all_members',
                          child: Row(
                            spacing: 8,
                            children: [
                              Icon(
                                allMembersEnabled
                                    ? Icons.visibility_off_outlined
                                    : Icons.visibility_outlined,
                                size: 18,
                              ),
                              Text(
                                allMembersEnabled ? '全部关闭子频道' : '全部启用子频道',
                              ),
                            ],
                          ),
                        ),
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
                      ];
                    },
                  ),
                ],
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
                        strikethrough: !ch.enabled,
                        selected:
                            _isBatchMode &&
                            _selectedBatchChannelIds.contains(ch.id),
                      ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );

    final headerOwnerKey = 'group_header_${group.id}';
    final bodyOwnerKey = 'group_body_${group.id}';
    final Widget interactiveHeader = Builder(
      builder: (headerCtx) => DragTarget<_DragPayload>(
        onWillAcceptWithDetails: (details) {
          final dragged = details.data;
          if (dragged.dragKey == groupItem.stableKey) return false;
          // 自己组内的子频道拖到自己头部不触发「加入本组」
          if (dragged is _DraggedSubChannel &&
              dragged.fromGroupId == group.id) {
            return false;
          }
          return true;
        },
        onMove: (details) {
          final dragged = details.data;
          if (dragged.dragKey == groupItem.stableKey) return;
          if (dragged is _DraggedSubChannel &&
              dragged.fromGroupId == group.id) {
            return;
          }
          final renderBox = headerCtx.findRenderObject() as RenderBox?;
          final canMerge =
              dragged is _DraggedSubChannel ||
              (dragged is _DraggedTopItem &&
                  dragged.item is BiliFeedStandaloneItem);
          final pointerPos =
              _lastDragGlobalPos ?? (details.offset + const Offset(0, 28));

          if (renderBox != null &&
              renderBox.hasSize &&
              renderBox.size.height > 0) {
            final localDy = renderBox.globalToLocal(pointerPos).dy;
            final ratio = localDy / renderBox.size.height;
            if (!canMerge) {
              final nextInsert = ratio < 0.5 ? topIndex : topIndex + 1;
              if (_isEffectiveTopInsert(dragged, nextInsert)) {
                _setTopHoverInsert(headerOwnerKey, nextInsert);
              } else {
                _clearHoverByOwner(headerOwnerKey);
              }
              return;
            }
            if (ratio < 0.25) {
              if (_isEffectiveTopInsert(dragged, topIndex)) {
                _setTopHoverInsert(headerOwnerKey, topIndex);
              } else {
                _clearHoverByOwner(headerOwnerKey);
              }
            } else if (!isExpanded && ratio > 0.75) {
              if (_isEffectiveTopInsert(dragged, topIndex + 1)) {
                _setTopHoverInsert(headerOwnerKey, topIndex + 1);
              } else {
                _clearHoverByOwner(headerOwnerKey);
              }
            } else {
              _scheduleMergeHover(groupItem.stableKey);
            }
          } else if (canMerge) {
            _scheduleMergeHover(groupItem.stableKey);
          }
        },
        onLeave: (_) {
          _clearHoverByOwner(headerOwnerKey);
          if (_pendingMergeKey == groupItem.stableKey ||
              _activeMergeTargetKey == groupItem.stableKey) {
            _cancelPendingMerge();
          }
        },
        onAcceptWithDetails: (details) {
          final dragged = details.data;
          final draggedCh = switch (dragged) {
            _DraggedSubChannel(:final channel) => channel,
            _DraggedTopItem(item: BiliFeedStandaloneItem(:final channel)) =>
              channel,
            _ => null,
          };
          final shouldJoin =
              _activeMergeTargetKey == groupItem.stableKey && draggedCh != null;
          final previewInsert = _hoverInsertIndex;
          _clearDragState();

          // 严格所见即所得：仅执行屏幕上实际高亮预示的加入或插入位置
          if (shouldJoin) {
            _moveChannelIntoGroupAt(
              channel: draggedCh,
              targetGroupId: group.id,
            );
            return;
          }
          if (previewInsert == null) return;

          switch (dragged) {
            case _DraggedTopItem(:final fromIndex):
              _reorderTopLevel(fromIndex, previewInsert);
            case _DraggedSubChannel(channel: final subCh):
              _moveChannelToTopLevelAt(
                channel: subCh,
                insertIndex: previewInsert,
              );
          }
        },
        builder: (context, candidateData, rejectedData) {
          return LongPressDraggable<_DragPayload>(
            data: dragData,
            delay: const Duration(milliseconds: 220),
            feedback: _buildDragFeedback(
              colorScheme: colorScheme,
              item: groupItem,
              width: cardWidth,
            ),
            onDragStarted: () {
              HapticFeedback.lightImpact();
              setState(() {
                _draggingKey = groupItem.stableKey;
                _draggingIsSubChannel = false;
              });
            },
            onDragUpdate: (d) => _lastDragGlobalPos = d.globalPosition,
            onDragEnd: (_) => _clearDragState(),
            onDraggableCanceled: (_, _) => _clearDragState(),
            child: headerContent,
          );
        },
      ),
    );

    return Card(
      key: ValueKey('group_card_${group.id}'),
      margin: const EdgeInsets.symmetric(horizontal: 16),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: isMergeHighlighted
            ? BorderSide(color: colorScheme.primary, width: 2)
            : isBatchAnySelected
            ? BorderSide(
                color: colorScheme.primary.withValues(alpha: 0.7),
                width: 1.2,
              )
            : BorderSide(
                color: colorScheme.outlineVariant.withValues(alpha: 0.45),
                width: 0.8,
              ),
      ),
      color: isMergeHighlighted
          ? colorScheme.primaryContainer.withValues(alpha: 0.35)
          : isBatchAnySelected
          ? colorScheme.primaryContainer.withValues(alpha: 0.14)
          : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_isBatchMode) headerContent else interactiveHeader,
          if (isExpanded) ...[
            Divider(
              height: 1,
              color: colorScheme.outlineVariant.withValues(alpha: 0.35),
            ),
            if (_isBatchMode)
              Container(
                color: colorScheme.surfaceContainerHighest.withValues(
                  alpha: 0.22,
                ),
                padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (int subIdx = 0; subIdx < members.length; subIdx++) ...[
                      if (subIdx > 0) const SizedBox(height: 6),
                      _buildSubChannelTile(
                        key: ValueKey('sub_ch_${members[subIdx].id}'),
                        colorScheme: colorScheme,
                        groupId: group.id,
                        channel: members[subIdx],
                        groupEnabled: group.enabled,
                        rules:
                            _channelRules[members[subIdx].id] ??
                            const <BiliFeedRule>[],
                        subIndex: subIdx,
                        cardWidth: (cardWidth - 16).clamp(180.0, 944.0),
                      ),
                    ],
                  ],
                ),
              )
            else
              Builder(
              builder: (bodyCtx) => DragTarget<_DragPayload>(
                // 仅在拖着另一个一级分组跨过展开区域时接管顶层排序，不干扰组内子频道拖拽
                onWillAcceptWithDetails: (details) {
                  final d = details.data;
                  return d is _DraggedTopItem &&
                      d.item is BiliFeedGroupItem &&
                      d.dragKey != groupItem.stableKey;
                },
                onMove: (details) {
                  final d = details.data;
                  if (d is! _DraggedTopItem ||
                      d.item is! BiliFeedGroupItem ||
                      d.dragKey == groupItem.stableKey) {
                    return;
                  }
                  final renderBox = bodyCtx.findRenderObject() as RenderBox?;
                  final pointerPos =
                      _lastDragGlobalPos ??
                      (details.offset + const Offset(0, 28));
                  if (renderBox != null &&
                      renderBox.hasSize &&
                      renderBox.size.height > 0) {
                    final localDy = renderBox.globalToLocal(pointerPos).dy;
                    final nextInsert =
                        localDy < renderBox.size.height * 0.5
                            ? topIndex
                            : topIndex + 1;
                    if (_isEffectiveTopInsert(details.data, nextInsert)) {
                      _setTopHoverInsert(bodyOwnerKey, nextInsert);
                    } else {
                      _clearHoverByOwner(bodyOwnerKey);
                    }
                  }
                },
                onLeave: (_) => _clearHoverByOwner(bodyOwnerKey),
                onAcceptWithDetails: (details) {
                  final dragged = details.data as _DraggedTopItem;
                  final previewInsert = _hoverInsertIndex;
                  _clearDragState();
                  if (previewInsert == null) return;
                  _reorderTopLevel(dragged.fromIndex, previewInsert);
                },
                builder: (context, _, _) => Container(
                  color: colorScheme.surfaceContainerHighest.withValues(
                    alpha: 0.22,
                  ),
                  padding: const EdgeInsets.fromLTRB(8, 4, 8, 6),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _buildSubDropGapSlot(
                        colorScheme: colorScheme,
                        groupId: group.id,
                        subInsertIndex: 0,
                      ),
                      for (int subIdx = 0; subIdx < members.length; subIdx++) ...[
                        _buildSubChannelTile(
                          key: ValueKey('sub_ch_${members[subIdx].id}'),
                          colorScheme: colorScheme,
                          groupId: group.id,
                          channel: members[subIdx],
                          groupEnabled: group.enabled,
                          rules:
                              _channelRules[members[subIdx].id] ??
                              const <BiliFeedRule>[],
                          subIndex: subIdx,
                          cardWidth: (cardWidth - 16).clamp(180.0, 944.0),
                        ),
                        _buildSubDropGapSlot(
                          colorScheme: colorScheme,
                          groupId: group.id,
                          subInsertIndex: subIdx + 1,
                        ),
                      ],
                    ],
                  ),
                ),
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
    required String groupId,
    required BiliFeedChannel channel,
    required bool groupEnabled,
    required List<BiliFeedRule> rules,
    required int subIndex,
    required double cardWidth,
  }) {
    final qualityEnabled = Pref.qualityBadgeEnabled;
    final enabledRules = rules.where((r) => r.enabled).toList();
    final effectiveEnabled = groupEnabled && channel.enabled;
    final subDragData = _DraggedSubChannel(
      channel: channel,
      fromGroupId: groupId,
      fromSubIndex: subIndex,
    );
    final isSelfDragging = _draggingKey == subDragData.dragKey;

    final tileOwnerKey = 'sub_tile_${groupId}_${channel.id}';

    Widget buildSubDragHandle() {
      return Draggable<_DragPayload>(
        data: subDragData,
        feedback: _buildSubDragFeedback(
          colorScheme: colorScheme,
          channel: channel,
          width: cardWidth,
        ),
        onDragStarted: () {
          HapticFeedback.lightImpact();
          setState(() {
            _draggingKey = subDragData.dragKey;
            _draggingIsSubChannel = true;
          });
        },
        onDragUpdate: (d) => _lastDragGlobalPos = d.globalPosition,
        onDragEnd: (_) => _clearDragState(),
        onDraggableCanceled: (_, _) => _clearDragState(),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
          child: Icon(
            Icons.drag_handle_rounded,
            size: 18,
            color: colorScheme.onSurfaceVariant,
          ),
        ),
      );
    }

    final isBatchSelected =
        _isBatchMode && _selectedBatchChannelIds.contains(channel.id);

    final tileCard = Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: isBatchSelected
          ? colorScheme.primaryContainer.withValues(alpha: 0.28)
          : colorScheme.surface.withValues(alpha: 0.92),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: isBatchSelected
            ? BorderSide(
                color: colorScheme.primary.withValues(alpha: 0.65),
                width: 1,
              )
            : BorderSide.none,
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: _isBatchMode
            ? () => _toggleBatchChannel(channel.id)
            : () => _openChannelRules(channel),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(6, 8, 2, 8),
          child: Row(
            children: [
              if (_isBatchMode)
                Checkbox(
                  value: isBatchSelected,
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  onChanged: (_) => _toggleBatchChannel(channel.id),
                )
              else
                buildSubDragHandle(),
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
                            decoration: channel.enabled
                                ? null
                                : TextDecoration.lineThrough,
                          ),
                        ),
                        if (channel.isUpSpaceChannel)
                          _buildMetaBadge(
                            colorScheme,
                            label: 'UP主',
                            highlight: channel.enabled,
                          ),
                        if (qualityEnabled && channel.curatedOnlyEnabled)
                          _buildMetaBadge(
                            colorScheme,
                            label: '仅精选',
                            highlight: channel.enabled,
                          ),
                        if (channel.hasCustomSortOrder)
                          _buildMetaBadge(
                            colorScheme,
                            label: channel.resolvedSortOrder.desc,
                            highlight: channel.enabled,
                          ),
                        if (channel.hasActiveSearchFilter)
                          for (final tag in channel.activeFilterTags)
                            _buildMetaBadge(
                              colorScheme,
                              label: tag,
                              highlight: channel.enabled,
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
              if (!_isBatchMode) ...[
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
              ] else
                const SizedBox(width: 8),
            ],
          ),
        ),
      ),
    );

    if (_isBatchMode) {
      return KeyedSubtree(key: key, child: tileCard);
    }

    return Builder(
      key: key,
      builder: (tileCtx) => DragTarget<_DragPayload>(
        onWillAcceptWithDetails: (details) {
          final data = details.data;
          switch (data) {
            case _DraggedSubChannel(channel: final draggedCh):
              return draggedCh.id != channel.id;
            case _DraggedTopItem(:final item):
              return item is BiliFeedStandaloneItem;
          }
        },
        onMove: (details) {
          final data = details.data;
          if (data is _DraggedSubChannel && data.channel.id == channel.id) {
            return;
          }
          if (data is _DraggedTopItem && data.item is! BiliFeedStandaloneItem) {
            return;
          }
          final renderBox = tileCtx.findRenderObject() as RenderBox?;
          final pointerPos =
              _lastDragGlobalPos ?? (details.offset + const Offset(0, 24));
          if (renderBox != null &&
              renderBox.hasSize &&
              renderBox.size.height > 0) {
            final localDy = renderBox.globalToLocal(pointerPos).dy;
            final targetSubInsert =
                localDy < renderBox.size.height * 0.5 ? subIndex : subIndex + 1;
            if (_isEffectiveSubInsert(details.data, groupId, targetSubInsert)) {
              _setSubHoverInsert(tileOwnerKey, groupId, targetSubInsert);
            } else {
              _clearHoverByOwner(tileOwnerKey);
            }
          }
        },
        onLeave: (_) => _clearHoverByOwner(tileOwnerKey),
        onAcceptWithDetails: (details) {
          final data = details.data;
          final previewSubInsert = _hoverSubGroupId == groupId
              ? _hoverSubInsertIndex
              : null;
          _clearDragState();
          // 严格所见即所得：仅按屏幕上实际亮起的子缝隙位置落位
          if (previewSubInsert == null) return;
          final BiliFeedChannel? draggedCh = switch (data) {
            _DraggedSubChannel(:final channel) => channel,
            _DraggedTopItem(item: BiliFeedStandaloneItem(:final channel)) =>
              channel,
            _ => null,
          };
          if (draggedCh == null) return;
          _moveChannelIntoGroupAt(
            channel: draggedCh,
            targetGroupId: groupId,
            insertSubIndex: previewSubInsert,
          );
        },
        builder: (context, _, _) => LongPressDraggable<_DragPayload>(
          data: subDragData,
          delay: const Duration(milliseconds: 220),
          feedback: _buildSubDragFeedback(
            colorScheme: colorScheme,
            channel: channel,
            width: cardWidth,
          ),
          onDragStarted: () {
            HapticFeedback.lightImpact();
            setState(() {
              _draggingKey = subDragData.dragKey;
              _draggingIsSubChannel = true;
            });
          },
          onDragUpdate: (d) => _lastDragGlobalPos = d.globalPosition,
          onDragEnd: (_) => _clearDragState(),
          onDraggableCanceled: (_, _) => _clearDragState(),
          child: AnimatedOpacity(
            duration: const Duration(milliseconds: 140),
            opacity: isSelfDragging ? 0.32 : 1.0,
            child: tileCard,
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

    final isBatchSelected =
        _isBatchMode && _selectedBatchChannelIds.contains(channel.id);

    return Card(
      key: ValueKey(channel.id),
      margin: const EdgeInsets.symmetric(horizontal: 16),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: isMergeHighlighted
            ? BorderSide(color: colorScheme.primary, width: 2)
            : isBatchSelected
            ? BorderSide(
                color: colorScheme.primary.withValues(alpha: 0.75),
                width: 1.2,
              )
            : BorderSide.none,
      ),
      color: isMergeHighlighted
          ? colorScheme.primaryContainer.withValues(alpha: 0.35)
          : isBatchSelected
          ? colorScheme.primaryContainer.withValues(alpha: 0.18)
          : null,
      child: InkWell(
        onTap: _isBatchMode
            ? () => _toggleBatchChannel(channel.id)
            : () => _openChannelRules(channel),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 10, 4, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  if (_isBatchMode)
                    Checkbox(
                      value: isBatchSelected,
                      visualDensity: VisualDensity.compact,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      onChanged: (_) => _toggleBatchChannel(channel.id),
                    )
                  else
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
                                decoration: channel.enabled
                                    ? null
                                    : TextDecoration.lineThrough,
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
                                highlight: channel.enabled,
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
                                highlight: channel.enabled,
                              ),
                            if (channel.hasCustomSortOrder)
                              _buildMetaBadge(
                                colorScheme,
                                label: channel.resolvedSortOrder.desc,
                                highlight: channel.enabled,
                              ),
                            if (channel.hasActiveSearchFilter)
                              for (final tag in channel.activeFilterTags)
                                _buildMetaBadge(
                                  colorScheme,
                                  label: tag,
                                  highlight: channel.enabled,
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
                  if (!_isBatchMode) ...[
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
                  ] else
                    const SizedBox(width: 10),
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
                          strikethrough: !rule.enabled,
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
      padding: const EdgeInsets.fromLTRB(7, 2, 7, 4),
      decoration: BoxDecoration(
        color: colorScheme.primary,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 10.5,
          height: 1.15,
          leadingDistribution: TextLeadingDistribution.even,
          fontWeight: FontWeight.w600,
          color: colorScheme.onPrimary,
        ),
        strutStyle: const StrutStyle(
          fontSize: 10.5,
          height: 1.15,
          leading: 0,
          forceStrutHeight: true,
          leadingDistribution: TextLeadingDistribution.even,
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
      padding: const EdgeInsets.fromLTRB(6, 1.5, 6, 3.5),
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
          height: 1.15,
          leadingDistribution: TextLeadingDistribution.even,
          color: highlight
              ? colorScheme.onSecondaryContainer
              : colorScheme.onSurfaceVariant,
        ),
        strutStyle: const StrutStyle(
          fontSize: 10.5,
          height: 1.15,
          leading: 0,
          forceStrutHeight: true,
          leadingDistribution: TextLeadingDistribution.even,
        ),
      ),
    );
  }

  Widget _buildRuleChip(
    ColorScheme colorScheme, {
    required String label,
    bool dimmed = false,
    bool strikethrough = false,
    bool selected = false,
  }) {
    final textColor = selected
        ? colorScheme.onPrimaryContainer
        : dimmed
        ? colorScheme.outline
        : colorScheme.onSurfaceVariant;
    return Container(
      constraints: const BoxConstraints(maxWidth: 160),
      padding: const EdgeInsets.fromLTRB(8, 2.5, 8, 4.5),
      decoration: BoxDecoration(
        color: selected
            ? colorScheme.primaryContainer
            : colorScheme.surfaceContainerHighest.withValues(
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
          height: 1.15,
          leadingDistribution: TextLeadingDistribution.even,
          color: textColor,
          decoration: strikethrough ? TextDecoration.lineThrough : null,
        ),
        strutStyle: const StrutStyle(
          fontSize: 11.5,
          height: 1.15,
          leading: 0,
          forceStrutHeight: true,
          leadingDistribution: TextLeadingDistribution.even,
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
