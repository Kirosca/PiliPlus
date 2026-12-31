import 'package:PiliPlus/bili_feed/core/bili_feed_request_scheduler.dart';
import 'package:PiliPlus/bili_feed/core/bili_route_history_observer.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_channel.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_preset_templates.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_rule.dart';
import 'package:PiliPlus/bili_feed/page/bili_feed_controller.dart';
import 'package:PiliPlus/bili_feed/page/bili_feed_setting_view.dart';
import 'package:PiliPlus/bili_feed/page/bili_feed_view.dart';
import 'package:PiliPlus/common/widgets/dialog/export_import.dart';
import 'package:PiliPlus/common/widgets/dialog/simple_dialog_option.dart';
import 'package:PiliPlus/common/widgets/scaffold/simple_scaffold.dart';
import 'package:PiliPlus/models/common/nav_bar_config.dart';
import 'package:PiliPlus/pages/home/controller.dart';
import 'package:PiliPlus/pages/main/controller.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:PiliPlus/utils/utils.dart';
import 'package:flutter/services.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

/// 选推频道管理页：支持新建、重命名、启停、拖拽排序、删除及进入各频道独立规则设置
class BiliFeedChannelsPage extends StatefulWidget {
  const BiliFeedChannelsPage({super.key});

  @override
  State<BiliFeedChannelsPage> createState() => _BiliFeedChannelsPageState();
}

class _BiliFeedChannelsPageState extends State<BiliFeedChannelsPage> {
  List<BiliFeedChannel> channels = [];
  final Map<String, List<BiliFeedRule>> _channelRules = {};
  final Set<String> _deletedChannelIds = {};
  bool _hasChanged = false;
  late bool _sidebarMode = Pref.curatedFeedSidebarMode;
  late bool _horizontalCard = Pref.curatedFeedHorizontalCard;

  void _setSidebarMode(bool value) {
    if (_sidebarMode == value) return;
    GStorage.setting.put(SettingBoxKey.curatedFeedSidebarMode, value);
    setState(() {
      _sidebarMode = value;
      _hasChanged = true;
    });
    _syncHomeTabs();
    SmartDialog.showToast(value ? '已切换为侧栏展示' : '已切换为顶部展示');
  }

