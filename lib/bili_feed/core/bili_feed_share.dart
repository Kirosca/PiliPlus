import 'dart:convert' show base64Url, jsonDecode, jsonEncode, utf8;

import 'package:PiliPlus/bili_feed/model/bili_feed_channel.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_rule.dart';
import 'package:archive/archive.dart' show GZipDecoder, GZipEncoder;
import 'package:material_ui/material_ui.dart';

/// 解码后的单频道分享数据
class SharedFeedChannelData {
  final String name;
  final List<BiliFeedRule> rules;

  const SharedFeedChannelData({
    required this.name,
    required this.rules,
  });
}

/// 选推社区短分享码编解码工具（格式：`PILI_FEED_V1:<base64Url(gzip(json))>`）
abstract final class BiliFeedShareCodec {
  static const String prefix = 'PILI_FEED_V1:';

  /// 将单个选推频道及其规则编码为带可读摘要的社区分享码
  static String encodeChannel({
    required String channelName,
    required List<BiliFeedRule> rules,
  }) {
    final payload = {
      'n': channelName,
      'r': rules.map((r) => [r.keyword, r.enabled ? 1 : 0]).toList(),
    };
    final code = _compressToCode(payload);
    return '【PiliPlus选推｜1个栏目：$channelName（${rules.length}条规则）】$code';
  }

  /// 将多个选推频道打包编码为带可读摘要的社区分享码
  static String encodeChannels(List<BiliFeedChannel> channels) {
    final names = <String>[];
    final payload = {
      'c': channels.map((ch) {
        names.add(ch.name);
        final rules = BiliFeedStorage.getRules(channelId: ch.id);
        return {
          'n': ch.name,
          'r': rules.map((r) => [r.keyword, r.enabled ? 1 : 0]).toList(),
        };
      }).toList(),
    };
    final code = _compressToCode(payload);
    final summaryNames =
        names.length > 4 ? '${names.take(4).join('、')}等' : names.join('、');
    return '【PiliPlus选推｜${channels.length}个栏目：$summaryNames】$code';
  }

  static String _compressToCode(Map<String, dynamic> payload) {
    final jsonStr = jsonEncode(payload);
    final rawBytes = utf8.encode(jsonStr);
    final gzipBytes = GZipEncoder().encode(rawBytes);
    final encoded = base64Url.encode(gzipBytes).replaceAll('=', '');
    return '$prefix$encoded';
  }

  /// 判断输入文本中是否包含选推分享码
  static bool isShareCode(String text) {
    return text.contains(prefix);
  }

  /// 解析分享码或 JSON 文本为频道列表（自动从带说明的整段文本中提取 `PILI_FEED_V1:` 短码，并兼容历史 JSON）
  static List<SharedFeedChannelData> decodeAny(String rawInput) {
    final trimmed = rawInput.trim();
    if (trimmed.isEmpty) {
      throw '请输入或粘贴分享码';
    }

    final dynamic decodedJson;
    final codeMatch = RegExp(r'PILI_FEED_V1:[A-Za-z0-9_\-\s]+').firstMatch(trimmed);
    if (codeMatch != null) {
      // 提取短码正文并剔除聊天软件可能插入的空白或换行符
      final body = codeMatch
          .group(0)!
          .substring(prefix.length)
          .replaceAll(RegExp(r'\s+'), '');
      if (body.isEmpty) {
        throw '分享码内容为空';
      }
      // 补齐 base64Url 等号填充
      final padLen = (4 - body.length % 4) % 4;
      final padded = body + ('=' * padLen);
      final compressed = base64Url.decode(padded);
      final decompressed = GZipDecoder().decodeBytes(compressed);
      decodedJson = jsonDecode(utf8.decode(decompressed));
    } else {
      decodedJson = jsonDecode(trimmed);
    }

    return _parseDecodedJson(decodedJson);
  }

