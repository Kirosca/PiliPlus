import 'package:PiliPlus/bili_feed/core/bili_video_blacklist_service.dart';
import 'package:PiliPlus/common/widgets/scaffold/simple_scaffold.dart';
import 'package:PiliPlus/utils/utils.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

/// 单视频黑名单管理页（查看、搜索、单条解除拉黑与一键清空）
class BiliVideoBlacklistPage extends StatefulWidget {
  const BiliVideoBlacklistPage({super.key});

  @override
  State<BiliVideoBlacklistPage> createState() => _BiliVideoBlacklistPageState();
}

class _BiliVideoBlacklistPageState extends State<BiliVideoBlacklistPage> {
  final TextEditingController _searchController = TextEditingController();
  String _query = '';

  static final DateFormat _dateFmt = DateFormat('yyyy-MM-dd HH:mm');

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _confirmClearAll() async {
    final total = BiliVideoBlacklistService.count;
    if (total == 0) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: const Text('清空单视频黑名单'),
        content: Text('确定要解除全部 $total 个已拉黑视频吗？清空后它们可重新在搜索与选推中出现。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            child: const Text('确定清空'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await BiliVideoBlacklistService.clear();
      SmartDialog.showToast('已清空单视频黑名单');
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = ColorScheme.of(context);
    final viewPadding = MediaQuery.viewPaddingOf(context);

    return SimpleScaffold(
      appBar: AppBar(
        title: Obx(() {
          BiliVideoBlacklistService.version.value;
          return Text('单视频黑名单 (${BiliVideoBlacklistService.count})');
        }),
        actions: [
          Obx(() {
            BiliVideoBlacklistService.version.value;
            final hasItems = BiliVideoBlacklistService.count > 0;
            return TextButton(
              onPressed: hasItems ? _confirmClearAll : null,
              child: const Text('清空'),
            );
          }),
          const SizedBox(width: 4),
        ],
      ),
      body: Obx(() {
        BiliVideoBlacklistService.version.value;
        final all = BiliVideoBlacklistService.getAll();
        final q = _query.trim().toLowerCase();
        final filtered = q.isEmpty
            ? all
            : all.where((e) {
                return e.bvid.toLowerCase().contains(q) ||
                    e.title.toLowerCase().contains(q) ||
                    e.author.toLowerCase().contains(q);
              }).toList();

        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
              child: TextField(
                controller: _searchController,
                onChanged: (v) => setState(() => _query = v),
                decoration: InputDecoration(
                  isDense: true,
                  hintText: '搜索标题 / UP主 / BV号',
                  prefixIcon: const Icon(Icons.search_rounded, size: 20),
                  suffixIcon: _query.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.close_rounded, size: 18),
                          onPressed: () {
                            _searchController.clear();
                            setState(() => _query = '');
                          },
                        )
                      : null,
                  border: const OutlineInputBorder(
                    borderRadius: BorderRadius.all(Radius.circular(12)),
                  ),
                ),
              ),
            ),
            Expanded(
              child: filtered.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          all.isEmpty
                              ? '暂无已拉黑视频\n可在视频卡片 ⋮ 菜单中点击「拉黑此视频」'
                              : '没有匹配「$_query」的记录',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 13.5,
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    )
                  : ListView.separated(
                      padding: EdgeInsets.only(bottom: 24 + viewPadding.bottom),
                      itemCount: filtered.length,
                      separatorBuilder: (_, _) =>
                          const Divider(height: 1, indent: 16, endIndent: 16),
                      itemBuilder: (context, index) {
                        final item = filtered[index];
                        final metaParts = <String>[
                          if (item.author.isNotEmpty) item.author,
                          item.bvid,
                          if (item.addedAt > 0)
                            _dateFmt.format(
                              DateTime.fromMillisecondsSinceEpoch(item.addedAt),
                            ),
                        ];
                        return ListTile(
                          title: Text(
                            item.title.isNotEmpty ? item.title : item.bvid,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 14),
                          ),
                          subtitle: Text(
                            metaParts.join(' · '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                          onLongPress: () => Utils.copyText(item.bvid),
                          trailing: TextButton(
                            onPressed: () async {
                              await BiliVideoBlacklistService.remove(item.bvid);
                              SmartDialog.showToast('已解除拉黑');
                            },
                            child: const Text('解除'),
                          ),
                        );
                      },
                    ),
            ),
          ],
        );
      }),
    );
  }
}