  void _setHorizontalCard(bool value) {
    if (_horizontalCard == value) return;
    BiliFeedLayoutPrefs.setHorizontalCard(value);
    setState(() {
      _horizontalCard = value;
    });
    SmartDialog.showToast(value ? '已切换为横置卡片' : '已切换为双列卡片');
  }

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
    // 兜底同步一次首页 TabBar
    if (_hasChanged) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _syncHomeTabs();
      });
    }
    super.dispose();
  }

  /// 立即清理已删除/关闭频道的控制器并热更新首页 TabBar
  ///
  /// 若当前首页被子页面（如频道管理页）覆盖，`HomeController.reloadTabs()` 会挂起至退回根路由时再卸载对应 Tab，
  /// 因此此时仅取消调度器队列，禁止同步 `Get.delete` 正在被离屏 `BiliFeedPage` 持有的控制器（避免 `ScrollController` 提前 dispose 及开关切换后死锁），
  /// 交由退回首页后 `HomeController._applyReloadTabs()` 在帧末统一回收。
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
    for (final ch in channels) {
      if (!ch.enabled) {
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
    _refreshChannelRules();
    setState(() {});
  }

  Future<void> _saveChannels() async {
    _hasChanged = true;
    for (int i = 0; i < channels.length; i++) {
      channels[i].order = i;
    }
    await BiliFeedStorage.saveChannels(channels);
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
          // 同步可能被规则页修改的频道属性（如筛选语法开关）与规则列表
          channels = BiliFeedStorage.getChannels();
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
      order: channels.length,
    );
    final initialRules = template.buildRules(id);
    await BiliFeedStorage.saveRules(initialRules, channelId: id);
    channels.add(channel);
    _channelRules[id] = initialRules;
    await _saveChannels();
    if (mounted) {
      setState(() {});
    }
    SmartDialog.showToast('已添加频道「${template.name}」');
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
              if (addingIds.contains(tpl.id)) return;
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
                                    onPressed: isAdding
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
                                    onPressed: isAdding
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
                                    onPressed: isAdding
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
                  order: channels.length,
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
                await _saveChannels();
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
                await _saveChannels();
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

  void _deleteChannel(int index) {
    if (channels.length <= 1) {
      SmartDialog.showToast('至少保留一个选推频道（若不需要可在开关关闭）');
      return;
    }
    final target = channels[index];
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
                          await _saveChannels();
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
    // 全频道导入覆盖了同 id 频道的配置与规则：统一清理旧缓存、归零页码并通知存活控制器重载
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
        Utils.jsonEncoder.convert(BiliFeedStorage.exportAllChannelsData());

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

  Widget _buildLayoutStatusTag({
    required ColorScheme colorScheme,
    required IconData icon,
    required String label,
    bool flipIconX = false,
  }) {
    final iconWidget = Icon(
      icon,
      size: 13,
      color: colorScheme.onSecondaryContainer,
    );
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: colorScheme.secondaryContainer.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (flipIconX) Transform.flip(flipX: true, child: iconWidget) else iconWidget,
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w500,
              color: colorScheme.onSecondaryContainer,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = ColorScheme.of(context);
    final viewPadding = MediaQuery.viewPaddingOf(context);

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
          PopupMenuButton<String>(
            tooltip: '更多',
            icon: const Icon(Icons.more_vert_rounded),
            onSelected: (value) {
              switch (value) {
                case 'toggle_layout':
                  _setSidebarMode(!_sidebarMode);
                case 'toggle_card_layout':
                  _setHorizontalCard(!_horizontalCard);
                case 'import_export':
                  _showImportExport();
              }
            },
            itemBuilder: (_) => [
              PopupMenuItem<String>(
                value: 'toggle_layout',
                child: Row(
                  children: [
                    Transform.flip(
                      flipX: true,
                      child: Icon(
                        _sidebarMode
                            ? Icons.tab_outlined
                            : Icons.view_sidebar_outlined,
                        size: 18,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Text(_sidebarMode ? '切换为顶部展示' : '切换为侧栏展示'),
                  ],
                ),
              ),
              PopupMenuItem<String>(
                value: 'toggle_card_layout',
                child: Row(
                  children: [
                    Icon(
                      _horizontalCard
                          ? Icons.grid_view_outlined
                          : Icons.view_list_outlined,
                      size: 18,
                    ),
                    const SizedBox(width: 10),
                    Text(_horizontalCard ? '切换为双列卡片' : '切换为横置卡片'),
                  ],
                ),
              ),
              const PopupMenuItem<String>(
                value: 'import_export',
                child: Row(
                  children: [
                    Icon(Icons.import_export_outlined, size: 18),
                    const SizedBox(width: 10),
                    Text('导入/导出频道文件'),
                  ],
                ),
              ),
            ],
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
      body: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '1. 纯净无算法推荐\n'
                    '2. ${_sidebarMode ? '开启的频道会按顺序聚合在首页「选推」左侧分栏' : '开启的频道会按顺序显示在首页顶部'}，点击即可单独配置规则',
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.5,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        '当前样式',
                        style: TextStyle(
                          fontSize: 12,
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                      _buildLayoutStatusTag(
                        colorScheme: colorScheme,
                        icon: _sidebarMode
                            ? Icons.view_sidebar_outlined
                            : Icons.tab_outlined,
                        flipIconX: true,
                        label: _sidebarMode ? '侧栏展示' : '顶部展示',
                      ),
                      _buildLayoutStatusTag(
                        colorScheme: colorScheme,
                        icon: _horizontalCard
                            ? Icons.view_list_outlined
                            : Icons.grid_view_outlined,
                        label: _horizontalCard ? '横置卡片' : '双列卡片',
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          SliverReorderableList(
            itemCount: channels.length,
            onReorder: (oldIndex, newIndex) {
              if (oldIndex < newIndex) {
                newIndex -= 1;
              }
              final item = channels.removeAt(oldIndex);
              channels.insert(newIndex, item);
              _saveChannels();
              setState(() {});
            },
            itemBuilder: (context, index) {
              final channel = channels[index];
              final rules = _channelRules[channel.id] ?? const <BiliFeedRule>[];
              return _buildChannelCard(
                colorScheme: colorScheme,
                channel: channel,
                rules: rules,
                index: index,
              );
            },
          ),
          SliverToBoxAdapter(
            child: SizedBox(height: 80 + viewPadding.bottom),
          ),
        ],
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

  Widget _buildChannelCard({
    required ColorScheme colorScheme,
    required BiliFeedChannel channel,
    required List<BiliFeedRule> rules,
    required int index,
  }) {
    final qualityEnabled = Pref.qualityBadgeEnabled;
    final enabledRules = rules.where((r) => r.enabled).toList();
    final previewSource = enabledRules.isNotEmpty ? enabledRules : rules;
    final previewRules = previewSource.take(3).toList();
    final overflowCount = rules.length - previewRules.length;

    return Card(
      key: ValueKey(channel.id),
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _openChannelRules(channel),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 10, 4, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  ReorderableDragStartListener(
                    index: index,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 4,
                      ),
                      child: Icon(
                        Icons.drag_indicator_rounded,
                        size: 20,
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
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
                        _saveChannels();
                        setState(() {});
                      },
                    ),
                  ),
                  PopupMenuButton<String>(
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
                        case 'curated':
                          _toggleChannelCuratedOnly(channel);
                        case 'export':
                          _exportSingleChannel(channel);
                        case 'rename':
                          _renameChannel(channel);
                        case 'delete':
                          _deleteChannel(index);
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
                                channel.curatedOnlyEnabled
                                    ? '关闭「仅精选」'
                                    : '开启「仅精选」',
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

/// 限制频道名称输入不超过 3 个全角字符宽度（兼容中文输入法拼音组合）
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