  static List<SharedFeedChannelData> _parseDecodedJson(dynamic json) {
    final now = DateTime.now().microsecondsSinceEpoch;

    List<BiliFeedRule> parseRuleList(List rawRules, int seedOffset) {
      final result = <BiliFeedRule>[];
      for (int i = 0; i < rawRules.length; i++) {
        final item = rawRules[i];
        if (item is List && item.isNotEmpty) {
          final kw = item[0].toString().trim();
          if (kw.isEmpty) continue;
          final enabled = item.length > 1 ? (item[1] == 1 || item[1] == true) : true;
          result.add(BiliFeedRule(
            id: '${now}_${seedOffset}_$i',
            keyword: kw,
            enabled: enabled,
            order: result.length,
          ));
        } else if (item is Map) {
          final rule = BiliFeedRule.fromJson(Map<String, dynamic>.from(item));
          if (rule.keyword.trim().isEmpty) continue;
          result.add(BiliFeedRule(
            id: '${now}_${seedOffset}_$i',
            keyword: rule.keyword.trim(),
            enabled: rule.enabled,
            order: result.length,
          ));
        } else if (item is String && item.trim().isNotEmpty) {
          result.add(BiliFeedRule(
            id: '${now}_${seedOffset}_$i',
            keyword: item.trim(),
            order: result.length,
          ));
        }
      }
      return result;
    }

    if (json is Map) {
      // 1. 单频道短码格式：{'n': name, 'r': [...]}
      if (json.containsKey('r') && json['r'] is List) {
        final name = (json['n'] as String?)?.trim();
        final rules = parseRuleList(json['r'] as List, 0);
        if (rules.isEmpty) throw '分享码中未包含有效规则';
        return [
          SharedFeedChannelData(
            name: (name != null && name.isNotEmpty) ? name : '导入的选推',
            rules: rules,
          ),
        ];
      }
      // 2. 多频道短码格式：{'c': [{'n': ..., 'r': [...]}, ...]}
      if (json.containsKey('c') && json['c'] is List) {
        final channels = <SharedFeedChannelData>[];
        final list = json['c'] as List;
        for (int idx = 0; idx < list.length; idx++) {
          final ch = list[idx];
          if (ch is! Map || ch['r'] is! List) continue;
          final name = (ch['n'] as String?)?.trim();
          final rules = parseRuleList(ch['r'] as List, idx);
          channels.add(SharedFeedChannelData(
            name: (name != null && name.isNotEmpty) ? name : '选推${idx + 1}',
            rules: rules,
          ));
        }
        if (channels.isEmpty) throw '未找到有效的选推频道';
        return channels;
      }
      // 3. 历史 JSON 包装格式：{'curatedFeedRules': [...]} / {'rules': [...]} / {'channels': [...]}
      if (json['channels'] is List) {
        return _parseDecodedJson(json['channels']);
      }
      final rawRules = json['curatedFeedRules'] ?? json['rules'];
      if (rawRules is List) {
        final rules = parseRuleList(rawRules, 0);
        if (rules.isEmpty) throw '未找到有效的选推规则';
        return [SharedFeedChannelData(name: '导入的选推', rules: rules)];
      }
    } else if (json is List && json.isNotEmpty) {
      // 4. 全频道导出数组：[{'channel': {...}, 'rules': [...]}, ...]
      if (json.first is Map &&
          ((json.first as Map).containsKey('channel') ||
              (json.first as Map).containsKey('rules'))) {
        final channels = <SharedFeedChannelData>[];
        for (int idx = 0; idx < json.length; idx++) {
          final entry = json[idx];
          if (entry is! Map) continue;
          final chMap = entry['channel'] is Map
              ? Map<String, dynamic>.from(entry['channel'] as Map)
              : Map<String, dynamic>.from(entry);
          final name = (chMap['name'] as String?)?.trim();
          final rawRules = entry['rules'] is List ? entry['rules'] as List : [];
          channels.add(SharedFeedChannelData(
            name: (name != null && name.isNotEmpty) ? name : '选推${idx + 1}',
            rules: parseRuleList(rawRules, idx),
          ));
        }
        if (channels.isEmpty) throw '未找到有效的选推频道';
        return channels;
      }
      // 5. 单频道纯规则数组
      final rules = parseRuleList(json, 0);
      if (rules.isEmpty) throw '未找到有效的选推规则';
      return [SharedFeedChannelData(name: '导入的选推', rules: rules)];
    }

    throw '无法识别的分享码或 JSON 格式';
  }
}

