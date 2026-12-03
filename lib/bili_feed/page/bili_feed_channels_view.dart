import 'package:PiliPlus/bili_feed/core/bili_feed_share.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_channel.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_rule.dart';
import 'package:PiliPlus/bili_feed/page/bili_feed_controller.dart';
import 'package:PiliPlus/bili_feed/page/bili_feed_setting_view.dart';
import 'package:PiliPlus/common/widgets/dialog/export_import.dart';
import 'package:PiliPlus/common/widgets/scaffold/simple_scaffold.dart';
import 'package:PiliPlus/pages/home/controller.dart';
import 'package:PiliPlus/utils/utils.dart';
import 'package:flutter/services.dart' show Clipboard;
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
  final Set<String> _deletedChannelIds = {};
  bool _hasChanged = false;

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
  void _syncHomeTabs() {
    for (final id in _deletedChannelIds) {
      final tag = 'curated_$id';
      if (Get.isRegistered<BiliFeedController>(tag: tag)) {
        Get.delete<BiliFeedController>(tag: tag, force: true);
      }
    }
    _deletedChannelIds.clear();
    for (final ch in channels) {
      if (!ch.enabled) {
        final tag = 'curated_${ch.id}';
        if (Get.isRegistered<BiliFeedController>(tag: tag)) {
          Get.delete<BiliFeedController>(tag: tag, force: true);
        }
      }
    }
    if (Get.isRegistered<HomeController>()) {
      Get.find<HomeController>().reloadTabs();
    }
  }

  void _loadChannels() {
    channels = BiliFeedStorage.getChannels();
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
        ),
      ),
    )
        .then((_) {
      if (mounted) {
        setState(() {});
      }
    });
  }

  void _addChannel() {
    final nameController = TextEditingController();
    bool useDefaultTemplate = true;

    showDialog(
      context: context,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: const Text('新建选推频道'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: nameController,
                    autofocus: true,
                    maxLength: 12,
                    decoration: const InputDecoration(
                      labelText: '频道名称（显示在首页顶部 Tab）',
                      hintText: '例如：科技、摄影、学习',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 8),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: useDefaultTemplate,
                    title: const Text('使用默认推荐词条模板', style: TextStyle(fontSize: 14)),
                    subtitle: const Text('勾选后自动填入 @影视飓风 / TED / 斯坦福',
                        style: TextStyle(fontSize: 12)),
                    onChanged: (val) {
                      setDialogState(() {
                        useDefaultTemplate = val ?? true;
                      });
                    },
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogCtx).pop(),
                  child: const Text('取消'),
                ),
                FilledButton(
                  onPressed: () async {
                    final name = nameController.text.trim();
                    if (name.isEmpty) {
                      SmartDialog.showToast('请输入频道名称');
                      return;
                    }
                    final id = DateTime.now().millisecondsSinceEpoch.toString();
                    final channel = BiliFeedChannel(
                      id: id,
                      name: name,
                      enabled: true,
                      order: channels.length,
                    );
                    final initialRules = useDefaultTemplate
                        ? BiliFeedStorage.buildDefaultRulesForChannel(id)
                        : <BiliFeedRule>[];
                    await BiliFeedStorage.saveRules(initialRules, channelId: id);
                    channels.add(channel);
                    await _saveChannels();
                    if (!mounted) return;
                    Navigator.of(dialogCtx).pop();
                    setState(() {});
                    _openChannelRules(channel);
                  },
                  child: const Text('创建并配置规则'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _renameChannel(BiliFeedChannel channel) {
    final nameController = TextEditingController(text: channel.name);
    showDialog(
      context: context,
      builder: (dialogCtx) {
        return AlertDialog(
          title: const Text('修改频道名称'),
          content: TextField(
            controller: nameController,
            autofocus: true,
            maxLength: 12,
            decoration: const InputDecoration(
              labelText: '频道名称',
              border: OutlineInputBorder(),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogCtx).pop(),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () async {
                final newName = nameController.text.trim();
                if (newName.isEmpty) {
                  SmartDialog.showToast('频道名称不能为空');
                  return;
                }
                channel.name = newName;
                await _saveChannels();
                if (!mounted) return;
                Navigator.of(dialogCtx).pop();
                setState(() {});
              },
              child: const Text('保存'),
            ),
          ],
        );
      },
    );
  }

  void _deleteChannel(int index) {
    if (channels.length <= 1) {
      SmartDialog.showToast('至少保留一个选推频道（若不需要可在开关关闭）');
      return;
    }
    final target = channels[index];
    showDialog(
      context: context,
      builder: (dialogCtx) {
        final colorScheme = Theme.of(dialogCtx).colorScheme;
        return AlertDialog(
          title: const Text('删除选推频道'),
          content: Text('确定要删除「${target.name}」吗？该频道下的全部规则与缓存将被清空。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogCtx).pop(),
              child: const Text('取消'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: colorScheme.error,
                foregroundColor: colorScheme.onError,
              ),
              onPressed: () async {
                Navigator.of(dialogCtx).pop();
                channels.removeAt(index);
                _deletedChannelIds.add(target.id);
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
  }

  void _copyChannelShareCode(BiliFeedChannel channel) {
    final channelRules = BiliFeedStorage.getRules(channelId: channel.id);
    if (channelRules.isEmpty) {
      SmartDialog.showToast('「${channel.name}」暂无规则可分享');
      return;
    }
    final code = BiliFeedShareCodec.encodeChannel(
      channelName: channel.name,
      rules: channelRules,
    );
    Utils.copyText(code);
    SmartDialog.showToast('已复制「${channel.name}」的分享码');
  }

  void _showShareCodeDialog() {
    final inputController = TextEditingController();
    List<SharedFeedChannelData>? parsedChannels;
    String? parseError;
    Set<int> selectedIndices = {};

    void parseInput(String text, void Function(VoidCallback) setDialogState) {
      final trimmed = text.trim();
      if (trimmed.isEmpty) {
        setDialogState(() {
          parsedChannels = null;
          parseError = null;
          selectedIndices = {};
        });
        return;
      }
      try {
        final decoded = BiliFeedShareCodec.decodeAny(trimmed);
        setDialogState(() {
          parsedChannels = decoded;
          parseError = null;
          selectedIndices =
              Set<int>.from(List.generate(decoded.length, (i) => i));
        });
      } catch (e) {
        setDialogState(() {
          parsedChannels = null;
          parseError = e.toString();
          selectedIndices = {};
        });
      }
    }

    showDialog(
      context: context,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            final canImport =
                parsedChannels != null && selectedIndices.isNotEmpty;
            return AlertDialog(
              title: const Text('社区分享码'),
              content: SizedBox(
                width: double.maxFinite,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      OutlinedButton.icon(
                        onPressed: () {
                          final code =
                              BiliFeedShareCodec.encodeChannels(channels);
                          Utils.copyText(code);
                          SmartDialog.showToast(
                              '已复制全部 ${channels.length} 个频道的分享码');
                        },
                        icon: const Icon(Icons.copy_all_outlined, size: 18),
                        label: const Text('复制全部频道分享码'),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: inputController,
                        minLines: 2,
                        maxLines: 4,
                        onChanged: (v) => parseInput(v, setDialogState),
                        decoration: InputDecoration(
                          labelText: '粘贴分享码（可含标题摘要）或 JSON',
                          hintText: '将社区分享文本粘贴到此处，下方可勾选要导入的栏目',
                          border: const OutlineInputBorder(),
                          suffixIcon: IconButton(
                            tooltip: '从剪贴板粘贴',
                            icon: const Icon(Icons.content_paste_rounded,
                                size: 20),
                            onPressed: () async {
                              final data =
                                  await Clipboard.getData('text/plain');
                              if (data?.text != null &&
                                  data!.text!.isNotEmpty) {
                                inputController.text = data.text!.trim();
                                parseInput(
                                    inputController.text, setDialogState);
                              } else {
                                SmartDialog.showToast('剪贴板为空');
                              }
                            },
                          ),
                        ),
                      ),
                      BiliFeedSharePreview(
                        channels: parsedChannels,
                        errorText: parseError,
                        flatRules: false,
                        selectedIndices: selectedIndices,
                        onToggle: (idx, checked) {
                          setDialogState(() {
                            if (checked) {
                              selectedIndices.add(idx);
                            } else {
                              selectedIndices.remove(idx);
                            }
                          });
                        },
                        onToggleAll: () {
                          if (parsedChannels == null) return;
                          setDialogState(() {
                            if (selectedIndices.length ==
                                parsedChannels!.length) {
                              selectedIndices.clear();
                            } else {
                              selectedIndices = Set<int>.from(List.generate(
                                  parsedChannels!.length, (i) => i));
                            }
                          });
                        },
                      ),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogCtx).pop(),
                  child: const Text('取消'),
                ),
                FilledButton(
                  onPressed: canImport
                      ? () async {
                          final sortedIdx = selectedIndices.toList()..sort();
                          final now = DateTime.now().millisecondsSinceEpoch;
                          int count = 0;
                          for (final idx in sortedIdx) {
                            final item = parsedChannels![idx];
                            final id = '${now}_$idx';
                            await BiliFeedStorage.saveRules(
                              item.rules,
                              channelId: id,
                            );
                            channels.add(
                              BiliFeedChannel(
                                id: id,
                                name: item.name,
                                enabled: true,
                                order: channels.length,
                              ),
                            );
                            count++;
                          }
                          await _saveChannels();
                          if (!mounted) return;
                          Navigator.of(dialogCtx).pop();
                          setState(() {});
                          SmartDialog.showToast('已导入 $count 个选推频道');
                        }
                      : null,
                  child: Text('导入所选 (${selectedIndices.length})'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _showImportExport() {
    showImportExportDialog<dynamic>(
      context,
      title: '全部选推频道',
      enableInput: false,
      localFileName: () => 'curated_feed_channels',
      onExport: () =>
          Utils.jsonEncoder.convert(BiliFeedStorage.exportAllChannelsData()),
      onImport: (dynamic json) async {
        final imported = await BiliFeedStorage.importAllChannelsData(json);
        for (final ch in channels) {
          if (!imported.any((n) => n.id == ch.id)) {
            _deletedChannelIds.add(ch.id);
          }
        }
        channels = imported;
        _hasChanged = true;
        _syncHomeTabs();
        if (mounted) {
          setState(() {});
        }
      },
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
            icon: const Icon(Icons.share_outlined),
            tooltip: '社区分享码',
            onPressed: _showShareCodeDialog,
          ),
          IconButton(
            icon: const Icon(Icons.import_export_outlined),
            tooltip: '导入/导出全部频道文件',
            onPressed: _showImportExport,
          ),
          const SizedBox(width: 8),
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
              child: Text(
                '启用的频道将按顺序显示在首页顶部 Tab 栏，点击频道可独立配置筛选规则。',
                style: TextStyle(
                  fontSize: 12.5,
                  color: colorScheme.onSurfaceVariant,
                ),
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
              final ruleCount =
                  BiliFeedStorage.getRules(channelId: channel.id).length;
              return Card(
                key: ValueKey(channel.id),
                margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                child: ListTile(
                  leading: ReorderableDragStartListener(
                    index: index,
                    child: const Icon(Icons.drag_indicator_rounded),
                  ),
                  title: Text(
                    channel.name,
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: channel.enabled ? null : colorScheme.outline,
                    ),
                  ),
                  subtitle: Text(
                    '$ruleCount 条规则 • 点击配置',
                    style: TextStyle(
                      fontSize: 12,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                  onTap: () => _openChannelRules(channel),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        icon: const Icon(Icons.share_outlined, size: 20),
                        tooltip: '复制分享码',
                        onPressed: () => _copyChannelShareCode(channel),
                      ),
                      IconButton(
                        icon: const Icon(Icons.edit_outlined, size: 20),
                        tooltip: '重命名',
                        onPressed: () => _renameChannel(channel),
                      ),
                      Switch(
                        value: channel.enabled,
                        onChanged: (val) {
                          channel.enabled = val;
                          _saveChannels();
                          setState(() {});
                        },
                      ),
                      IconButton(
                        icon: const Icon(Icons.delete_outline, size: 20),
                        color: colorScheme.error,
                        tooltip: '删除频道',
                        onPressed: () => _deleteChannel(index),
                      ),
                    ],
                  ),
                ),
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
}

typedef CuratedFeedChannelsPage = BiliFeedChannelsPage;
