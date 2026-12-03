import 'dart:convert' show base64Url, jsonDecode, jsonEncode, utf8;

import 'package:PiliPlus/bili_feed/model/bili_feed_channel.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_rule.dart';
import 'package:archive/archive.dart' show GZipDecoder, GZipEncoder;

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

  /// 将单个选推频道及其规则编码为一行社区短分享码
  static String encodeChannel({
    required String channelName,
    required List<BiliFeedRule> rules,
  }) {
    final payload = {
      'n': channelName,
      'r': rules.map((r) => [r.keyword, r.enabled ? 1 : 0]).toList(),
    };
    return _compressToCode(payload);
  }

  /// 将多个选推频道打包编码为一行社区短分享码
  static String encodeChannels(List<BiliFeedChannel> channels) {
    final payload = {
      'c': channels.map((ch) {
        final rules = BiliFeedStorage.getRules(channelId: ch.id);
        return {
          'n': ch.name,
          'r': rules.map((r) => [r.keyword, r.enabled ? 1 : 0]).toList(),
        };
      }).toList(),
    };
    return _compressToCode(payload);
  }

  static String _compressToCode(Map<String, dynamic> payload) {
    final jsonStr = jsonEncode(payload);
    final rawBytes = utf8.encode(jsonStr);
    final gzipBytes = GZipEncoder().encode(rawBytes);
    final encoded = base64Url.encode(gzipBytes).replaceAll('=', '');
    return '$prefix$encoded';
  }

  /// 判断输入文本是否为选推分享码
  static bool isShareCode(String text) {
    return text.trim().startsWith(prefix);
  }

  /// 解析分享码或 JSON 文本为频道列表（统一兼容 `PILI_FEED_V1:` 短码与历史 JSON 格式）
  static List<SharedFeedChannelData> decodeAny(String rawInput) {
    final trimmed = rawInput.trim();
    if (trimmed.isEmpty) {
      throw '请输入或粘贴分享码';
    }

    final dynamic decodedJson;
    if (trimmed.startsWith(prefix)) {
      // 剔除聊天软件可能插入的空白或换行符
      final body = trimmed.substring(prefix.length).replaceAll(RegExp(r'\s+'), '');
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
