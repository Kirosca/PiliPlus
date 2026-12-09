import 'dart:ui' as ui;

import 'package:PiliPlus/pages/video/ai_summary/widgets/ai_frame_image.dart';
import 'package:PiliPlus/pages/video/ai_summary/widgets/ai_markdown_view.dart';
import 'package:PiliPlus/pages/video/controller.dart';
import 'package:PiliPlus/services/ai/ai_provider.dart';
import 'package:PiliPlus/services/ai/ai_summary_cache.dart';
import 'package:PiliPlus/services/ai/ai_summary_history.dart';
import 'package:PiliPlus/services/ai/ai_summary_service.dart';
import 'package:PiliPlus/services/ai/ai_usage.dart';
import 'package:PiliPlus/services/ai/transcript.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:flutter/services.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

class AiSummaryPanel extends StatefulWidget {
  const AiSummaryPanel({super.key, required this.heroTag});

  final String heroTag;

  @override
  State<AiSummaryPanel> createState() => _AiSummaryPanelState();
}

class _AiSummaryPanelState extends State<AiSummaryPanel>
    with AutomaticKeepAliveClientMixin {
  late final VideoDetailController _videoCtr = Get.find<VideoDetailController>(
    tag: widget.heroTag,
  );

  bool _loading = false;
  bool _needConfig = false;
  _IdleKind? _idle;
  String? _error;
  String? _content;
  String _stage = '';
  String _modelLabel = '';
  bool _fromCache = false;
  bool _noSubtitle = false;
  bool _transcriptRetried = false;
  AiUsage _usage = const AiUsage();
  int _generatedAt = 0;

  Set<String> get _formats => Pref.aiSummaryFormats
      .split(',')
      .where((element) => element.isNotEmpty)
      .toSet();

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _cidWorker = ever<int>(_videoCtr.cid, (_) {
      if (!mounted) return;
      setState(() {
        _content = null;
        _error = null;
        _noSubtitle = false;
        _fromCache = false;
        _loading = false;
        _idle = null;
        _transcriptRetried = false;
      });
      _bootstrap(switched: true);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _bootstrap();
    });
  }

  late final Worker _cidWorker;

  /// 进入面板时的初始行为：优先展示缓存；无缓存时根据设置决定自动生成还是等待点击。
  void _bootstrap({bool switched = false}) {
    if (!Pref.aiSummaryConfigured) {
      if (mounted) setState(() => _needConfig = true);
      return;
    }
    final cached = _cachedEntry();
    if (cached != null) {
      _applyCached(cached);
      return;
    }
    if (Pref.aiSummaryAutoGenerate) {
      _load();
    } else if (mounted) {
      setState(
        () => _idle = switched ? _IdleKind.switched : _IdleKind.manual,
      );
    }
  }

  AiSummaryCacheEntry? _cachedEntry() => AiSummaryCache.read(
    bvid: _videoCtr.bvid,
    cid: _videoCtr.cid.value,
    model: Pref.aiSummaryModel,
    style: Pref.aiSummaryStyle,
    formats: _formats,
  );

  void _applyCached(AiSummaryCacheEntry cached) {
    if (!mounted) return;
    setState(() {
      _content = cached.content;
      _modelLabel = cached.model;
      _generatedAt = cached.createdAt;
      _fromCache = true;
      _loading = false;
      _error = null;
      _noSubtitle = false;
      _idle = null;
      _needConfig = false;
      _usage = AiUsage(
        promptTokens: cached.promptTokens,
        completionTokens: cached.completionTokens,
      );
    });
  }

  @override
  void dispose() {
    _cidWorker.dispose();
    super.dispose();
  }

  Future<void> _waitForSubtitles() async {
    if (_videoCtr.subtitles.isNotEmpty) return;
    final deadline = DateTime.now().add(const Duration(milliseconds: 3000));
    while (mounted &&
        _videoCtr.subtitles.isEmpty &&
        DateTime.now().isBefore(deadline)) {
      await Future.delayed(const Duration(milliseconds: 150));
    }
  }

  Future<void> _load({
    bool force = false,
    bool waitForSubtitles = true,
  }) async {
    if (_loading) return;
    if (!Pref.aiSummaryConfigured) {
      if (mounted) setState(() => _needConfig = true);
      return;
    }

    final bvid = _videoCtr.bvid;
    final cid = _videoCtr.cid.value;
    final model = Pref.aiSummaryModel;
    final style = Pref.aiSummaryStyle;
    final formats = _formats;

    setState(() {
      _loading = true;
      _needConfig = false;
      _error = null;
      _noSubtitle = false;
      _stage = '正在获取字幕';
      if (force) {
        _content = null;
        _fromCache = false;
        _usage = const AiUsage();
      }
    });

    if (!force) {
      final cached = _cachedEntry();
      if (cached != null) {
        _applyCached(cached);
        return;
      }
    }

    if (waitForSubtitles) {
      await _waitForSubtitles();
    }

    try {
      final detail = _videoCtr.ugcIntroCtr.videoDetail.value;
      final title = detail.title ?? '';
      final upName = detail.owner?.name ?? '';
      final service = AiSummaryService(
        provider: AiProvider(
          baseUrl: Pref.aiSummaryBaseUrl,
          apiKey: Pref.aiSummaryApiKey,
          model: model,
        ),
      );
      final result = await service.generate(
        bvid: bvid,
        cid: cid,
        title: title,
        upName: upName,
        style: style,
        formats: formats,
        subtitles: _videoCtr.subtitles,
        onProgress: (progress) {
          if (mounted && _videoCtr.cid.value == cid) {
            setState(() => _stage = progress.stage);
          }
        },
      );
      if (!mounted) return;
      // 生成期间切换了分P，丢弃旧结果
      if (_videoCtr.cid.value != cid) {
        setState(() => _loading = false);
        return;
      }
      _transcriptRetried = false;
      final content = result.content;
      final createdAt = DateTime.now().millisecondsSinceEpoch;
      await AiSummaryCache.write(
        bvid: bvid,
        cid: cid,
        model: model,
        style: style,
        formats: formats,
        content: content,
        createdAt: createdAt,
        promptTokens: result.usage.promptTokens,
        completionTokens: result.usage.completionTokens,
      );
      await AiSummaryHistory.put(
        AiSummaryHistoryEntry(
          bvid: bvid,
          cid: cid,
          title: title,
          upName: upName,
          cover: _videoCtr.cover.value,
          model: model,
          style: style,
          createdAt: createdAt,
          promptTokens: result.usage.promptTokens,
          completionTokens: result.usage.completionTokens,
          cacheKey: AiSummaryCache.buildKey(
            bvid: bvid,
            cid: cid,
            model: model,
            style: style,
            formats: formats,
          ),
        ),
      );
      if (!mounted) return;
      setState(() {
        _content = content;
        _modelLabel = model;
        _generatedAt = createdAt;
        _fromCache = false;
        _usage = result.usage;
        _loading = false;
      });
    } on AiTranscriptException catch (e) {
      if (!mounted || _videoCtr.cid.value != cid) return;
      // 字幕可能还在加载：自动重试一次
      if (!_transcriptRetried && !e.message.contains('登录')) {
        _transcriptRetried = true;
        setState(() => _stage = '字幕仍在加载，正在重试');
        await Future.delayed(const Duration(milliseconds: 900));
        if (!mounted || _videoCtr.cid.value != cid) return;
        setState(() => _loading = false);
        _load(force: true, waitForSubtitles: false);
        return;
      }
      setState(() {
        _error = e.message;
        _noSubtitle = true;
        _loading = false;
      });
    } on AiApiException catch (e) {
      if (mounted && _videoCtr.cid.value == cid) {
        setState(() {
          _error = e.message;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted && _videoCtr.cid.value == cid) {
        setState(() {
          _error = '生成失败：$e';
          _loading = false;
        });
      }
    }
  }

  void _seekTo(int seconds) {
    try {
      final controller = _videoCtr.plPlayerController;
      final shouldPlay = !controller.playerStatus.isPlaying;
      controller.seekTo(Duration(seconds: seconds));
      if (shouldPlay) controller.play();
    } catch (_) {}
  }

  /// 从当前播放器截取指定时间点的高清画面（会临时跳转并恢复进度）。
  Future<Uint8List?> _captureFrame(int seconds) async {
    final vp = _videoCtr.plPlayerController.videoPlayerController;
    if (vp == null) return null;
    final oldPosition = vp.state.position;
    final wasPlaying = vp.state.playing;
    try {
      if (wasPlaying) await vp.pause();
      await vp.seek(Duration(seconds: seconds));
      final deadline = DateTime.now().add(const Duration(seconds: 2));
      while (DateTime.now().isBefore(deadline)) {
        final delta = vp.state.position.inMilliseconds - seconds * 1000;
        if (delta.abs() < 500 && !vp.state.buffering) break;
        await Future.delayed(const Duration(milliseconds: 80));
      }
      // 等一帧渲染完成，避免截到黑屏
      await Future.delayed(const Duration(milliseconds: 120));
      final image = await vp.screenshot();
      if (image == null) return null;
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      return data?.buffer.asUint8List();
    } catch (_) {
      return null;
    } finally {
      try {
        await vp.seek(oldPosition);
        if (wasPlaying) await vp.play();
      } catch (_) {}
    }
  }

  void _backToIntro() {
    try {
      _videoCtr.tabCtr.index = 0;
    } catch (_) {}
  }

  Future<void> _copy() async {
    final content = _content;
    if (content == null) return;
    await Clipboard.setData(ClipboardData(text: content));
    SmartDialog.showToast('已复制总结内容');
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final theme = Theme.of(context);
    if (_needConfig) {
      return _buildNotice(
        theme,
        icon: Icons.key_outlined,
        title: '未配置 AI 接口',
        desc: '在设置中填写 DeepSeek 等 OpenAI 兼容接口的地址、API Key 与模型后即可使用。',
        primaryText: '前往设置',
        onPrimary: () async {
          await Get.toNamed('/aiSummarySetting');
          if (mounted) _load();
        },
      );
    }
    if (_idle != null) {
      final switched = _idle == _IdleKind.switched;
      return _buildNotice(
        theme,
        icon: Icons.auto_awesome_outlined,
        title: switched ? '视频已切换' : '尚未生成总结',
        desc: switched
            ? '当前分P还没有总结，点击下方按钮使用你配置的 AI 接口生成。'
            : '点击下方按钮，使用你配置的 AI 接口总结本视频字幕。',
        primaryText: '生成总结',
        onPrimary: () {
          setState(() => _idle = null);
          _load(force: true);
        },
      );
    }
    if (_loading || (_content == null && _error == null)) {
      return _buildLoading(theme);
    }
    final error = _error;
    if (error != null) {
      return _buildNotice(
        theme,
        icon: Icons.error_outline,
        title: '生成失败',
        desc: error,
        primaryText: '重试',
        onPrimary: () => _load(force: true),
        secondaryText: _noSubtitle ? '返回简介' : '检查设置',
        onSecondary: _noSubtitle
            ? _backToIntro
            : () async {
                await Get.toNamed('/aiSummarySetting');
                if (mounted) _load(force: true);
              },
      );
    }
    return _buildContent(theme);
  }

  Widget _buildContent(ThemeData theme) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 2, 4, 2),
          child: Row(
            children: [
              Icon(
                Icons.auto_awesome,
                size: 15,
                color: theme.colorScheme.primary,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  _fromCache ? 'AI 总结 · 本地缓存' : 'AI 总结',
                  style: TextStyle(
                    fontSize: 13,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
              IconButton(
                tooltip: '复制',
                visualDensity: VisualDensity.compact,
                onPressed: _copy,
                icon: const Icon(Icons.copy_all_outlined, size: 17),
              ),
              IconButton(
                tooltip: '重新生成',
                visualDensity: VisualDensity.compact,
                onPressed: () => _load(force: true),
                icon: const Icon(Icons.refresh, size: 18),
              ),
            ],
          ),
        ),
        Expanded(
          child: SelectionArea(
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(
                14,
                2,
                14,
                20 + MediaQuery.viewPaddingOf(context).bottom,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  AiMarkdownView(
                    data: _content!,
                    onSeek: _seekTo,
                    frameBuilder: (seconds) => AiFrameImage(
                      bvid: _videoCtr.bvid,
                      cid: _videoCtr.cid.value,
                      seconds: seconds,
                      onSeek: _seekTo,
                      onCaptureHd: _captureFrame,
                    ),
                  ),
                  const SizedBox(height: 18),
                  Text(
                    '由 ${_modelLabel.isEmpty ? Pref.aiSummaryModel : _modelLabel} 生成'
                    ' · ${_formatTime(_generatedAt)}\n$_usageLine\n内容由 AI 生成，仅供参考',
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
      ],
    );
  }

  String get _usageLine {
    if (_fromCache) {
      return _usage.isEmpty
          ? '缓存命中，未重新消耗 token'
          : '缓存命中 · 上次消耗 ${formatTokenCount(_usage.totalTokens)}';
    }
    if (_usage.isEmpty) return 'token 用量未返回';
    return '本次 ${formatTokenCount(_usage.totalTokens)}'
        '（输入 ${_usage.promptTokens} / 输出 ${_usage.completionTokens}）';
  }

  Widget _buildLoading(ThemeData theme) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(
              width: 26,
              height: 26,
              child: CircularProgressIndicator(strokeWidth: 2.4),
            ),
            const SizedBox(height: 16),
            Text(
              _stage.isEmpty ? '正在准备' : _stage,
              style: TextStyle(
                fontSize: 13.5,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              '首次生成可能需要 10–30 秒，请勿离开当前页面',
              style: TextStyle(
                fontSize: 11.5,
                color: theme.colorScheme.outline,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildNotice(
    ThemeData theme, {
    required IconData icon,
    required String title,
    required String desc,
    String? primaryText,
    VoidCallback? onPrimary,
    String? secondaryText,
    VoidCallback? onSecondary,
  }) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 40, color: theme.colorScheme.outline),
            const SizedBox(height: 14),
            Text(
              title,
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              desc,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12.5,
                height: 1.55,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            if (primaryText != null) ...[
              const SizedBox(height: 18),
              FilledButton.tonal(
                onPressed: onPrimary,
                child: Text(primaryText),
              ),
            ],
            if (secondaryText != null) ...[
              const SizedBox(height: 4),
              TextButton(
                onPressed: onSecondary,
                child: Text(secondaryText),
              ),
            ],
          ],
        ),
      ),
    );
  }

  String _formatTime(int milliseconds) {
    if (milliseconds <= 0) return '刚刚';
    final time = DateTime.fromMillisecondsSinceEpoch(milliseconds);
    String two(int value) => value.toString().padLeft(2, '0');
    return '${time.year}-${two(time.month)}-${two(time.day)} '
        '${two(time.hour)}:${two(time.minute)}';
  }
}

enum _IdleKind { manual, switched }
