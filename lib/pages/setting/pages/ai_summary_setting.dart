import 'package:PiliPlus/common/widgets/scaffold/simple_scaffold.dart';
import 'package:PiliPlus/common/widgets/view_safe_area.dart';
import 'package:PiliPlus/services/ai/ai_provider.dart';
import 'package:PiliPlus/services/ai/ai_summary_history.dart';
import 'package:PiliPlus/services/ai/ai_usage.dart';
import 'package:PiliPlus/services/ai/prompt.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

class AiSummarySettingPage extends StatefulWidget {
  const AiSummarySettingPage({super.key});

  @override
  State<AiSummarySettingPage> createState() => _AiSummarySettingPageState();
}

class _AiSummarySettingPageState extends State<AiSummarySettingPage> {
  late final TextEditingController _baseUrl = TextEditingController(
    text: Pref.aiSummaryBaseUrl,
  );
  late final TextEditingController _apiKey = TextEditingController(
    text: Pref.aiSummaryApiKey,
  );
  late final TextEditingController _model = TextEditingController(
    text: Pref.aiSummaryModel,
  );
  late String _style = Pref.aiSummaryStyle;
  late final Set<String> _formats = Pref.aiSummaryFormats
      .split(',')
      .where((element) => element.isNotEmpty)
      .toSet();
  late bool _showOnVideo = Pref.showVideoAiSummary;
  late bool _defaultTab = Pref.aiSummaryDefaultTab;
  late bool _autoGenerate = Pref.aiSummaryAutoGenerate;
  bool _obscure = true;
  bool _testing = false;
  bool _loadingModels = false;

  @override
  void dispose() {
    _baseUrl.dispose();
    _apiKey.dispose();
    _model.dispose();
    super.dispose();
  }

  void _save(String key, String value) {
    GStorage.setting.put(key, value);
  }

  void _saveFormats() {
    final sorted = _formats.toList()..sort();
    _save(SettingBoxKey.aiSummaryFormats, sorted.join(','));
  }

