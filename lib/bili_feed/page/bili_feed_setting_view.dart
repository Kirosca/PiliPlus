import 'dart:async';
import 'dart:math' as math;

import 'package:PiliPlus/bili_feed/core/bili_feed_request_scheduler.dart';
import 'package:PiliPlus/bili_feed/core/bili_filter_engine.dart';
import 'package:PiliPlus/bili_feed/core/bili_route_history_observer.dart';
import 'package:PiliPlus/bili_feed/core/bili_up_space_service.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_channel.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_rule.dart';
import 'package:PiliPlus/bili_feed/page/bili_feed_channels_view.dart';
import 'package:PiliPlus/bili_feed/page/bili_feed_controller.dart';
import 'package:PiliPlus/common/widgets/dialog/export_import.dart';
import 'package:PiliPlus/common/widgets/image/network_img_layer.dart';
import 'package:PiliPlus/common/widgets/modal_bottom_sheet_layout.dart';
import 'package:PiliPlus/common/widgets/scaffold/simple_scaffold.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/models/common/image_type.dart';
import 'package:PiliPlus/models/common/search/video_search_type.dart';
import 'package:PiliPlus/pages/home/controller.dart';
import 'package:PiliPlus/pages/search_panel/video/widgets/video_search_filter_sheet.dart';
import 'package:PiliPlus/utils/num_utils.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:PiliPlus/utils/utils.dart';
import 'package:flutter/services.dart' show FilteringTextInputFormatter;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

/// 进入选推规则管理页的来源，用于决定点击「选推频道管理」时是回退上一页还是压栈打开管理页
enum BiliFeedSettingEntrySource {
  /// 从首页选推 Tab 进入：点「选推频道管理」压栈打开管理页
  curatedTab,

  /// 从选推频道管理页进入：点「选推频道管理」直接返回上一页管理页，避免重复压栈
  channelsPage,
}

/// 选推规则管理设置页（按 [channelId] 隔离，支持单个频道独立配置规则）
/// 支持规则增删改、开关启停、拖拽排序、语法实时解析预览及 JSON 导入导出。
class BiliFeedSettingPage extends StatefulWidget {
  final String channelId;
  final String channelName;
  final BiliFeedSettingEntrySource entrySource;

