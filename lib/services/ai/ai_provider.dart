import 'package:PiliPlus/http/init.dart';
import 'package:PiliPlus/services/ai/ai_message.dart';
import 'package:PiliPlus/services/ai/ai_usage.dart';
import 'package:PiliPlus/utils/accounts/account.dart';
import 'package:dio/dio.dart';

class AiChatResult {
  const AiChatResult({required this.content, this.usage = const AiUsage()});

  final String content;
  final AiUsage usage;
}

class AiApiException implements Exception {
  const AiApiException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  @override
  String toString() => message;
}

/// OpenAI 兼容协议客户端。
///
/// 只要服务商实现 `POST {baseUrl}/chat/completions`，
/// 例如 DeepSeek、硅基流动、Kimi、OneAPI、Ollama、LM Studio 等都可以直接使用。
class AiProvider {
  AiProvider({
    required String baseUrl,
    required this.apiKey,
    required String model,
  }) : baseUrl = _normalizeBaseUrl(baseUrl),
       model = model.trim();

  final String baseUrl;
  final String apiKey;
  final String model;

  static String _normalizeBaseUrl(String url) {
    var value = url.trim();
    while (value.endsWith('/')) {
      value = value.substring(0, value.length - 1);
    }
    return value;
  }

  bool get isConfigured =>
      baseUrl.isNotEmpty && apiKey.isNotEmpty && model.isNotEmpty;

  String get endpoint => '$baseUrl/chat/completions';

  Options get _options => Options(
    headers: {
      'Authorization': 'Bearer $apiKey',
      'Content-Type': 'application/json',
    },
    // 避免 AccountManager 把 B 站 Cookie 附加到第三方 AI 接口
    extra: const {'account': NoAccount()},
    // 长视频总结耗时较长，覆盖全局 10s 的接收超时
    receiveTimeout: const Duration(minutes: 3),
    sendTimeout: const Duration(seconds: 30),
  );

  Future<AiChatResult> chat({
    required List<AiMessage> messages,
    double temperature = 0.3,
    int? maxTokens,
  }) async {
    if (!isConfigured) {
      throw const AiApiException('请先在设置中填写 AI 接口地址、API Key 与模型');
    }
    try {
      final res = await Request.dio.post(
        endpoint,
        data: {
          'model': model,
          'messages': [for (final message in messages) message.toJson()],
          'temperature': temperature,
          'stream': false,
          'max_tokens': ?maxTokens,
        },
        options: _options,
      );
      final content = _contentOf(res.data);
      if (content != null) {
        return AiChatResult(
          content: content,
          usage: _usageOf(res.data),
        );
      }
      throw AiApiException(
        _messageOf(res.data) ?? 'AI 接口返回内容为空',
        statusCode: res.statusCode,
      );
    } on DioException catch (e) {
      throw AiApiException(
        _dioMessage(e),
        statusCode: e.response?.statusCode,
      );
    }
  }

  /// 获取接口支持的模型列表（OpenAI 兼容的 `/models`）。
  Future<List<String>> listModels() async {
    if (baseUrl.isEmpty || apiKey.isEmpty) {
      throw const AiApiException('请先填写接口地址与 API Key');
    }
    try {
      final res = await Request.dio.get(
        '$baseUrl/models',
        options: _options,
      );
      final data = res.data;
      final models = parseModels(data);
      if (models.isNotEmpty) return models;
      throw const AiApiException('接口未返回可用模型，请手动填写');
    } on DioException catch (e) {
      throw AiApiException(
        _dioMessage(e),
        statusCode: e.response?.statusCode,
      );
    }
  }

  /// 解析 OpenAI 兼容的 `/models` 响应。
  static List<String> parseModels(Object? data) {
    if (data is! Map) return const [];
    final list = data['data'];
    if (list is! List) return const [];
    final ids = <String>{};
    for (final item in list) {
      if (item is Map) {
        final id = item['id'];
        if (id is String && id.trim().isNotEmpty) ids.add(id.trim());
      }
    }
    return ids.toList()..sort();
  }

  /// 发送一条最小化请求，验证接口地址、Key 与模型是否可用。
  Future<void> test() async {
    if (!isConfigured) {
      throw const AiApiException('请先填写接口地址、API Key 与模型');
    }
    try {
      await Request.dio.post(
        endpoint,
        data: {
          'model': model,
          'messages': [
            const AiMessage.user('ping').toJson(),
          ],
          'max_tokens': 1,
          'temperature': 0.0,
          'stream': false,
        },
        options: _options,
      );
    } on DioException catch (e) {
      throw AiApiException(
        _dioMessage(e),
        statusCode: e.response?.statusCode,
      );
    }
  }

  String? _contentOf(Object? data) {
    if (data is! Map) return null;
    final choices = data['choices'];
    if (choices is! List || choices.isEmpty) return null;
    final message = (choices.first as Map)['message'];
    if (message is! Map) return null;
    final content = message['content'];
    if (content is String && content.trim().isNotEmpty) {
      return content.trim();
    }
    return null;
  }

  String? _messageOf(Object? data) {
    if (data is! Map) return null;
    final error = data['error'];
    if (error is Map) {
      final message = error['message'];
      if (message is String && message.isNotEmpty) return message;
    }
    final message = data['message'];
    if (message is String && message.isNotEmpty) return message;
    return null;
  }

  AiUsage _usageOf(Object? data) {
    if (data is! Map) return const AiUsage();
    final usage = data['usage'];
    if (usage is! Map) return const AiUsage();
    return AiUsage(
      promptTokens: (usage['prompt_tokens'] as num?)?.toInt() ?? 0,
      completionTokens: (usage['completion_tokens'] as num?)?.toInt() ?? 0,
    );
  }

  String _dioMessage(DioException error) {
    final data = error.response?.data;
    final message = _messageOf(data);
    if (message != null) return message;
    if (data is String && data.trim().isNotEmpty) {
      final text = data.trim();
      return text.length > 200 ? text.substring(0, 200) : text;
    }
    return switch (error.response?.statusCode) {
      401 => 'API Key 无效或已过期（401）',
      403 => '没有访问权限（403）',
      404 => '接口地址不存在（404），请检查地址是否包含 /v1',
      429 => '请求过于频繁或额度不足（429）',
      _ => switch (error.type) {
        DioExceptionType.connectionTimeout => '连接超时，请检查网络',
        DioExceptionType.receiveTimeout => '响应超时，模型可能仍在生成，请稍后重试',
        DioExceptionType.sendTimeout => '发送超时，请检查网络',
        DioExceptionType.connectionError => '无法连接接口地址，请检查网络或地址',
        DioExceptionType.badCertificate => '证书校验失败',
        DioExceptionType.cancel => '请求已取消',
        _ => '请求失败：${error.message ?? '未知错误'}',
      },
    };
  }
}