  Future<void> _test() async {
    if (_testing) return;
    final baseUrl = _baseUrl.text.trim();
    final apiKey = _apiKey.text.trim();
    final model = _model.text.trim();
    if (baseUrl.isEmpty || apiKey.isEmpty || model.isEmpty) {
      SmartDialog.showToast('请先填写接口地址、API Key 与模型');
      return;
    }
    setState(() => _testing = true);
    SmartDialog.showLoading(msg: '正在测试连接');
    try {
      await AiProvider(
        baseUrl: baseUrl,
        apiKey: apiKey,
        model: model,
      ).test();
      SmartDialog.dismiss();
      SmartDialog.showToast('连接成功');
    } catch (e) {
      SmartDialog.dismiss();
      SmartDialog.showToast('连接失败：$e');
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  Future<void> _loadModels() async {
    if (_loadingModels) return;
    final baseUrl = _baseUrl.text.trim();
    final apiKey = _apiKey.text.trim();
    if (baseUrl.isEmpty || apiKey.isEmpty) {
      SmartDialog.showToast('请先填写接口地址与 API Key');
      return;
    }
    setState(() => _loadingModels = true);
    SmartDialog.showLoading(msg: '正在获取模型列表');
    try {
      final models = await AiProvider(
        baseUrl: baseUrl,
        apiKey: apiKey,
        model: _model.text.trim(),
      ).listModels();
      SmartDialog.dismiss();
      if (!mounted) return;
      await showModalBottomSheet(
        context: context,
        useSafeArea: true,
        isScrollControlled: true,
        builder: (context) => _ModelPickerSheet(
          models: models,
          current: _model.text.trim(),
          onSelected: (model) {
            if (!mounted) return;
            setState(() => _model.text = model);
            _save(SettingBoxKey.aiSummaryModel, model);
          },
        ),
      );
    } catch (e) {
      SmartDialog.dismiss();
      SmartDialog.showToast('获取失败：$e');
    } finally {
      if (mounted) setState(() => _loadingModels = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hintStyle = TextStyle(
      fontSize: 12,
      height: 1.5,
      color: theme.colorScheme.onSurfaceVariant,
    );
    const border = OutlineInputBorder(
      borderRadius: BorderRadius.all(Radius.circular(6)),
    );

    return SimpleScaffold(
      appBar: AppBar(title: const Text('AI 视频总结')),
      body: ViewSafeArea(
        child: ListView(
          padding: EdgeInsets.only(
            bottom: MediaQuery.viewPaddingOf(context).bottom + 40,
          ),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
              child: Text(
                '在视频详情页用你自己的 AI 接口总结视频字幕。'
                '仅支持带字幕的投稿视频，番剧与无字幕视频暂不支持。',
                style: hintStyle,
              ),
            ),
            _sectionTitle(theme, '接口配置'),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              child: TextField(
                controller: _baseUrl,
                keyboardType: TextInputType.url,
                autocorrect: false,
                onChanged: (value) =>
                    _save(SettingBoxKey.aiSummaryBaseUrl, value.trim()),
                decoration: const InputDecoration(
                  labelText: '接口地址',
                  helperText: '需包含版本路径，例如 https://api.deepseek.com/v1',
                  border: border,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              child: TextField(
                controller: _apiKey,
                obscureText: _obscure,
                autocorrect: false,
                enableSuggestions: false,
                onChanged: (value) =>
                    _save(SettingBoxKey.aiSummaryApiKey, value.trim()),
                decoration: InputDecoration(
                  labelText: 'API Key',
                  helperText: '仅保存在本机，不会上传到任何服务器',
                  border: border,
                  suffixIcon: IconButton(
                    onPressed: () => setState(() => _obscure = !_obscure),
                    icon: Icon(
                      _obscure
                          ? Icons.visibility_off_outlined
                          : Icons.visibility_outlined,
                      size: 20,
                    ),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              child: TextField(
                controller: _model,
                autocorrect: false,
                onChanged: (value) =>
                    _save(SettingBoxKey.aiSummaryModel, value.trim()),
                decoration: const InputDecoration(
                  labelText: '模型名称',
                  helperText: '例如 deepseek-chat、gpt-4o-mini',
                  border: border,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
              child: Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: _loadingModels ? null : _loadModels,
                  icon: _loadingModels
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.list_alt, size: 18),
                  label: const Text('获取模型列表'),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
              child: Align(
                alignment: Alignment.centerLeft,
                child: FilledButton.tonalIcon(
                  onPressed: _testing ? null : _test,
                  icon: _testing
                      ? const SizedBox(
                          width: 15,
                          height: 15,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.wifi_tethering, size: 18),
                  label: const Text('测试连接'),
                ),
              ),
            ),
            const Divider(height: 28),
            _sectionTitle(theme, '笔记风格'),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  for (final entry in AiPrompt.styleLabels.entries)
                    ChoiceChip(
                      label: Text(entry.value),
                      selected: _style == entry.key,
                      onSelected: (_) {
                        setState(() => _style = entry.key);
                        _save(SettingBoxKey.aiSummaryStyle, entry.key);
                      },
                    ),
                ],
              ),
            ),
            _sectionTitle(theme, '输出内容'),
            for (final entry in AiPrompt.formatLabels.entries)
              CheckboxListTile(
                dense: true,
                contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                value: _formats.contains(entry.key),
                onChanged: (value) {
                  setState(() {
                    if (value == true) {
                      _formats.add(entry.key);
                    } else {
                      _formats.remove(entry.key);
                    }
                  });
                  _saveFormats();
                },
                title: Text(entry.value, style: const TextStyle(fontSize: 14)),
              ),
            const Divider(height: 28),
            _sectionTitle(theme, '页面行为'),
            SwitchListTile(
              dense: true,
              contentPadding: const EdgeInsets.symmetric(horizontal: 16),
              value: _showOnVideo,
              onChanged: (value) {
                setState(() => _showOnVideo = value);
                GStorage.setting.put(SettingBoxKey.showVideoAiSummary, value);
              },
              title: const Text(
                '视频页显示「AI 总结」',
                style: TextStyle(fontSize: 14),
              ),
            ),
            SwitchListTile(
              dense: true,
              contentPadding: const EdgeInsets.symmetric(horizontal: 16),
              value: _defaultTab,
              onChanged: (value) {
                setState(() => _defaultTab = value);
                GStorage.setting.put(SettingBoxKey.aiSummaryDefaultTab, value);
              },
              title: const Text(
                '打开视频时定位到「AI 总结」',
                style: TextStyle(fontSize: 14),
              ),
              subtitle: Text(
                '仅 Tab 型布局生效；无字幕时自动返回简介页',
                style: hintStyle,
              ),
            ),
            SwitchListTile(
              dense: true,
              contentPadding: const EdgeInsets.symmetric(horizontal: 16),
              value: _autoGenerate,
              onChanged: (value) {
                setState(() => _autoGenerate = value);
                GStorage.setting.put(
                  SettingBoxKey.aiSummaryAutoGenerate,
                  value,
                );
              },
              title: const Text(
                '进入后自动开始生成',
                style: TextStyle(fontSize: 14),
              ),
              subtitle: Text(
                '关闭后需点击「生成总结」按钮；命中缓存时仍直接展示',
                style: hintStyle,
              ),
            ),
            const Divider(height: 28),
            _sectionTitle(theme, '数据与隐私'),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: Text(
                '生成总结时，视频字幕文本会发送到你填写的 AI 接口；'
                '章节配图来自 B 站视频快照，不会上传给 AI。'
                '本应用不会上传字幕或密钥到自己的服务器。'
                '总结结果缓存在本机，清理应用数据或点击下方按钮可删除。',
                style: hintStyle,
              ),
            ),
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 16),
              leading: const Icon(Icons.history, size: 20),
              title: const Text(
                'AI 总结记录',
                style: TextStyle(fontSize: 14),
              ),
              subtitle: Text(
                _historySummaryText(),
                style: hintStyle,
              ),
              trailing: const Icon(Icons.chevron_right, size: 20),
              onTap: () async {
                await Get.toNamed('/aiSummaryHistory');
                if (mounted) setState(() {});
              },
            ),
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 16),
              title: const Text(
                '清除本机 AI 总结缓存',
                style: TextStyle(fontSize: 14),
              ),
              onTap: () async {
                await AiSummaryHistory.clearAll();
                if (mounted) setState(() {});
                SmartDialog.showToast('已清除');
              },
            ),
          ],
        ),
      ),
    );
  }

  String _historySummaryText() {
    final count = AiSummaryHistory.count();
    if (count == 0) return '还没有记录';
    final tokens = AiSummaryHistory.totalTokens();
    return tokens > 0
        ? '已保存 $count 条 · 合计 ${formatTokenCount(tokens)}'
        : '已保存 $count 条';
  }

  Widget _sectionTitle(ThemeData theme, String title) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
    child: Text(
      title,
      style: theme.textTheme.titleSmall?.copyWith(
        color: theme.colorScheme.primary,
      ),
    ),
  );
}

