import 'dart:convert';

import 'package:PiliPlus/http/init.dart';
import 'package:PiliPlus/services/ai/ai_summary_cache.dart';
import 'package:PiliPlus/services/ai/ai_summary_history.dart';
import 'package:PiliPlus/utils/accounts/account.dart';
import 'package:dio/dio.dart';

class WebDavException implements Exception {
  const WebDavException(this.message);

  final String message;

  @override
  String toString() => message;
}

class AiSummarySyncResult {
  const AiSummarySyncResult({
    required this.remoteCount,
    required this.mergedCount,
  });

  /// 远端记录总数
  final int remoteCount;

  /// 本次合并到本机的条数（远端较新）
  final int mergedCount;
}

/// 通过 WebDAV 备份/合并 AI 总结（历史元数据 + 正文）。
///
/// 采用单文件 JSON，只做「较新者覆盖」，不传播删除。
abstract final class AiSummarySyncService {
  static const String fileName = 'PiliPlus_ai_summary.json';

  static String normalize(String url) {
    var value = url.trim();
    while (value.endsWith('/')) {
      value = value.substring(0, value.length - 1);
    }
    return value;
  }

  static String endpoint(String baseUrl) => '${normalize(baseUrl)}/$fileName';

  static Options _options(String username, String password) => Options(
    headers: {
      'Authorization':
          'Basic ${base64Encode(utf8.encode('$username:$password'))}',
      'Content-Type': 'application/json; charset=utf-8',
    },
    // 不能把 B 站 Cookie 发给第三方 WebDAV
    extra: const {'account': NoAccount()},
    receiveTimeout: const Duration(seconds: 30),
    sendTimeout: const Duration(seconds: 30),
  );

  static Map<String, dynamic> buildPayload() {
    final entries = <Map<String, dynamic>>[];
    for (final entry in AiSummaryHistory.load()) {
      final content = AiSummaryCache.readByKey(entry.cacheKey);
      if (content == null) continue;
      entries.add({...entry.toJson(), 'content': content.content});
    }
    return {
      'version': 1,
      'exportedAt': DateTime.now().millisecondsSinceEpoch,
      'entries': entries,
    };
  }

  /// 上传本机全部总结，返回上传条数。
  static Future<int> upload({
    required String baseUrl,
    required String username,
    required String password,
  }) async {
    final payload = buildPayload();
    final count = (payload['entries'] as List).length;
    try {
      final res = await Request.dio.put(
        endpoint(baseUrl),
        data: jsonEncode(payload),
        options: _options(username, password),
      );
      final status = res.statusCode ?? 0;
      if (status >= 300) {
        throw WebDavException('上传失败（HTTP $status）');
      }
      return count;
    } on DioException catch (e) {
      throw WebDavException(_dioMessage(e));
    }
  }

  /// 下载远端文件并按时间合并到本机。
  static Future<AiSummarySyncResult> downloadAndMerge({
    required String baseUrl,
    required String username,
    required String password,
  }) async {
    final remote = await _fetch(
      baseUrl: baseUrl,
      username: username,
      password: password,
    );
    final entries = remote['entries'];
    if (entries is! List) {
      throw const WebDavException('远端文件格式不正确');
    }

    final local = {
      for (final entry in AiSummaryHistory.load()) _id(entry): entry,
    };
    var merged = 0;
    for (final item in entries) {
      if (item is! Map) continue;
      final entry = AiSummaryHistoryEntry.tryParse(item);
      if (entry == null) continue;
      final existing = local[_id(entry)];
      if (existing != null && existing.createdAt >= entry.createdAt) continue;
      await AiSummaryHistory.put(entry);
      final content = item['content'];
      if (content is String && content.isNotEmpty) {
        await AiSummaryCache.writeRaw(
          cacheKey: entry.cacheKey,
          content: content,
          model: entry.model,
          createdAt: entry.createdAt,
          promptTokens: entry.promptTokens,
          completionTokens: entry.completionTokens,
        );
      }
      merged++;
    }
    return AiSummarySyncResult(
      remoteCount: entries.length,
      mergedCount: merged,
    );
  }

  static Future<Map<String, dynamic>> _fetch({
    required String baseUrl,
    required String username,
    required String password,
  }) async {
    try {
      final res = await Request.dio.get(
        endpoint(baseUrl),
        options: _options(username, password).copyWith(
          responseType: ResponseType.plain,
        ),
      );
      final data = res.data;
      if (data is Map) return Map<String, dynamic>.from(data);
      if (data is String) {
        final decoded = jsonDecode(data);
        if (decoded is Map) return Map<String, dynamic>.from(decoded);
      }
      throw const WebDavException('远端文件内容为空');
    } on DioException catch (e) {
      if (e.response?.statusCode == 404) {
        throw const WebDavException('云端还没有备份文件，请先上传一次');
      }
      throw WebDavException(_dioMessage(e));
    } on FormatException {
      throw const WebDavException('远端文件不是合法 JSON');
    }
  }

  static String _id(AiSummaryHistoryEntry entry) =>
      '${entry.bvid}_${entry.cid}';

  static String _dioMessage(DioException error) {
    return switch (error.response?.statusCode) {
      401 => '认证失败（401），请检查用户名与密码',
      403 => '没有访问权限（403）',
      404 => '地址不存在（404），请检查 WebDAV 目录地址',
      405 => '服务器不允许该操作（405），请确认是 WebDAV 目录',
      409 => '目录不存在或冲突（409）',
      507 => '云端空间不足（507）',
      _ => switch (error.type) {
        DioExceptionType.connectionTimeout => '连接超时，请检查网络',
        DioExceptionType.receiveTimeout => '接收超时，请稍后重试',
        DioExceptionType.sendTimeout => '发送超时，请检查网络',
        DioExceptionType.connectionError => '无法连接，请检查地址与网络',
        DioExceptionType.badCertificate => '证书校验失败',
        _ => '同步失败：${error.message ?? '未知错误'}',
      },
    };
  }
}