/// 分享码实时解析与选择性导入预览组件
/// [flatRules] 为 false 时按「栏目」勾选（用于频道管理页）；为 true 时按「单条规则」勾选（用于单频道规则页）。
class BiliFeedSharePreview extends StatelessWidget {
  final List<SharedFeedChannelData>? channels;
  final String? errorText;
  final bool flatRules;
  final Set<int> selectedIndices;
  final void Function(int index, bool selected) onToggle;
  final VoidCallback onToggleAll;

  const BiliFeedSharePreview({
    super.key,
    required this.channels,
    required this.errorText,
    required this.flatRules,
    required this.selectedIndices,
    required this.onToggle,
    required this.onToggleAll,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = ColorScheme.of(context);

    if (errorText != null) {
      return Container(
        margin: const EdgeInsets.only(top: 10),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: colorScheme.errorContainer.withValues(alpha: 0.45),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          '无法识别：$errorText',
          style: TextStyle(fontSize: 12, color: colorScheme.error),
        ),
      );
    }

    if (channels == null || channels!.isEmpty) {
      return const SizedBox.shrink();
    }

    final totalCount = flatRules
        ? channels!.fold<int>(0, (sum, c) => sum + c.rules.length)
        : channels!.length;
    final allSelected = selectedIndices.length == totalCount && totalCount > 0;

    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      constraints: const BoxConstraints(maxHeight: 210),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  flatRules
                      ? '共 ${channels!.length} 个栏目 / $totalCount 条规则（已选 ${selectedIndices.length}）'
                      : '共解析到 $totalCount 个栏目（已选 ${selectedIndices.length}）',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    color: colorScheme.primary,
                  ),
                ),
              ),
              TextButton(
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: onToggleAll,
                child: Text(
                  allSelected ? '取消全选' : '全选',
                  style: const TextStyle(fontSize: 12),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: flatRules
                    ? _buildFlatRuleItems(colorScheme)
                    : _buildChannelItems(colorScheme),
              ),
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _buildChannelItems(ColorScheme colorScheme) {
    return List.generate(channels!.length, (i) {
      final ch = channels![i];
      final checked = selectedIndices.contains(i);
      final previewKws = ch.rules.take(4).map((r) => r.keyword).join('、') +
          (ch.rules.length > 4 ? ' 等' : '');
      return CheckboxListTile(
        dense: true,
        visualDensity: VisualDensity.compact,
        contentPadding: EdgeInsets.zero,
        controlAffinity: ListTileControlAffinity.leading,
        value: checked,
        onChanged: (v) => onToggle(i, v ?? false),
        title: Text(
          '${ch.name}（${ch.rules.length} 条规则）',
          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
        ),
        subtitle: previewKws.isNotEmpty
            ? Text(
                previewKws,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  color: colorScheme.onSurfaceVariant,
                ),
              )
            : null,
      );
    });
  }

  List<Widget> _buildFlatRuleItems(ColorScheme colorScheme) {
    final items = <Widget>[];
    int flatIdx = 0;
    for (final ch in channels!) {
      for (final rule in ch.rules) {
        final idx = flatIdx++;
        final checked = selectedIndices.contains(idx);
        items.add(
          CheckboxListTile(
            dense: true,
            visualDensity: VisualDensity.compact,
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: checked,
            onChanged: (v) => onToggle(idx, v ?? false),
            title: Text(
              rule.keyword,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12.5),
            ),
            subtitle: channels!.length > 1
                ? Text(
                    '来自：${ch.name}',
                    style: TextStyle(
                      fontSize: 11,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  )
                : null,
          ),
        );
      }
    }
    return items;
  }
}