class _ModelPickerSheet extends StatefulWidget {
  const _ModelPickerSheet({
    required this.models,
    required this.current,
    required this.onSelected,
  });

  final List<String> models;
  final String current;
  final ValueChanged<String> onSelected;

  @override
  State<_ModelPickerSheet> createState() => _ModelPickerSheetState();
}

class _ModelPickerSheetState extends State<_ModelPickerSheet> {
  final TextEditingController _search = TextEditingController();
  late List<String> _filtered = widget.models;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final media = MediaQuery.of(context);
    return Padding(
      padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
      child: SizedBox(
        height: media.size.height * 0.6,
        child: Column(
          children: [
            const SizedBox(height: 10),
            Container(
              width: 32,
              height: 3,
              decoration: BoxDecoration(
                color: theme.colorScheme.primary,
                borderRadius: BorderRadius.circular(3),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
              child: TextField(
                controller: _search,
                onChanged: (value) {
                  final query = value.trim().toLowerCase();
                  setState(() {
                    _filtered = query.isEmpty
                        ? widget.models
                        : [
                            for (final model in widget.models)
                              if (model.toLowerCase().contains(query)) model,
                          ];
                  });
                },
                decoration: InputDecoration(
                  isDense: true,
                  hintText: '搜索模型',
                  prefixIcon: const Icon(Icons.search, size: 20),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
              ),
            ),
            Expanded(
              child: _filtered.isEmpty
                  ? Center(
                      child: Text(
                        '没有匹配的模型',
                        style: TextStyle(
                          fontSize: 13,
                          color: theme.colorScheme.outline,
                        ),
                      ),
                    )
                  : ListView.builder(
                      itemCount: _filtered.length,
                      itemBuilder: (context, index) {
                        final model = _filtered[index];
                        final selected = model == widget.current;
                        return ListTile(
                          dense: true,
                          title: Text(
                            model,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          trailing: selected
                              ? Icon(
                                  Icons.check,
                                  size: 18,
                                  color: theme.colorScheme.primary,
                                )
                              : null,
                          onTap: () {
                            widget.onSelected(model);
                            Navigator.of(context).pop();
                          },
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