  const BiliFeedSettingPage({
    super.key,
    this.channelId = BiliFeedStorage.defaultChannelId,
    this.channelName = '选推',
    this.entrySource = BiliFeedSettingEntrySource.curatedTab,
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
                  const TextSpan(
                    text: '：加双引号精确匹配，如： "短语"、@"UP主"、#"标签" (排除同样支持，如 -@"UP主")',
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    String formatPositiveToken(FilterToken t) {
      if (t.target == FilterTarget.title) {
        return t.isExact ? '包含短语「${t.val}」' : '包含「${t.val}」';
      }
      return t.isExact ? '精确「${t.val}」' : '包含「${t.val}」';
    }

    String formatExclusionToken(FilterToken t) {
      if (t.target == FilterTarget.title) {
        return t.isExact ? '排除短语「${t.val}」' : '排除「${t.val}」';
      }
      return t.isExact ? '排除精确「${t.val}」' : '排除「${t.val}」';
    }

    InlineSpan? buildDimensionSpan(
      String label,
      FilterTarget target,
    ) {
      final branchParts = <String>[];
      final intraBranchJoiner = target == FilterTarget.author ? ' 或 ' : ' 且 ';
      for (final branch in query.branches) {
        final tokens = branch.where((t) => t.target == target).toList();
        if (tokens.isEmpty) continue;
        final tokenStrings = tokens.map(formatPositiveToken).toList();
        if (tokenStrings.length == 1) {
          branchParts.add(tokenStrings.first);
        } else {
          branchParts.add('(${tokenStrings.join(intraBranchJoiner)})');
        }
      }
      final posText = branchParts.join(' 或 ');

      final exclTokens = query.exclusions
          .where((t) => t.target == target)
          .toList();
      final negText = exclTokens.map(formatExclusionToken).join('、');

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
        spans.add(
          TextSpan(
            text: posText,
            style: TextStyle(color: colorScheme.onSurface),
          ),
        );
      }

      if (negText.isNotEmpty) {
        if (posText.isNotEmpty) {
          spans.add(
            TextSpan(
              text: '；且 ',
              style: TextStyle(
                fontWeight: FontWeight.bold,
                color: colorScheme.error,
              ),
            ),
          );
        }
        spans.add(
          TextSpan(
            text: negText,
            style: TextStyle(color: colorScheme.error),
          ),
        );
      }

      return TextSpan(
        style: TextStyle(
          fontSize: 12,
          height: 1.45,
          color: colorScheme.onSurface,
        ),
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
                style: TextStyle(
                  fontSize: 12,
                  height: 1.45,
                  color: colorScheme.onSurface,
                ),
                children: [
                  const TextSpan(text: '• '),
                  TextSpan(
                    text: i == 0 ? '条件' : '或',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      color: i == 0
                          ? colorScheme.onSurfaceVariant
                          : colorScheme.tertiary,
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
          final joiner = dimTarget == FilterTarget.author ? ' 或 ' : ' 且 ';
          final condText = tokens.map(formatPositiveToken).join(joiner);
          lineWidgets.add(
            Padding(
              padding: const EdgeInsets.only(left: 14, top: 1),
              child: Text.rich(
                TextSpan(
                  style: TextStyle(
                    fontSize: 11.5,
                    height: 1.4,
                    color: colorScheme.onSurface,
                  ),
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
                style: TextStyle(
                  fontSize: 12,
                  height: 1.45,
                  color: colorScheme.error,
                ),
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
          final tokens = query.exclusions
              .where((t) => t.target == dimTarget)
              .toList();
          if (tokens.isEmpty) continue;
          final exclText = tokens.map(formatExclusionToken).join('、');
          lineWidgets.add(
            Padding(
              padding: const EdgeInsets.only(left: 14, top: 1),
              child: Text.rich(
                TextSpan(
                  style: TextStyle(
                    fontSize: 11.5,
                    height: 1.4,
                    color: colorScheme.error,
                  ),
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
        lineWidgets.add(
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text.rich(titleSpan),
          ),
        );
      }
      final tagSpan = buildDimensionSpan('标签', FilterTarget.tag);
      if (tagSpan != null) {
        lineWidgets.add(
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text.rich(tagSpan),
          ),
        );
      }
      final authorSpan = buildDimensionSpan('UP主', FilterTarget.author);
      if (authorSpan != null) {
        lineWidgets.add(
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text.rich(authorSpan),
          ),
        );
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
  late String _channelName;
  late bool _channelEnabled;
  late bool _isUpSpaceChannel;
  late bool _useFilterSyntax;
  late bool _onlyCuratedQuality;
  late VideoSearchFilterSelection _searchFilter;
  late ArchiveFilterType _sortOrder;
  late ArchiveFilterType _initialSortOrder;
  String _lastUpSearchQuery = '';
  bool _lastUpHasSearched = false;
  List<BiliUpSearchCandidate> _lastUpSearchResults = const [];

  @override
  void initState() {
    super.initState();
    final channel = BiliFeedStorage.getChannel(widget.channelId);
    _channelName = channel?.name ?? widget.channelName;
    _channelEnabled = channel?.enabled ?? true;
    _isUpSpaceChannel = channel?.isUpSpaceChannel ?? false;
    _useFilterSyntax = channel?.filterSyntaxEnabled ?? true;
    _onlyCuratedQuality = channel?.curatedOnlyEnabled ?? false;
    _searchFilter =
        channel?.searchFilterSelection ?? VideoSearchFilterSelection.empty;
    _sortOrder = channel?.resolvedSortOrder ?? ArchiveFilterType.totalrank;
    _initialSortOrder = _sortOrder;
    _loadRules();
  }

  String get _controllerTag => 'curated_${widget.channelId}';

  /// 幂等提交规则与排序变更至本地缓存及已注册的频道控制器
  void _flushPendingChanges() {
    final sortOrderChanged = _sortOrder != _initialSortOrder;
    final shouldNotify = _hasChanged || sortOrderChanged;
    if (!shouldNotify) return;

    final controller = Get.isRegistered<BiliFeedController>(tag: _controllerTag)
        ? Get.find<BiliFeedController>(tag: _controllerTag)
        : null;
    final fullReload =
        _needFullReload || sortOrderChanged || (controller?.needReload ?? false);

    _hasChanged = false;
    _needFullReload = false;
    _initialSortOrder = _sortOrder;

    if (fullReload) {
      unawaited(BiliFeedStorage.clearLastFeedItems(channelId: widget.channelId));
      unawaited(BiliFeedStorage.resetRulePages(channelId: widget.channelId));
    } else if (controller == null) {
      // 控制器已被保活窗口回收或尚未注册时无法执行增量移除，
      // 清理该频道缓存避免再次切入时脏读已删除/停用/改词规则的旧视频与库存 buffer。
      unawaited(BiliFeedStorage.clearLastFeedItems(channelId: widget.channelId));
    }
    if (controller != null) {
      // 同步清除 needReload，避免后续 reloadTabs() 或 BiliFeedPage.build
      // 在 postFrameCallback 触发前重复调度一次竞态的 controller.onReload()
      if (fullReload) {
        controller.needReload = false;
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (Get.isRegistered<BiliFeedController>(tag: _controllerTag)) {
          Get.find<BiliFeedController>(tag: _controllerTag)
              .onRulesChanged(fullReload: fullReload);
        }
      });
    }
  }

  /// 前往选推频道管理页：若原本即从管理页进入则直接返回上一页避免重复压栈，
  /// 否则压栈进入管理页并在返回时同步最新频道状态（若当前频道已被删除则自动退出）。
  void _openChannelsManager() {
    SmartDialog.dismiss(tag: 'feed_rule_reset_undo');
    _flushPendingChanges();
    if (widget.entrySource == BiliFeedSettingEntrySource.channelsPage &&
        Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
      return;
    }
    Navigator.of(context)
        .push(
          MaterialPageRoute(
            builder: (_) => const BiliFeedChannelsPage(),
          ),
        )
        .then((_) {
          if (!mounted) return;
          // 若当前规则页自身已被 popDirectlyToFirst 等静默移除（isActive == false），
          // 严禁继续执行 Navigator.pop()，否则会在下一帧前误把首页根路由弹出导致纯黑屏。
          final myRoute = ModalRoute.of(context);
          if (myRoute == null || !myRoute.isActive) return;
          final channel = BiliFeedStorage.getChannel(widget.channelId);
          if (channel == null) {
            if (myRoute.isCurrent && Navigator.of(context).canPop()) {
              Navigator.of(context).pop();
            }
            return;
          }
          setState(() {
            _channelName = channel.name;
            _channelEnabled = channel.enabled;
            _isUpSpaceChannel = channel.isUpSpaceChannel;
            _useFilterSyntax = channel.filterSyntaxEnabled;
            _onlyCuratedQuality = channel.curatedOnlyEnabled;
            _searchFilter = channel.searchFilterSelection;
            _sortOrder = channel.resolvedSortOrder;
            _initialSortOrder = _sortOrder;
            rules = BiliFeedStorage.getRules(channelId: widget.channelId);
          });
        });
  }

  /// 从选推频道管理页进入时：一键跳回首页对应的选推 Tab
  void _jumpToCuratedTab() {
    final channel = BiliFeedStorage.getChannel(widget.channelId);
    if (channel == null || !channel.enabled) {
      SmartDialog.showToast(CuratedChannelJumpResult.channelDisabled.message);
      return;
    }

    SmartDialog.dismiss(tag: 'feed_rule_reset_undo');
    _flushPendingChanges();

    final result = HomeController.jumpToCuratedChannelFromAnywhere(
      widget.channelId,
    );
    if (!result.isSuccess) {
      SmartDialog.showToast(result.message);
      return;
    }
    BiliRouteHistoryObserver.instance.popDirectlyToFirst(context);
  }

  @override
  void dispose() {
    SmartDialog.dismiss(tag: 'feed_rule_reset_undo');
    // 退出设置页时若规则或排序方式有改动，在帧结束后通知对应频道控制器：
    // 单条规则增删改/开关走增量同步（只影响该规则），重置/导入/排序变更走全量重载
    _flushPendingChanges();
    super.dispose();
  }

  /// 从本地存储读取规则列表并刷新界面
  void _loadRules() {
    rules = BiliFeedStorage.getRules(channelId: widget.channelId);
    setState(() {});
  }

  /// 重新计算排序序号并持久化保存规则列表
  ///
  /// 仅标记 [_hasChanged]，交由 [_flushPendingChanges] 驱动增量同步，
  /// 避免提前置位 `controller.needReload` 导致 `BiliFeedPage.build` 劫持为全量 `onReload()`。
  Future<void> _saveRules() async {
    _hasChanged = true;
    for (int i = 0; i < rules.length; i++) {
      rules[i].order = i;
    }
    await BiliFeedStorage.saveRules(rules, channelId: widget.channelId);
  }

  /// 切换本频道是否应用筛选语法
  Future<void> _setUseFilterSyntax(bool value) async {
    BiliFeedRequestScheduler.instance.cancelChannel(widget.channelId);
    final channels = BiliFeedStorage.getChannels();
    for (final channel in channels) {
      if (channel.id == widget.channelId) {
        channel.useFilterSyntax = value;
        break;
      }
    }
    await BiliFeedStorage.saveChannels(channels);
    _hasChanged = true;
    _needFullReload = true;
    if (mounted) setState(() => _useFilterSyntax = value);
  }

  /// 切换本频道是否仅展示精选品级视频（纯本地即时过滤，无需重载网络请求）
  Future<void> _setOnlyCuratedQuality(bool value) async {
    final channels = BiliFeedStorage.getChannels();
    for (final channel in channels) {
      if (channel.id == widget.channelId) {
        channel.onlyCuratedQuality = value;
        break;
      }
    }
    await BiliFeedStorage.saveChannels(channels);
    if (Get.isRegistered<BiliFeedController>(tag: _controllerTag)) {
      Get.find<BiliFeedController>(tag: _controllerTag)
          .onlyCuratedQuality
          .value = value;
    }
    if (mounted) setState(() => _onlyCuratedQuality = value);
  }

  /// 切换本频道视频搜索排序方式（立即更新状态并持久化，退出设置页时仅在最终排序变化时触发重载）
  Future<void> _setSortOrder(ArchiveFilterType value) async {
    if (value == _sortOrder) return;
    BiliFeedRequestScheduler.instance.cancelChannel(widget.channelId);
    setState(() => _sortOrder = value);
    await BiliFeedStorage.updateChannelSortOrder(widget.channelId, value);
  }

  /// 打开频道级内容筛选底部弹窗（关键词频道含 5 档时长/本地滑块/分区；UP 主频道仅发布时间与 0~60 本地时长滑块）
  Future<void> _editSearchFilter() async {
    final result = await showBiliFeedSearchFilterSheet(
      context,
      initialSelection: _searchFilter,
      showZoneFilter: !_isUpSpaceChannel,
      showDurationPresets: !_isUpSpaceChannel,
    );
    if (result == null) return;
    final channelTypeName = _isUpSpaceChannel
        ? BiliFeedChannelType.upSpace.name
        : null;
    final prevChannel = BiliFeedChannel(
      id: widget.channelId,
      name: widget.channelName,
      channelTypeName: channelTypeName,
    )..applySearchFilter(_searchFilter);
    final nextChannel = BiliFeedChannel(
      id: widget.channelId,
      name: widget.channelName,
      channelTypeName: channelTypeName,
    )..applySearchFilter(result);
    final bool requestFilterChanged =
        prevChannel.searchFilterFingerprint !=
        nextChannel.searchFilterFingerprint;
    final bool localMinDurChanged =
        prevChannel.resolvedMinDurationMinutes !=
        nextChannel.resolvedMinDurationMinutes;
    if (!requestFilterChanged && !localMinDurChanged) return;

    await BiliFeedStorage.updateChannelSearchFilter(widget.channelId, result);
    if (Get.isRegistered<BiliFeedController>(tag: _controllerTag)) {
      Get.find<BiliFeedController>(tag: _controllerTag)
          .minDurationMinutes
          .value = nextChannel.resolvedMinDurationMinutes;
    }
    // 仅当真正影响接口请求参数的维度（发布时间 / 原生时长档位 / 分区）变化时才重载；
    // 单纯在当前档位内调整本地最低时长（或 UP 主频道 0~60 任意拖动）直接作用于存量列表，0 网络请求。
    if (requestFilterChanged) {
      BiliFeedRequestScheduler.instance.cancelChannel(widget.channelId);
      _hasChanged = true;
      _needFullReload = true;
    }
    if (mounted) {
      setState(() => _searchFilter = nextChannel.searchFilterSelection);
    }
  }

  /// 弹出「搜索并添加 UP 主」底部弹窗（记忆本次页面内最近一次搜索结果）
  void _showAddUpDialog() {
    showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.85,
      ),
      builder: (_) {
        return ModalBottomSheetLayout.width(
          child: _AddUpSearchSheet(
            isAdded: (upMid) => rules.any((r) => r.upMid == upMid),
            onAddCandidate: _addUpCandidate,
            initialQuery: _lastUpSearchQuery,
            initialHasSearched: _lastUpHasSearched,
            initialResults: _lastUpSearchResults,
            onSearchStateChanged:
                ({
                  required String query,
                  required bool hasSearched,
                  required List<BiliUpSearchCandidate> results,
                }) {
                  _lastUpSearchQuery = query;
                  _lastUpHasSearched = hasSearched;
                  _lastUpSearchResults = results;
                },
          ),
        );
      },
    );
  }

  void _addUpCandidate(BiliUpSearchCandidate candidate) {
    if (rules.any((r) => r.upMid == candidate.mid)) {
      SmartDialog.showToast('「${candidate.name}」已在当前频道中');
      return;
    }
    rules.add(
      BiliFeedRule(
        id: 'up_${candidate.mid}_${DateTime.now().microsecondsSinceEpoch}',
        keyword: candidate.name,
        enabled: true,
        order: rules.length,
        upMid: candidate.mid,
        upFace: candidate.face,
      ),
    );
    _saveRules();
    if (mounted) {
      setState(() {});
    }
    SmartDialog.showToast('已添加「${candidate.name}」');
  }

  /// 弹出添加或编辑规则对话框（内含实时语法解析预览）
  void _addOrEditRule([BiliFeedRule? existingRule]) {
    final textController = TextEditingController(
      text: existingRule?.keyword ?? '',
    );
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
                      return _buildRuleExplanation(
                        value.text,
                        Theme.of(context).colorScheme,
                      );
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
                final text = textController.text
                    .replaceAll(RegExp(r'[\r\n]+'), ' ')
                    .trim();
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
    ).whenComplete(
      () => Future<void>.delayed(
        const Duration(milliseconds: 300),
        textController.dispose,
      ),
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
            '确定要清空当前的 ${rules.length} 条选推规则并恢复出厂默认规则、排序方式与内容筛选吗？\n\n'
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

  /// 执行重置为默认规则、排序方式及内容筛选，并保留原快照以支持 5 秒内撤回
  Future<void> _executeResetWithUndo() async {
    // 深拷贝当前规则、排序与筛选快照作为撤回备份
    final backupRules = rules
        .map(
          (r) => BiliFeedRule(
            id: r.id,
            keyword: r.keyword,
            enabled: r.enabled,
            order: r.order,
            currentPage: r.currentPage,
          ),
        )
        .toList();
    final backupFilter = _searchFilter;
    final backupSortOrder = _sortOrder;

    // 生成默认规则并同步重置频道排序方式与内容筛选
    BiliFeedRequestScheduler.instance.cancelChannel(widget.channelId);
    _hasChanged = true;
    _needFullReload = true;
    rules = BiliFeedStorage.buildDefaultRulesForChannel(widget.channelId);
    _searchFilter = VideoSearchFilterSelection.empty;
    _sortOrder = ArchiveFilterType.totalrank;
    setState(() {});
    await BiliFeedStorage.resetChannelSearchFilter(widget.channelId);
    await BiliFeedStorage.resetChannelSortOrder(widget.channelId);
    await _saveRules();

    if (mounted) {
      _showUndoToast(backupRules, backupFilter, backupSortOrder);
    }
  }

  /// 在底部弹出带「撤回」按钮的 5 秒悬浮提示条
  void _showUndoToast(
    List<BiliFeedRule> backupRules,
    VideoSearchFilterSelection backupFilter,
    ArchiveFilterType backupSortOrder,
  ) {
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
                      onPressed: () async {
                        SmartDialog.dismiss(tag: 'feed_rule_reset_undo');
                        _hasChanged = true;
                        _needFullReload = true;
                        rules = backupRules;
                        _searchFilter = backupFilter;
                        _sortOrder = backupSortOrder;
                        if (mounted) {
                          setState(() {});
                        }
                        await BiliFeedStorage.updateChannelSearchFilter(
                          widget.channelId,
                          backupFilter,
                        );
                        await BiliFeedStorage.updateChannelSortOrder(
                          widget.channelId,
                          backupSortOrder,
                        );
                        await _saveRules();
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

  /// 打开规则 JSON 导入/导出弹窗（新格式打包 `{rules, filter, sortOrder}`，同时兼容历史纯数组、`curatedFeedRules` 或 `rules`）
  void _showImportExport() {
    showImportExportDialog<dynamic>(
      context,
      title: _isUpSpaceChannel ? 'UP主列表' : '选推规则',
      enableInput: false,
      localFileName: () =>
          _isUpSpaceChannel ? 'curated_feed_ups' : 'curated_feed_rules',
      onExport: () => Utils.jsonEncoder.convert(
        BiliFeedStorage.exportSingleChannelData(
          channelId: widget.channelId,
          rules: rules,
        ),
      ),
      onImport: (dynamic json) async {
        BiliFeedRequestScheduler.instance.cancelChannel(widget.channelId);
        final parsed = await BiliFeedStorage.importSingleChannelData(
          json,
          channelId: widget.channelId,
        );
        _hasChanged = true;
        _needFullReload = true;
        rules = parsed.rules;
        if (parsed.filter != null) {
          _searchFilter = parsed.filter!;
        }
        if (parsed.sortOrder != null) {
          _sortOrder = parsed.sortOrder!;
        }
        final updatedChannel = BiliFeedStorage.getChannel(widget.channelId);
        if (updatedChannel != null) {
          _useFilterSyntax = updatedChannel.filterSyntaxEnabled;
          _onlyCuratedQuality = updatedChannel.curatedOnlyEnabled;
          if (Get.isRegistered<BiliFeedController>(tag: _controllerTag)) {
            final ctr = Get.find<BiliFeedController>(tag: _controllerTag);
            ctr.onlyCuratedQuality.value = _onlyCuratedQuality;
            ctr.minDurationMinutes.value =
                updatedChannel.resolvedMinDurationMinutes;
          }
        }
        if (mounted) {
          setState(() {});
        }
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
        title: Text(
          _isUpSpaceChannel ? '$_channelName - UP主管理' : '$_channelName - 规则管理',
        ),
        actions: [
          IconButton(
            icon: Icon(
              Icons.home_outlined,
              color: _channelEnabled ? null : colorScheme.outline,
            ),
            tooltip: _channelEnabled ? '前往该频道' : '前往该频道（当前未启用）',
            onPressed: _jumpToCuratedTab,
          ),
          IconButton(
            icon: const Icon(Icons.auto_awesome_motion_outlined),
            tooltip: '选推频道管理',
            onPressed: _openChannelsManager,
          ),
          PopupMenuButton<String>(
            tooltip: '更多操作',
            icon: const Icon(Icons.more_vert_rounded),
            onSelected: (action) {
              switch (action) {
                case 'import_export':
                  _showImportExport();
                case 'reset':
                  _resetDefaults();
              }
            },
            itemBuilder: (context) => [
              PopupMenuItem(
                value: 'import_export',
                child: Row(
                  spacing: 8,
                  children: [
                    const Icon(Icons.import_export_outlined, size: 18),
                    Text(_isUpSpaceChannel ? '导入/导出UP主' : '导入/导出规则'),
                  ],
                ),
              ),
              if (!_isUpSpaceChannel)
                const PopupMenuItem(
                  value: 'reset',
                  child: Row(
                    spacing: 8,
                    children: [
                      Icon(Icons.restart_alt_rounded, size: 18),
                      Text('重置默认规则'),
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
          onPressed: _isUpSpaceChannel ? _showAddUpDialog : _addOrEditRule,
          icon: Icon(
            _isUpSpaceChannel ? Icons.person_add_alt_1_outlined : Icons.add,
          ),
          label: Text(_isUpSpaceChannel ? '添加UP主' : '添加规则'),
        ),
      ),
      body: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: Column(
              children: [
                if (!_isUpSpaceChannel)
                  ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 22),
                    title: const Text('🗝️ 筛选语法过滤'),
                    trailing: Transform.scale(
                      scale: 0.8,
                      alignment: .centerRight,
                      child: Switch(
                        value: _useFilterSyntax,
                        onChanged: _setUseFilterSyntax,
                      ),
                    ),
                    onTap: () => _setUseFilterSyntax(!_useFilterSyntax),
                  ),
                if (Pref.qualityBadgeEnabled) ...[
                  if (!_isUpSpaceChannel)
                    const Divider(height: 1, indent: 22, endIndent: 22),
                  ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 22),
                    leading: Icon(
                      _onlyCuratedQuality
                          ? Icons.verified_rounded
                          : Icons.verified_outlined,
                      size: 20,
                      color: _onlyCuratedQuality
                          ? colorScheme.primary
                          : colorScheme.onSurfaceVariant,
                    ),
                    title: const Text('仅精选'),
                    subtitle: Text(
                      '仅展示精选品级视频',
                      style: TextStyle(
                        fontSize: 12,
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                    trailing: Transform.scale(
                      scale: 0.8,
                      alignment: .centerRight,
                      child: Switch(
                        value: _onlyCuratedQuality,
                        onChanged: _setOnlyCuratedQuality,
                      ),
                    ),
                    onTap: () => _setOnlyCuratedQuality(!_onlyCuratedQuality),
                  ),
                ],
                if (!_isUpSpaceChannel) ...[
                  const Divider(height: 1, indent: 22, endIndent: 22),
                  Padding(
                    padding: const EdgeInsets.only(top: 12, bottom: 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 22),
                          child: Row(
                            children: [
                              Icon(
                                Icons.sort_rounded,
                                size: 20,
                                color: _sortOrder != ArchiveFilterType.totalrank
                                    ? colorScheme.primary
                                    : colorScheme.onSurfaceVariant,
                              ),
                              const SizedBox(width: 16),
                              Text(
                                '排序方式',
                                style: theme.textTheme.bodyLarge,
                              ),
                              const Spacer(),
                              if (_sortOrder != ArchiveFilterType.totalrank)
                                Text(
                                  _sortOrder.desc,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w500,
                                    color: colorScheme.primary,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 10),
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          padding: const EdgeInsets.symmetric(horizontal: 22),
                          child: Row(
                            spacing: 8,
                            children: [
                              for (final type in ArchiveFilterType.values)
                                ChoiceChip(
                                  label: Text(type.desc),
                                  selected: _sortOrder == type,
                                  onSelected: (_) => _setSortOrder(type),
                                  visualDensity: VisualDensity.compact,
                                  materialTapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                if (!_isUpSpaceChannel || Pref.qualityBadgeEnabled)
                  const Divider(height: 1, indent: 22, endIndent: 22),
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 22),
                  leading: Icon(
                    Icons.filter_list_outlined,
                    size: 20,
                    color: _searchFilter.hasActiveFilter
                        ? colorScheme.primary
                        : colorScheme.onSurfaceVariant,
                  ),
                  title: const Text('内容筛选'),
                  subtitle: Text(
                    _searchFilter.summaryText(
                      includeZone: !_isUpSpaceChannel,
                      upSpaceFreeRange: _isUpSpaceChannel,
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: _searchFilter.hasActiveFilter
                          ? colorScheme.primary
                          : colorScheme.onSurfaceVariant,
                      fontWeight: _searchFilter.hasActiveFilter
                          ? FontWeight.w500
                          : null,
                    ),
                  ),
                  trailing: Icon(
                    Icons.chevron_right_rounded,
                    color: _searchFilter.hasActiveFilter
                        ? colorScheme.primary
                        : colorScheme.onSurfaceVariant,
                  ),
                  onTap: _editSearchFilter,
                ),
                const Divider(height: 1),
              ],
            ),
          ),
          if (rules.isEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  vertical: 56,
                  horizontal: 24,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      _isUpSpaceChannel
                          ? Icons.person_add_alt_1_outlined
                          : Icons.playlist_add_rounded,
                      size: 40,
                      color: colorScheme.outline,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      _isUpSpaceChannel ? '尚未添加UP主' : '尚未添加规则',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                        color: colorScheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      _isUpSpaceChannel
                          ? '点右下角按钮搜索并添加UP主'
                          : '点右下角按钮添加筛选规则',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 13,
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          // 可拖拽排序的规则/UP 主列表，支持长按/拖动手柄调整顺序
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
              if (_isUpSpaceChannel) {
                return Card(
                  key: ValueKey(rule.id),
                  margin: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 4,
                  ),
                  child: ListTile(
                    onTap: rule.upMid != null && rule.upMid! > 0
                        ? () => Get.toNamed(
                            '/member?mid=${rule.upMid}&tab=contribute',
                          )
                        : null,
                    leading: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ReorderableDragStartListener(
                          index: index,
                          child: const Icon(Icons.drag_indicator_rounded),
                        ),
                        const SizedBox(width: 8),
                        _buildUpAvatar(
                          rule.upFace,
                          colorScheme,
                          size: 36,
                          dimmed: !rule.enabled,
                        ),
                      ],
                    ),
                    title: Text(
                      rule.keyword,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontWeight: FontWeight.w500,
                        decoration: rule.enabled
                            ? null
                            : TextDecoration.lineThrough,
                        color: rule.enabled ? null : colorScheme.outline,
                      ),
                    ),
                    subtitle: rule.upMid != null
                        ? Text(
                            'UID: ${rule.upMid}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11.5,
                              color: colorScheme.onSurfaceVariant,
                            ),
                          )
                        : null,
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Switch(
                          value: rule.enabled,
                          onChanged: (val) {
                            rule.enabled = val;
                            if (val) {
                              rule.currentPage = 1;
                            }
                            _saveRules();
                            setState(() {});
                          },
                        ),
                        IconButton(
                          tooltip: '删除',
                          icon: const Icon(Icons.delete_outline, size: 20),
                          color: colorScheme.error,
                          onPressed: () => _deleteRule(index),
                        ),
                      ],
                    ),
                  ),
                );
              }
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
                      decoration: rule.enabled
                          ? null
                          : TextDecoration.lineThrough,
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

Widget _buildUpAvatar(
  String? face,
  ColorScheme colorScheme, {
  double size = 38,
  bool dimmed = false,
}) {
  final normalized = BiliUpSpaceService.normalizeFaceUrl(face);
  final Widget avatar = normalized.isNotEmpty
      ? NetworkImgLayer(
          src: normalized,
          width: size,
          height: size,
          type: ImageType.avatar,
        )
      : CircleAvatar(
          radius: size / 2,
          backgroundColor: colorScheme.surfaceContainerHighest,
          child: Icon(
            Icons.person_outline_rounded,
            size: size * 0.55,
            color: colorScheme.onSurfaceVariant,
          ),
        );
  if (!dimmed) return avatar;
  return Opacity(opacity: 0.45, child: avatar);
}

class _AddUpSearchSheet extends StatefulWidget {
  final bool Function(int upMid) isAdded;
  final void Function(BiliUpSearchCandidate candidate) onAddCandidate;
  final String initialQuery;
  final bool initialHasSearched;
  final List<BiliUpSearchCandidate> initialResults;
  final void Function({
    required String query,
    required bool hasSearched,
    required List<BiliUpSearchCandidate> results,
  })
  onSearchStateChanged;

  const _AddUpSearchSheet({
    required this.isAdded,
    required this.onAddCandidate,
    required this.initialQuery,
    required this.initialHasSearched,
    required this.initialResults,
    required this.onSearchStateChanged,
  });

  @override
  State<_AddUpSearchSheet> createState() => _AddUpSearchSheetState();
}

class _AddUpSearchSheetState extends State<_AddUpSearchSheet> {
  late final TextEditingController _searchController = TextEditingController(
    text: widget.initialQuery,
  )..addListener(_onSearchTextChanged);
  late bool _hasSearchText = widget.initialQuery.isNotEmpty;
  bool _isSearching = false;
  late bool _hasSearched = widget.initialHasSearched;
  String? _errorMsg;
  late List<BiliUpSearchCandidate> _results = widget.initialResults;
  int _searchSeq = 0;

  void _syncSearchState() {
    widget.onSearchStateChanged(
      query: _searchController.text,
      hasSearched: _hasSearched,
      results: _results,
    );
  }

  void _onSearchTextChanged() {
    _syncSearchState();
    final hasText = _searchController.text.isNotEmpty;
    if (hasText != _hasSearchText && mounted) {
      setState(() => _hasSearchText = hasText);
    }
  }

  @override
  void dispose() {
    _searchController.removeListener(_onSearchTextChanged);
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _runSearch() async {
    final kw = _searchController.text.trim();
    if (kw.isEmpty) {
      _searchSeq++;
      if (_isSearching) {
        setState(() => _isSearching = false);
      }
      SmartDialog.showToast('请输入UP主名称');
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    final seq = ++_searchSeq;
    setState(() {
      _isSearching = true;
      _hasSearched = true;
      _errorMsg = null;
    });
    final res = await BiliUpSpaceService.searchUsers(kw);
    if (!mounted || seq != _searchSeq) return;
    setState(() {
      _isSearching = false;
      if (res case Success(:final response)) {
        _results = response;
        _errorMsg = null;
      } else {
        _results = const [];
        _errorMsg = res is Error && res.errMsg?.isNotEmpty == true
            ? res.errMsg
            : '搜索失败，请稍后重试';
      }
    });
    _syncSearchState();
  }

  void _handleAdd(BiliUpSearchCandidate candidate) {
    widget.onAddCandidate(candidate);
    if (mounted) {
      setState(() {});
    }
  }

  Widget _wrapStateBody(Widget child, {required bool compact}) {
    if (compact) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Center(child: child),
      );
    }
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(vertical: 28),
      child: Center(child: child),
    );
  }

  Widget _buildBody(ColorScheme colorScheme, {required bool compact}) {
    if (_isSearching) {
      return _wrapStateBody(
        const CircularProgressIndicator(),
        compact: compact,
      );
    }
    if (_errorMsg != null) {
      return _wrapStateBody(
        Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _errorMsg!,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: colorScheme.error,
                fontSize: 13,
              ),
            ),
            const SizedBox(height: 10),
            TextButton(
              onPressed: _runSearch,
              child: const Text('重试'),
            ),
          ],
        ),
        compact: compact,
      );
    }
    if (!_hasSearched) {
      return _wrapStateBody(
        Text(
          '搜索UP主名称，点「添加」即可加入',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 13,
            color: colorScheme.onSurfaceVariant,
          ),
        ),
        compact: compact,
      );
    }
    if (_results.isEmpty) {
      return _wrapStateBody(
        Text(
          '未找到相关UP主，换个关键词试试',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 13,
            color: colorScheme.onSurfaceVariant,
          ),
        ),
        compact: compact,
      );
    }
    return ListView.separated(
      shrinkWrap: true,
      physics: compact ? const NeverScrollableScrollPhysics() : null,
      itemCount: _results.length,
      separatorBuilder: (_, _) => const Divider(height: 1),
      itemBuilder: (_, index) {
        final candidate = _results[index];
        final added = widget.isAdded(candidate.mid);
        return ListTile(
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 4,
            vertical: 2,
          ),
          leading: _buildUpAvatar(
            candidate.face,
            colorScheme,
          ),
          title: Text(
            candidate.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontWeight: FontWeight.w500,
            ),
          ),
          subtitle: Text(
            '粉丝 ${NumUtils.numFormat(candidate.fans)} · 投稿 ${NumUtils.numFormat(candidate.videos)}'
            '${candidate.sign.isNotEmpty ? '\n${candidate.sign}' : ''}',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              color: colorScheme.onSurfaceVariant,
            ),
          ),
          trailing: added
              ? Text(
                  '已添加',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: colorScheme.outline,
                  ),
                )
              : FilledButton.tonal(
                  onPressed: () => _handleAdd(candidate),
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                  child: const Text('添加'),
                ),
          onTap: () => Get.toNamed(
            '/member?mid=${candidate.mid}&tab=contribute',
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final bottomSafe = MediaQuery.viewPaddingOf(context).bottom;

    return Padding(
      padding: EdgeInsets.fromLTRB(
        16,
        4,
        16,
        16 + math.max(bottomInset, bottomSafe),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isTight =
              constraints.hasBoundedHeight && constraints.maxHeight < 180;
          final header = Row(
            children: [
              const Expanded(
                child: Text(
                  '添加UP主',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              IconButton(
                tooltip: '关闭',
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close_rounded),
              ),
            ],
          );
          final searchBar = Row(
            spacing: 8,
            children: [
              Expanded(
                child: TextField(
                  controller: _searchController,
                  autofocus: !widget.initialHasSearched,
                  textInputAction: TextInputAction.search,
                  onSubmitted: (_) => _runSearch(),
                  decoration: InputDecoration(
                    hintText: '输入UP主名称搜索…',
                    prefixIcon: const Icon(Icons.search_rounded),
                    suffixIcon: _hasSearchText
                        ? IconButton(
                            tooltip: '清空',
                            icon: const Icon(Icons.clear, size: 18),
                            onPressed: () {
                              _searchSeq++;
                              setState(() {
                                _isSearching = false;
                                _hasSearched = false;
                                _errorMsg = null;
                                _results = const [];
                              });
                              _searchController.clear();
                              _syncSearchState();
                            },
                          )
                        : null,
                    border: const OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ),
              FilledButton.tonal(
                onPressed: _isSearching ? null : _runSearch,
                child: const Text('搜索'),
              ),
            ],
          );
          if (isTight) {
            return SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  header,
                  const SizedBox(height: 8),
                  searchBar,
                  const SizedBox(height: 8),
                  _buildBody(colorScheme, compact: true),
                ],
              ),
            );
          }
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              header,
              const SizedBox(height: 8),
              searchBar,
              const SizedBox(height: 12),
              Flexible(
                child: _buildBody(colorScheme, compact: false),
              ),
            ],
          );
        },
      ),
    );
  }
}

// 别名保证向后兼容
typedef CuratedFeedSettingPage = BiliFeedSettingPage;
