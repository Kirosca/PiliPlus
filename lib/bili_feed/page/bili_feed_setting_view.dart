import 'package:PiliPlus/bili_feed/core/bili_feed_share.dart';
import 'package:PiliPlus/bili_feed/core/bili_filter_engine.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_rule.dart';
import 'package:PiliPlus/bili_feed/page/bili_feed_controller.dart';
import 'package:PiliPlus/common/widgets/dialog/export_import.dart';
import 'package:PiliPlus/common/widgets/scaffold/simple_scaffold.dart';
import 'package:PiliPlus/utils/utils.dart';
import 'package:flutter/services.dart' show Clipboard, FilteringTextInputFormatter;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

/// 选推规则管理设置页（按 [channelId] 隔离，支持单个频道独立配置规则）
/// 支持规则增删改、开关启停、拖拽排序、语法实时解析预览及 JSON 导入导出。
class BiliFeedSettingPage extends StatefulWidget {
  final String channelId;
  final String channelName;

  const BiliFeedSettingPage({
    super.key,
    this.channelId = BiliFeedStorage.defaultChannelId,
    this.channelName = '选推',
  });

  @override
  State<BiliFeedSettingPage> createState() => _BiliFeedSettingPageState();
}

class _BiliFeedSettingPageState extends State<BiliFeedSettingPage> {
  /// 实时解析输入框中的布尔筛选语法，渲染为可读的维度说明卡片（输入为空时展示语法帮助）
  Widget _buildRuleExplanation(String text, ColorScheme colorScheme) {
    final query = BiliFilterEngine.parseSearchQuery(text);
    if (!query.hasRules && text.trim().isEmpty) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '支持高级筛选语法：',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 4),
            Text.rich(
              TextSpan(
                style: const TextStyle(
                  fontSize: 11,
                  height: 1.5,
                ),
                children: [
                  const TextSpan(text: '• '),
                  TextSpan(
                    text: '逻辑条件',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const TextSpan(text: '：空格 (且)、| (或)\n• '),
                  TextSpan(
                    text: '包含筛选',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const TextSpan(text: '：关键词 (标题)、@UP主、#标签\n• '),
                  TextSpan(
                    text: '排除条件',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const TextSpan(text: '：加负号 -，如：-标题、-#标签、-@UP主\n• '),
                  TextSpan(
                    text: '精确匹配',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const TextSpan(text: '：加双引号精确匹配，如： "短语"、@"UP主"、#"标签" (排除同样支持，如 -@"UP主")'),
                ],
              ),
            ),
          ],
        ),
      );
    }

    InlineSpan? buildDimensionSpan(
      String label,
      FilterTarget target,
    ) {
      final branchParts = <String>[];
      for (final branch in query.branches) {
        final tokens = branch.where((t) => t.target == target).toList();
        if (tokens.isEmpty) continue;
        final tokenStrings = tokens.map((t) {
          return t.isExact ? '精确「${t.val}」' : '包含「${t.val}」';
        }).toList();
        if (tokenStrings.length == 1) {
          branchParts.add(tokenStrings.first);
        } else {
          branchParts.add('(${tokenStrings.join(' 且 ')})');
        }
      }
      final posText = branchParts.join(' 或 ');

      final exclTokens = query.exclusions.where((t) => t.target == target).toList();
      final negText = exclTokens.map((t) {
        return t.isExact ? '排除精确「${t.val}」' : '排除「${t.val}」';
      }).join('、');

      if (posText.isEmpty && negText.isEmpty) {
        return null;
      }

      final spans = <InlineSpan>[
        const TextSpan(text: '• '),
        TextSpan(
          text: label,
          style: TextStyle(
            fontWeight: FontWeight.bold,
            color: colorScheme.onSurfaceVariant,
          ),
        ),
        const TextSpan(text: '：'),
      ];

      if (posText.isNotEmpty) {
        spans.add(TextSpan(
          text: posText,
          style: TextStyle(color: colorScheme.onSurface),
        ));
      }

      if (negText.isNotEmpty) {
        if (posText.isNotEmpty) {
          spans.add(TextSpan(
            text: '；且 ',
            style: TextStyle(
              fontWeight: FontWeight.bold,
              color: colorScheme.error,
            ),
          ));
        }
        spans.add(TextSpan(
          text: negText,
          style: TextStyle(color: colorScheme.error),
        ));
      }

      return TextSpan(
        style: TextStyle(fontSize: 12, height: 1.45, color: colorScheme.onSurface),
        children: spans,
      );
    }

