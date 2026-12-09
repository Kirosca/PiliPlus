/// 常见 OpenAI 兼容服务商的预设。
///
/// 选择预设只会填充接口地址与默认模型，不会改动已填写的 API Key。
class AiProviderPreset {
  const AiProviderPreset({
    required this.id,
    required this.label,
    required this.baseUrl,
    required this.model,
  });

  final String id;
  final String label;
  final String baseUrl;
  final String model;
}

abstract final class AiPresets {
  static const List<AiProviderPreset> all = [
    AiProviderPreset(
      id: 'deepseek',
      label: 'DeepSeek',
      baseUrl: 'https://api.deepseek.com/v1',
      model: 'deepseek-chat',
    ),
    AiProviderPreset(
      id: 'siliconflow',
      label: '硅基流动',
      baseUrl: 'https://api.siliconflow.cn/v1',
      model: 'deepseek-ai/DeepSeek-V3',
    ),
    AiProviderPreset(
      id: 'moonshot',
      label: 'Kimi',
      baseUrl: 'https://api.moonshot.cn/v1',
      model: 'moonshot-v1-8k',
    ),
    AiProviderPreset(
      id: 'qwen',
      label: '通义千问',
      baseUrl: 'https://dashscope.aliyuncs.com/compatible-mode/v1',
      model: 'qwen-plus',
    ),
    AiProviderPreset(
      id: 'zhipu',
      label: '智谱',
      baseUrl: 'https://open.bigmodel.cn/api/paas/v4',
      model: 'glm-4-flash',
    ),
    AiProviderPreset(
      id: 'openai',
      label: 'OpenAI',
      baseUrl: 'https://api.openai.com/v1',
      model: 'gpt-4o-mini',
    ),
    AiProviderPreset(
      id: 'ollama',
      label: 'Ollama',
      baseUrl: 'http://localhost:11434/v1',
      model: 'llama3.1',
    ),
  ];

  /// 根据当前接口地址反查预设，用于高亮选中项。
  static AiProviderPreset? match(String baseUrl) {
    var url = baseUrl.trim();
    while (url.endsWith('/')) {
      url = url.substring(0, url.length - 1);
    }
    for (final preset in all) {
      if (preset.baseUrl == url) return preset;
    }
    return null;
  }
}
