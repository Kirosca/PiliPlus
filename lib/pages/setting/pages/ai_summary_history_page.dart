import 'package:PiliPlus/common/widgets/image/network_img_layer.dart';
import 'package:PiliPlus/common/widgets/scaffold/simple_scaffold.dart';
import 'package:PiliPlus/common/widgets/view_safe_area.dart';
import 'package:PiliPlus/pages/video/ai_summary/widgets/ai_frame_image.dart';
import 'package:PiliPlus/pages/video/ai_summary/widgets/ai_markdown_view.dart';
import 'package:PiliPlus/services/ai/ai_summary_cache.dart';
import 'package:PiliPlus/services/ai/ai_summary_exporter.dart';
import 'package:PiliPlus/services/ai/ai_summary_history.dart';
import 'package:PiliPlus/services/ai/ai_usage.dart';
import 'package:PiliPlus/utils/page_utils.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

class AiSummaryHistoryPage extends StatefulWidget {
  const AiSummaryHistoryPage({super.key});

  @override
  State<AiSummaryHistoryPage> createState() => _AiSummaryHistoryPageState();
}

class _AiSummaryHistoryPageState extends State<AiSummaryHistoryPage> {
  late List<AiSummaryHistoryEntry> _entries = AiSummaryHistory.load();
  late AiSummaryStorageStats _stats = AiSummaryHistory.stats();
  final TextEditingController _search = TextEditingController();
  String _query = '';