    final lineWidgets = <Widget>[];
    const dims = [
      ('标题', FilterTarget.title),
      ('标签', FilterTarget.tag),
      ('UP主', FilterTarget.author),
    ];

    if (query.branches.length > 1) {
      // 多分支模式：按分支展示，分支内部嵌套 标题 / 标签 / UP主 各维度
      for (int i = 0; i < query.branches.length; i++) {
        final branch = query.branches[i];
        lineWidgets.add(
          Padding(
            padding: EdgeInsets.only(top: i == 0 ? 2 : 4),
            child: Text.rich(
              TextSpan(
                style: TextStyle(fontSize: 12, height: 1.45, color: colorScheme.onSurface),
                children: [
                  const TextSpan(text: '• '),
                  TextSpan(
                    text: i == 0 ? '条件' : '或',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      color: i == 0 ? colorScheme.onSurfaceVariant : colorScheme.tertiary,
                    ),
                  ),
                  const TextSpan(text: '：'),
                ],
              ),
            ),
          ),
        );

        for (final (dimLabel, dimTarget) in dims) {
          final tokens = branch.where((t) => t.target == dimTarget).toList();
          if (tokens.isEmpty) continue;
          final condText = tokens
              .map((t) => t.isExact ? '精确「${t.val}」' : '包含「${t.val}」')
              .join(' 且 ');
          lineWidgets.add(
            Padding(
              padding: const EdgeInsets.only(left: 14, top: 1),
              child: Text.rich(
                TextSpan(
                  style: TextStyle(fontSize: 11.5, height: 1.4, color: colorScheme.onSurface),
                  children: [
                    TextSpan(
                      text: '- $dimLabel：',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                    TextSpan(text: condText),
                  ],
                ),
              ),
            ),
          );
        }
      }

      if (query.exclusions.isNotEmpty) {
        lineWidgets.add(
          Padding(
            padding: const EdgeInsets.only(top: 5),
            child: Text.rich(
              TextSpan(
                style: TextStyle(fontSize: 12, height: 1.45, color: colorScheme.error),
                children: [
                  const TextSpan(text: '• '),
                  TextSpan(
                    text: '全局排除',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      color: colorScheme.error,
                    ),
                  ),
                  const TextSpan(text: '：'),
                ],
              ),
            ),
          ),
        );

        for (final (dimLabel, dimTarget) in dims) {
          final tokens = query.exclusions.where((t) => t.target == dimTarget).toList();
          if (tokens.isEmpty) continue;
          final exclText = tokens
              .map((t) => t.isExact ? '排除精确「${t.val}」' : '排除「${t.val}」')
              .join('、');
          lineWidgets.add(
            Padding(
              padding: const EdgeInsets.only(left: 14, top: 1),
              child: Text.rich(
                TextSpan(
                  style: TextStyle(fontSize: 11.5, height: 1.4, color: colorScheme.error),
                  children: [
                    TextSpan(
                      text: '- $dimLabel：',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        color: colorScheme.error,
                      ),
                    ),
                    TextSpan(text: exclText),
                  ],
                ),
              ),
            ),
          );
        }
      }
    } else {
      // 单分支或纯排除模式：按三大维度纵向归类
      final titleSpan = buildDimensionSpan('标题', FilterTarget.title);
      if (titleSpan != null) {
        lineWidgets.add(Padding(padding: const EdgeInsets.only(top: 2), child: Text.rich(titleSpan)));
      }
      final tagSpan = buildDimensionSpan('标签', FilterTarget.tag);
      if (tagSpan != null) {
        lineWidgets.add(Padding(padding: const EdgeInsets.only(top: 2), child: Text.rich(tagSpan)));
      }
      final authorSpan = buildDimensionSpan('UP主', FilterTarget.author);
      if (authorSpan != null) {
        lineWidgets.add(Padding(padding: const EdgeInsets.only(top: 2), child: Text.rich(authorSpan)));
      }
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '规则解析：',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.bold,
              color: colorScheme.primary,
            ),
          ),
          const SizedBox(height: 4),
          if (lineWidgets.isNotEmpty)
            ...lineWidgets
          else if (text.trim().isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                '• 规则：任意内容',
                style: TextStyle(fontSize: 12, color: colorScheme.onSurface),
              ),
            ),
        ],
      ),
    );
  }

  List<BiliFeedRule> rules = [];
  bool _hasChanged = false;
  bool _needFullReload = false;

  @override
  void initState() {
    super.initState();
    _loadRules();
  }

  String get _controllerTag => 'curated_${widget.channelId}';

  @override
  void dispose() {
    SmartDialog.dismiss(tag: 'feed_rule_reset_undo');
    // 退出设置页时若规则有改动，在帧结束后通知对应频道控制器：
    // 单条规则增删改/开关走增量同步（只影响该规则），重置/导入走全量重载
    if (_hasChanged) {
      if (_needFullReload) {
        BiliFeedStorage.clearLastFeedItems(channelId: widget.channelId);
      }
      final fullReload = _needFullReload;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (Get.isRegistered<BiliFeedController>(tag: _controllerTag)) {
          Get.find<BiliFeedController>(tag: _controllerTag)
              .onRulesChanged(fullReload: fullReload);
        }
      });
    }
    super.dispose();
  }

  /// 从本地存储读取规则列表并刷新界面
  void _loadRules() {
    rules = BiliFeedStorage.getRules(channelId: widget.channelId);
    setState(() {});
  }

  /// 重新计算排序序号并持久化保存规则列表
  Future<void> _saveRules() async {
    _hasChanged = true;
    for (int i = 0; i < rules.length; i++) {
      rules[i].order = i;
    }
    await BiliFeedStorage.saveRules(rules, channelId: widget.channelId);
    if (Get.isRegistered<BiliFeedController>(tag: _controllerTag)) {
      Get.find<BiliFeedController>(tag: _controllerTag).markNeedReload();
    }
  }

  /// 弹出添加或编辑规则对话框（内含实时语法解析预览）
  void _addOrEditRule([BiliFeedRule? existingRule]) {
    final textController =
        TextEditingController(text: existingRule?.keyword ?? '');
    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: Text(existingRule == null ? '添加选推规则' : '编辑选推规则'),
          content: SizedBox(
            width: double.maxFinite,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextField(
                    controller: textController,
                    autofocus: true,
                    minLines: 3,
                    maxLines: 5,
                    textInputAction: TextInputAction.done,
                    inputFormatters: [
                      FilteringTextInputFormatter.deny(RegExp(r'[\r\n]')),
                    ],
                    decoration: const InputDecoration(
                      border: OutlineInputBorder(),
                      contentPadding: EdgeInsets.all(12),
                    ),
                  ),
                  const SizedBox(height: 12),
                  ValueListenableBuilder<TextEditingValue>(
                    valueListenable: textController,
                    builder: (context, value, child) {
                      return _buildRuleExplanation(value.text, Theme.of(context).colorScheme);
                    },
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () {
                final text =
                    textController.text.replaceAll(RegExp(r'[\r\n]+'), ' ').trim();
                if (text.isEmpty) {
                  SmartDialog.showToast('规则关键词不能为空');
                  return;
                }
                Navigator.of(context).pop();
                if (existingRule != null) {
                  if (existingRule.keyword != text) {
                    existingRule.keyword = text;
                    existingRule.currentPage = 1;
                  }
                } else {
                  rules.add(
                    BiliFeedRule(
                      id: DateTime.now().millisecondsSinceEpoch.toString(),
                      keyword: text,
                      enabled: true,
                      order: rules.length,
                    ),
                  );
                }
                _saveRules();
                setState(() {});
              },
              child: const Text('确定'),
            ),
          ],
        );
      },
    );
  }

  /// 删除指定索引的规则并立即持久化
  void _deleteRule(int index) {
    rules.removeAt(index);
    _saveRules();
    setState(() {});
    SmartDialog.showToast('已删除');
  }

  /// 弹出二次确认对话框，防止误触清空自定义规则
  void _resetDefaults() {
    showDialog(
      context: context,
      builder: (dialogCtx) {
        final colorScheme = Theme.of(dialogCtx).colorScheme;
        return AlertDialog(
          title: const Text('重置为默认规则'),
          content: Text(
            '确定要清空当前的 ${rules.length} 条选推规则并恢复出厂默认规则吗？\n\n'
            '（重置后 5 秒内支持一键撤回）',
          ),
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
              onPressed: () {
                Navigator.of(dialogCtx).pop();
                _executeResetWithUndo();
              },
              child: const Text('确定重置'),
            ),
          ],
        );
      },
    );
  }

  /// 执行重置为默认规则，并保留原规则快照以支持 5 秒内撤回
  void _executeResetWithUndo() {
    // 深拷贝当前规则列表作为撤回备份
    final backupRules = rules
        .map((r) => BiliFeedRule(
              id: r.id,
              keyword: r.keyword,
              enabled: r.enabled,
              order: r.order,
              currentPage: r.currentPage,
            ))
        .toList();

    // 生成默认规则并持久化
    _needFullReload = true;
    rules = BiliFeedStorage.buildDefaultRulesForChannel(widget.channelId);
    _saveRules();
    setState(() {});

    _showUndoToast(backupRules);
  }

  /// 在底部弹出带「撤回」按钮的 5 秒悬浮提示条
  void _showUndoToast(List<BiliFeedRule> backupRules) {
    SmartDialog.dismiss(tag: 'feed_rule_reset_undo');
    final theme = Theme.of(context);
    final viewPadding = MediaQuery.viewPaddingOf(context);

    SmartDialog.show(
      tag: 'feed_rule_reset_undo',
      alignment: Alignment.bottomCenter,
      usePenetrate: true,
      clickMaskDismiss: false,
      displayTime: const Duration(seconds: 5),
      builder: (dialogContext) {
        return SafeArea(
          child: Padding(
            padding: EdgeInsets.only(
              bottom: viewPadding.bottom + 65,
              left: 16,
              right: 16,
            ),
            child: Material(
              elevation: 6,
              color: theme.colorScheme.inverseSurface,
              borderRadius: BorderRadius.circular(12),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 10,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.restore,
                      color: theme.colorScheme.onInverseSurface,
                      size: 20,
                    ),
                    const SizedBox(width: 10),
                    Text(
                      '已重置为默认规则',
                      style: TextStyle(
                        color: theme.colorScheme.onInverseSurface,
                        fontSize: 14,
                      ),
                    ),
                    const SizedBox(width: 16),
                    TextButton(
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        foregroundColor: theme.colorScheme.inversePrimary,
                      ),
                      onPressed: () {
                        SmartDialog.dismiss(tag: 'feed_rule_reset_undo');
                        _needFullReload = true;
                        rules = backupRules;
                        _saveRules();
                        setState(() {});
                        SmartDialog.showToast('已撤回，已恢复原规则');
                      },
                      child: const Text(
                        '撤回',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  void _showShareCodeDialog() {
    final inputController = TextEditingController();
    List<SharedFeedChannelData>? parsedChannels;
    List<BiliFeedRule> flatParsedRules = [];
    String? parseError;
    Set<int> selectedIndices = {};

    void parseInput(String text, void Function(VoidCallback) setDialogState) {
      final trimmed = text.trim();
      if (trimmed.isEmpty) {
        setDialogState(() {
          parsedChannels = null;
          flatParsedRules = [];
          parseError = null;
          selectedIndices = {};
        });
        return;
      }
      try {
        final decoded = BiliFeedShareCodec.decodeAny(trimmed);
        final allRules = decoded.expand((c) => c.rules).toList();
        setDialogState(() {
          parsedChannels = decoded;
          flatParsedRules = allRules;
          parseError = null;
          selectedIndices =
              Set<int>.from(List.generate(allRules.length, (i) => i));
        });
      } catch (e) {
        setDialogState(() {
          parsedChannels = null;
          flatParsedRules = [];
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
                flatParsedRules.isNotEmpty && selectedIndices.isNotEmpty;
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
                          if (rules.isEmpty) {
                            SmartDialog.showToast('当前频道暂无规则可分享');
                            return;
                          }
                          final code = BiliFeedShareCodec.encodeChannel(
                            channelName: widget.channelName,
                            rules: rules,
                          );
                          Utils.copyText(code);
                          SmartDialog.showToast(
                              '已复制「${widget.channelName}」的分享码');
                        },
                        icon: const Icon(Icons.copy_rounded, size: 18),
                        label: const Text('复制当前频道分享码'),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: inputController,
                        minLines: 2,
                        maxLines: 4,
                        onChanged: (v) => parseInput(v, setDialogState),
                        decoration: InputDecoration(
                          labelText: '粘贴分享码（可含标题摘要）或 JSON',
                          hintText: '将社区分享文本粘贴到此处，下方可勾选要导入的规则',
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
                        flatRules: true,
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
                          setDialogState(() {
                            if (selectedIndices.length ==
                                flatParsedRules.length) {
                              selectedIndices.clear();
                            } else {
                              selectedIndices = Set<int>.from(List.generate(
                                  flatParsedRules.length, (i) => i));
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
                TextButton(
                  onPressed: canImport
                      ? () async {
                          final sortedIdx = selectedIndices.toList()..sort();
                          final existingKws =
                              rules.map((r) => r.keyword).toSet();
                          int added = 0;
                          for (final idx in sortedIdx) {
                            final r = flatParsedRules[idx];
                            if (!existingKws.contains(r.keyword)) {
                              r.order = rules.length;
                              rules.add(r);
                              existingKws.add(r.keyword);
                              added++;
                            }
                          }
                          await _saveRules();
                          if (!mounted) return;
                          Navigator.of(dialogCtx).pop();
                          setState(() {});
                          SmartDialog.showToast('已追加 $added 条新规则');
                        }
                      : null,
                  child: Text('追加所选 (${selectedIndices.length})'),
                ),
                FilledButton(
                  onPressed: canImport
                      ? () async {
                          final sortedIdx = selectedIndices.toList()..sort();
                          final picked = <BiliFeedRule>[];
                          for (int i = 0; i < sortedIdx.length; i++) {
                            final r = flatParsedRules[sortedIdx[i]];
                            r.order = i;
                            picked.add(r);
                          }
                          _needFullReload = true;
                          rules = picked;
                          await _saveRules();
                          if (!mounted) return;
                          Navigator.of(dialogCtx).pop();
                          setState(() {});
                          SmartDialog.showToast('已覆盖导入 ${rules.length} 条规则');
                        }
                      : null,
                  child: Text('覆盖所选 (${selectedIndices.length})'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  /// 打开规则 JSON 导入/导出弹窗（支持纯数组、`curatedFeedRules` 或 `rules` 包装对象）
  void _showImportExport() {
    showImportExportDialog<dynamic>(
      context,
      title: '选推规则',
      enableInput: false,
      localFileName: () => 'curated_feed_rules',
      onExport: () => Utils.jsonEncoder.convert(
        rules.map((r) => r.toJson()).toList(),
      ),
      onImport: (dynamic json) async {
        final List list;
        if (json is List) {
          list = json;
        } else if (json is Map && json['curatedFeedRules'] is List) {
          list = json['curatedFeedRules'] as List;
        } else if (json is Map && json['rules'] is List) {
          list = json['rules'] as List;
        } else {
          throw '数据格式错误，须为规则数组';
        }
        final newRules = <BiliFeedRule>[];
        for (int i = 0; i < list.length; i++) {
          final item = list[i];
          if (item is Map) {
            final rule = BiliFeedRule.fromJson(Map<String, dynamic>.from(item));
            rule.order = i;
            newRules.add(rule);
          } else if (item is String && item.trim().isNotEmpty) {
            newRules.add(BiliFeedRule(
              id: '${DateTime.now().microsecondsSinceEpoch}_$i',
              keyword: item.trim(),
              order: i,
            ));
          }
        }
        if (newRules.isEmpty) {
          throw '未找到有效的选推规则';
        }
        _needFullReload = true;
        rules = newRules;
        await _saveRules();
        setState(() {});
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final viewPadding = MediaQuery.viewPaddingOf(context);

    return SimpleScaffold(
      appBar: AppBar(
        title: Text('${widget.channelName} - 规则管理'),
        actions: [
          IconButton(
            icon: const Icon(Icons.share_outlined),
            tooltip: '社区分享码',
            onPressed: _showShareCodeDialog,
          ),
          IconButton(
            icon: const Icon(Icons.import_export_outlined),
            tooltip: '导入/导出规则文件',
            onPressed: _showImportExport,
          ),
          TextButton(
            onPressed: _resetDefaults,
            child: const Text('重置默认'),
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
          onPressed: () => _addOrEditRule(),
          icon: const Icon(Icons.add),
          label: const Text('添加规则'),
        ),
      ),
      body: CustomScrollView(
        slivers: [
          // 可拖拽排序的规则列表，支持长按/拖动手柄调整优先级顺序
          SliverReorderableList(
            itemCount: rules.length,
            onReorder: (oldIndex, newIndex) {
              // Flutter ReorderableList 向下拖拽时 newIndex 包含原占位，需减 1 修正
              if (oldIndex < newIndex) {
                newIndex -= 1;
              }
              final item = rules.removeAt(oldIndex);
              rules.insert(newIndex, item);
              _saveRules();
              setState(() {});
            },
            itemBuilder: (context, index) {
              final rule = rules[index];
              return Card(
                key: ValueKey(rule.id),
                margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                child: ListTile(
                  leading: ReorderableDragStartListener(
                    index: index,
                    child: const Icon(Icons.drag_indicator_rounded),
                  ),
                  title: Text(
                    rule.keyword,
                    style: TextStyle(
                      fontWeight: FontWeight.w500,
                      decoration: rule.enabled ? null : TextDecoration.lineThrough,
                      color: rule.enabled ? null : colorScheme.outline,
                    ),
                  ),
                  onTap: () => _addOrEditRule(rule),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Switch(
                        value: rule.enabled,
                        onChanged: (val) {
                          rule.enabled = val;
                          if (val) {
                            // 重新打开规则时从第 1 页重新抓取
                            rule.currentPage = 1;
                          }
                          _saveRules();
                          setState(() {});
                        },
                      ),
                      IconButton(
                        icon: const Icon(Icons.delete_outline, size: 20),
                        color: colorScheme.error,
                        onPressed: () => _deleteRule(index),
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

// 别名保证向后兼容
typedef CuratedFeedSettingPage = BiliFeedSettingPage;