  @override
  void initState() {
    super.initState();
    AiSummaryHistory.ensureMigrated().then((_) {
      if (mounted) _reload();
    });
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  List<AiSummaryHistoryEntry> get _filtered {
    final query = _query.trim().toLowerCase();
    if (query.isEmpty) return _entries;
    return _entries.where((entry) {
      return entry.title.toLowerCase().contains(query) ||
          entry.upName.toLowerCase().contains(query) ||
          entry.model.toLowerCase().contains(query) ||
          entry.bvid.toLowerCase().contains(query);
    }).toList();
  }

  void _reload() {
    setState(() {
      _entries = AiSummaryHistory.load();
      _stats = AiSummaryHistory.stats();
    });
  }

  Future<void> _clearAll() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('清空 AI 总结记录'),
        content: const Text('将同时删除已生成的总结内容，此操作不可恢复。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('清空'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await AiSummaryHistory.clearAll();
    _reload();
    SmartDialog.showToast('已清空');
  }

  Future<void> _remove(AiSummaryHistoryEntry entry) async {
    await AiSummaryHistory.remove(entry.bvid, entry.cid);
    await AiSummaryCache.deleteKey(entry.cacheKey);
    _reload();
    SmartDialog.showToast('已删除');
  }

  void _openDetail(AiSummaryHistoryEntry entry) {
    Get.to(() => AiSummaryDetailPage(entry: entry));
  }

  void _playVideo(AiSummaryHistoryEntry entry) {
    PageUtils.toVideoPage(
      bvid: entry.bvid,
      cid: entry.cid,
      title: entry.title,
      cover: entry.cover.isEmpty ? null : entry.cover,
      extraArguments: const {'openAiSummary': true},
    );
  }

  void _showActions(AiSummaryHistoryEntry entry) {
    showModalBottomSheet(
      context: context,
      useSafeArea: true,
      builder: (context) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(height: 8),
          ListTile(
            leading: const Icon(Icons.play_circle_outline),
            title: const Text('播放视频'),
            subtitle: const Text('跳转视频页并定位到 AI 总结'),
            onTap: () {
              Get.back();
              _playVideo(entry);
            },
          ),
          ListTile(
            leading: const Icon(Icons.article_outlined),
            title: const Text('查看总结'),
            onTap: () {
              Get.back();
              _openDetail(entry);
            },
          ),
          ListTile(
            leading: const Icon(Icons.delete_outline),
            title: const Text('删除记录'),
            onTap: () {
              Get.back();
              _remove(entry);
            },
          ),
          const SizedBox(height: 12),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final filtered = _filtered;
    return SimpleScaffold(
      appBar: AppBar(
        title: const Text('AI 总结记录'),
        actions: [
          if (_entries.isNotEmpty)
            TextButton(onPressed: _clearAll, child: const Text('清空')),
          const SizedBox(width: 8),
        ],
      ),
      body: ViewSafeArea(
        child: Column(
          children: [
            if (_entries.isNotEmpty) _buildStatsHeader(theme),
            if (_entries.isNotEmpty) _buildSearchBar(theme),
            Expanded(
              child: filtered.isEmpty
                  ? _buildEmpty(theme)
                  : ListView.separated(
                      padding: EdgeInsets.only(
                        bottom: 24 + MediaQuery.viewPaddingOf(context).bottom,
                      ),
                      itemCount: filtered.length,
                      separatorBuilder: (_, _) => Divider(
                        height: 1,
                        indent: 16,
                        endIndent: 16,
                        color: theme.dividerColor.withValues(alpha: 0.4),
                      ),
                      itemBuilder: (context, index) {
                        final entry = filtered[index];
                        return InkWell(
                          onTap: () => _showActions(entry),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 10,
                            ),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                NetworkImgLayer(
                                  src: entry.cover.isEmpty ? null : entry.cover,
                                  width: 112,
                                  height: 63,
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        entry.title.isEmpty
                                            ? entry.bvid
                                            : entry.title,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 13.5,
                                          height: 1.35,
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                      const SizedBox(height: 6),
                                      Text(
                                        [
                                          if (entry.upName.isNotEmpty)
                                            entry.upName,
                                          if (entry.model.isNotEmpty)
                                            entry.model,
                                          if (entry.totalTokens > 0)
                                            formatTokenCount(
                                              entry.totalTokens,
                                            ),
                                          _formatTime(entry.createdAt),
                                        ].join(' · '),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          color: theme.colorScheme.outline,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSearchBar(ThemeData theme) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: TextField(
        controller: _search,
        textInputAction: TextInputAction.search,
        onChanged: (value) => setState(() => _query = value),
        decoration: InputDecoration(
          isDense: true,
          hintText: '搜索标题、UP 主或模型',
          prefixIcon: const Icon(Icons.search, size: 20),
          suffixIcon: _query.isEmpty
              ? null
              : IconButton(
                  tooltip: '清除',
                  onPressed: () {
                    _search.clear();
                    setState(() => _query = '');
                  },
                  icon: const Icon(Icons.close, size: 18),
                ),
          border: const OutlineInputBorder(
            borderRadius: BorderRadius.all(Radius.circular(8)),
          ),
        ),
      ),
    );
  }

  Widget _buildEmpty(ThemeData theme) {
    final searching = _entries.isNotEmpty;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              searching ? Icons.search_off : Icons.history,
              size: 40,
              color: theme.colorScheme.outline,
            ),
            const SizedBox(height: 14),
            Text(
              searching ? '没有匹配的记录' : '还没有生成过总结',
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              searching
                  ? '换个关键词试试，支持标题、UP 主、模型名与 BV 号。'
                  : '在视频详情页的「AI 总结」标签页生成后，会出现在这里。',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12.5,
                height: 1.55,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStatsHeader(ThemeData theme) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.35),
      child: Row(
        children: [
          Text(
            '共 ${_stats.count} 条',
            style: TextStyle(
              fontSize: 12,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          if (AiSummaryHistory.totalTokens() > 0) ...[
            const SizedBox(width: 12),
            Text(
              '合计 ${formatTokenCount(AiSummaryHistory.totalTokens())}',
              style: TextStyle(
                fontSize: 12,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
          const Spacer(),
          Text(
            '占用 ${_stats.sizeText}',
            style: TextStyle(
              fontSize: 12,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class AiSummaryDetailPage extends StatelessWidget {
  const AiSummaryDetailPage({super.key, required this.entry});

  final AiSummaryHistoryEntry entry;

  void _play() {
    PageUtils.toVideoPage(
      bvid: entry.bvid,
      cid: entry.cid,
      title: entry.title,
      cover: entry.cover.isEmpty ? null : entry.cover,
      extraArguments: const {'openAiSummary': true},
    );
  }

  Future<void> _showExport(BuildContext context, String markdown) async {
    await showModalBottomSheet(
      context: context,
      useSafeArea: true,
      builder: (sheetContext) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(height: 8),
          for (final format in AiExportFormat.values)
            ListTile(
              leading: const Icon(Icons.description_outlined),
              title: Text(format.label),
              onTap: () async {
                Navigator.of(sheetContext).pop();
                try {
                  await AiSummaryExporter.export(
                    title: entry.title,
                    markdown: markdown,
                    format: format,
                  );
                } catch (e) {
                  SmartDialog.showToast('导出失败：$e');
                }
              },
            ),
          const SizedBox(height: 12),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cached = AiSummaryCache.readByKey(entry.cacheKey);
    return SimpleScaffold(
      appBar: AppBar(
        title: Text(
          entry.title.isEmpty ? 'AI 总结' : entry.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          if (cached != null)
            IconButton(
              tooltip: '导出',
              onPressed: () => _showExport(context, cached.content),
              icon: const Icon(Icons.ios_share),
            ),
          IconButton(
            tooltip: '播放视频',
            onPressed: _play,
            icon: const Icon(Icons.play_circle_outline),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: ViewSafeArea(
        child: cached == null
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 32),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.error_outline,
                        size: 40,
                        color: theme.colorScheme.outline,
                      ),
                      const SizedBox(height: 14),
                      const Text(
                        '总结内容已失效',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        '缓存可能已被清理，请回到视频页重新生成。',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              )
            : SelectionArea(
                child: SingleChildScrollView(
                  padding: EdgeInsets.fromLTRB(
                    16,
                    8,
                    16,
                    24 + MediaQuery.viewPaddingOf(context).bottom,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      AiMarkdownView(
                        data: cached.content,
                        frameBuilder: (seconds) => AiFrameImage(
                          bvid: entry.bvid,
                          cid: entry.cid,
                          seconds: seconds,
                        ),
                      ),
                      const SizedBox(height: 18),
                      Text(
                        '由 ${cached.model.isEmpty ? entry.model : cached.model} 生成'
                        ' · ${_formatTime(entry.createdAt)}\n内容由 AI 生成，仅供参考',
                        style: TextStyle(
                          fontSize: 11.5,
                          height: 1.5,
                          color: theme.colorScheme.outline,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
      ),
    );
  }
}

String _formatTime(int milliseconds) {
  if (milliseconds <= 0) return '未知时间';
  final time = DateTime.fromMillisecondsSinceEpoch(milliseconds);
  String two(int value) => value.toString().padLeft(2, '0');
  return '${time.year}-${two(time.month)}-${two(time.day)} '
      '${two(time.hour)}:${two(time.minute)}';
}
