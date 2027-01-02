import 'dart:io' show Platform;

import 'package:PiliPlus/build_config.dart';
import 'package:PiliPlus/common/constants.dart';
import 'package:PiliPlus/http/api.dart';
import 'package:PiliPlus/http/browser_ua.dart';
import 'package:PiliPlus/http/init.dart';
import 'package:PiliPlus/utils/accounts/account.dart';
import 'package:PiliPlus/utils/page_utils.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:material_ui/material_ui.dart';

typedef BiliUpdateDownloadTarget = ({String label, String? ext, String? arch});

class _ParsedReleaseVersion implements Comparable<_ParsedReleaseVersion> {
  final List<int> core;
  final List<int> customRev;
  final String? prerelease;

  const _ParsedReleaseVersion({
    required this.core,
    this.customRev = const [],
    this.prerelease,
  });

  static final RegExp _versionRe = RegExp(
    r'^[vV]?(\d+(?:\.\d+)*)(?:-([vV](\d+(?:\.\d+)*)))?(?:-([A-Za-z0-9][A-Za-z0-9.\-]*))?(?:\+.*)?$',
  );
  static final RegExp _gitHashRe = RegExp(r'^[0-9a-fA-F]{7,40}$');
  static final RegExp _partTokenRe = RegExp(r'(\d+)|([A-Za-z]+)');

  static _ParsedReleaseVersion? tryParse(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final match = _versionRe.firstMatch(trimmed);
    if (match == null) return null;

    final core = match
        .group(1)!
        .split('.')
        .map(int.parse)
        .toList(growable: false);
    final customRevRaw = match.group(3);
    final customRev = customRevRaw == null
        ? const <int>[]
        : customRevRaw.split('.').map(int.parse).toList(growable: false);

    final suffix = match.group(4);
    final prerelease = (suffix == null || _gitHashRe.hasMatch(suffix))
        ? null
        : suffix;

    return _ParsedReleaseVersion(
      core: core,
      customRev: customRev,
      prerelease: prerelease,
    );
  }

  static int compareIntLists(List<int> a, List<int> b) {
    final len = a.length > b.length ? a.length : b.length;
    for (int i = 0; i < len; i++) {
      final av = i < a.length ? a[i] : 0;
      final bv = i < b.length ? b[i] : 0;
      if (av != bv) return av.compareTo(bv);
    }
    return 0;
  }

  static int _comparePrerelease(String a, String b) {
    final aTokens = _partTokenRe
        .allMatches(a)
        .map((m) => m.group(0)!)
        .toList(growable: false);
    final bTokens = _partTokenRe
        .allMatches(b)
        .map((m) => m.group(0)!)
        .toList(growable: false);
    final len = aTokens.length < bTokens.length
        ? aTokens.length
        : bTokens.length;
    for (int i = 0; i < len; i++) {
      final at = aTokens[i];
      final bt = bTokens[i];
      final an = int.tryParse(at);
      final bn = int.tryParse(bt);
      if (an != null && bn != null) {
        if (an != bn) return an.compareTo(bn);
      } else {
        final cmp = at.toLowerCase().compareTo(bt.toLowerCase());
        if (cmp != 0) return cmp;
      }
    }
    return aTokens.length.compareTo(bTokens.length);
  }

  @override
  int compareTo(_ParsedReleaseVersion other) {
    final coreCmp = compareIntLists(core, other.core);
    if (coreCmp != 0) return coreCmp;

    final revCmp = compareIntLists(customRev, other.customRev);
    if (revCmp != 0) return revCmp;

    if (prerelease == null && other.prerelease == null) return 0;
    if (prerelease == null) return 1;
    if (other.prerelease == null) return -1;
    return _comparePrerelease(prerelease!, other.prerelease!);
  }
}

abstract final class BiliUpdate {
  /// 构建时间回退比对时的编译耗时缓冲（30 分钟），避免 CI 编译早于 Release 创建引发装完即弹窗死循环
  static const int buildTimeSafetyBufferSeconds = 30 * 60;

  /// 比对两个版本/标签字符串：返回正数表示 [a] 新于 [b]，负数表示旧于，0 表示一致；无法解析时返回 null
  static int? compareVersionTags(String a, String b) {
    final parsedA = _ParsedReleaseVersion.tryParse(a);
    final parsedB = _ParsedReleaseVersion.tryParse(b);
    if (parsedA == null || parsedB == null) return null;
    return parsedA.compareTo(parsedB);
  }

  /// 三层版本更新判定策略：
  /// 1. 若构建时注入了 `pili.tag`（[currentReleaseTag]），与远端 `tag_name` 精确比对或语义/修订号比对；
  /// 2. 若未注入标签但可解析 [currentVersionName] 与远端核心版本号，核心版本不同直接得出结论；
  /// 3. 同核心版本且无标签，或标签不可解析时，回退 `buildTime` 比对并附带 30 分钟 CI 编译耗时缓冲。
  static bool hasNewerRelease(
    Map<dynamic, dynamic> releaseData, {
    String currentReleaseTag = BuildConfig.releaseTag,
    String currentVersionName = BuildConfig.versionName,
    int currentBuildTime = BuildConfig.buildTime,
  }) {
    final latestTag = (releaseData['tag_name'] as String?)?.trim() ?? '';
    final normalizedCurrentTag = currentReleaseTag.trim();

    if (normalizedCurrentTag.isNotEmpty && latestTag.isNotEmpty) {
      if (normalizedCurrentTag.toLowerCase() == latestTag.toLowerCase()) {
        return false;
      }
      final cmp = compareVersionTags(latestTag, normalizedCurrentTag);
      if (cmp != null) {
        return cmp > 0;
      }
    }

    if (latestTag.isNotEmpty && currentVersionName.trim().isNotEmpty) {
      final latestParsed = _ParsedReleaseVersion.tryParse(latestTag);
      final currentParsed = _ParsedReleaseVersion.tryParse(currentVersionName);
      if (latestParsed != null && currentParsed != null) {
        final coreCmp = _ParsedReleaseVersion.compareIntLists(
          latestParsed.core,
          currentParsed.core,
        );
        if (coreCmp != 0) {
          return coreCmp > 0;
        }
      }
    }

    final rawTime = (releaseData['created_at'] ?? releaseData['published_at'])
        ?.toString()
        .trim();
    if (rawTime == null || rawTime.isEmpty) {
      return false;
    }
    final parsedTime = DateTime.tryParse(rawTime);
    if (parsedTime == null) {
      return false;
    }
    final latestSeconds = parsedTime.millisecondsSinceEpoch ~/ 1000;
    if (currentBuildTime <= 0) {
      return latestSeconds > 0;
    }
    return currentBuildTime + buildTimeSafetyBufferSeconds < latestSeconds;
  }

  /// 从 Dart VM `Platform.version` 解析当前运行架构（`arm64` / `x86_64`）
  static String? detectCurrentArch([String? dartVersion]) {
    final raw = (dartVersion ?? Platform.version).toLowerCase();
    if (raw.contains('arm64') || raw.contains('aarch64')) {
      return 'arm64';
    }
    if (raw.contains('x64') ||
        raw.contains('x86_64') ||
        raw.contains('amd64')) {
      return 'x86_64';
    }
    return null;
  }

  // 检查更新
  static Future<void> checkUpdate([bool isAuto = true]) async {
    if (kDebugMode) return;
    SmartDialog.dismiss();
    try {
      final res = await Request().get(
        Api.latestApp,
        options: Options(
          headers: {'user-agent': BrowserUa.mob},
          extra: {'account': const NoAccount()},
        ),
      );
      if (res.data is! List || (res.data as List).isEmpty) {
        if (!isAuto) {
          SmartDialog.showToast('检查更新失败，GitHub接口未返回数据，请检查网络');
        }
        return;
      }
      final releases = (res.data as List).whereType<Map>().where(
        (e) => e['draft'] != true && e['prerelease'] != true,
      );
      if (releases.isEmpty) {
        if (!isAuto) {
          SmartDialog.showToast('已是最新版本');
        }
        return;
      }
      final data = releases.first;
      if (!hasNewerRelease(data)) {
        if (!isAuto) {
          SmartDialog.showToast('已是最新版本');
        }
      } else {
        _showDialog(data, isAuto: isAuto);
      }
    } catch (e) {
      if (kDebugMode) debugPrint('failed to check update: $e');
      if (!isAuto) {
        SmartDialog.showToast('检查更新失败，请检查网络连接');
      }
    }
  }

  // 模拟新版本弹窗（功能预览，长按版本号触发）
  static void showTestUpdateDialog() {
    final Map<String, dynamic> testData = {
      'tag_name': 'v0.0.0-preview',
      'name': '更新弹窗预览',
      'created_at': '2026-12-30T00:00:00Z',
      'body': '这是一段更新弹窗样式预览，用于查看标题、更新说明与按钮排版效果。',
      'assets': const <Map<String, dynamic>>[],
    };

    _showDialog(
      testData,
      isAuto: true,
      isPreview: true,
      title: '🎉 发现新版本（预览）',
    );
  }

  // 显示更新弹窗
  static void _showDialog(
    Map data, {
    bool isAuto = false,
    bool isPreview = false,
    String? title,
  }) {
    SmartDialog.show(
      animationType: SmartAnimationType.centerFade_otherSlide,
      builder: (context) {
        final colorScheme = ColorScheme.of(context);
        final rawBody = (data['body'] as String?) ?? '';
        final tagName = (data['tag_name'] as String?) ?? '';
        final releaseName = (data['name'] as String?) ?? '';

        return AlertDialog(
          title: Text(title ?? '🎉 发现新版本 '),
          content: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * 0.65,
            ),
            child: SizedBox(
              width: double.maxFinite,
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // 版本号与标题
                    if (tagName.isNotEmpty) ...[
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: colorScheme.primaryContainer,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              tagName,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.bold,
                                color: colorScheme.onPrimaryContainer,
                              ),
                            ),
                          ),
                          if (releaseName.isNotEmpty &&
                              releaseName != tagName) ...[
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                releaseName,
                                style: const TextStyle(
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.w600,
                                ),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 10),
                    ],

                    // Markdown 渲染更新说明
                    _buildMarkdownBody(rawBody, colorScheme),

                    const SizedBox(height: 8),
                    TextButton(
                      onPressed: () {
                        final commitish = (data['target_commitish'] as String?)
                            ?.trim();
                        final branch =
                            (commitish != null && commitish.isNotEmpty)
                            ? commitish
                            : 'main';
                        PageUtils.launchURL(
                          '${Constants.sourceCodeUrl}/commits/$branch',
                        );
                      },
                      child: Text(
                        "点击查看完整更新(commit)内容",
                        style: TextStyle(color: colorScheme.primary),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          actionsPadding: const EdgeInsets.only(
            left: 16,
            right: 16,
            bottom: 10,
            top: 4,
          ),
          actions: [
            Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final target in buildDownloadTargets(
                      data,
                      operatingSystem: Platform.operatingSystem,
                      currentArch: detectCurrentArch(),
                      isPreview: isPreview,
                    ))
                      FilledButton.tonalIcon(
                        onPressed: () => onDownload(
                          data,
                          ext: target.ext,
                          arch: target.arch,
                        ),
                        icon: const Icon(FontAwesomeIcons.github, size: 16),
                        label: Text(target.label),
                      ),
                    FilledButton.tonalIcon(
                      onPressed: () {
                        SmartDialog.dismiss();
                        PageUtils.launchURL(Constants.giteeReleasesUrl);
                      },
                      icon: const Icon(FontAwesomeIcons.git, size: 16),
                      label: const Text('Gitee'),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    if (isAuto) ...[
                      TextButton(
                        onPressed: () {
                          SmartDialog.dismiss();
                          if (isPreview) {
                            SmartDialog.showToast('预览提示：已模拟点击「不再提醒」');
                          } else {
                            GStorage.setting.put(
                              SettingBoxKey.autoUpdate,
                              false,
                            );
                          }
                        },
                        child: Text(
                          '不再提醒',
                          style: TextStyle(color: colorScheme.outline),
                        ),
                      ),
                      const SizedBox(width: 8),
                    ],
                    TextButton(
                      onPressed: SmartDialog.dismiss,
                      child: Text(
                        '取消',
                        style: TextStyle(color: colorScheme.outline),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ],
        );
      },
    );
  }

  // 解析并渲染 Markdown 内容
  static Widget _buildMarkdownBody(String rawBody, ColorScheme colorScheme) {
    if (rawBody.trim().isEmpty) return const SizedBox.shrink();

    final List<Widget> widgets = [];
    final lines = rawBody.split('\n');
    bool lastWasEmpty = false;

    for (int i = 0; i < lines.length; i++) {
      final rawLine = lines[i];
      final trimmed = rawLine.trim();

      if (trimmed.isEmpty) {
        if (!lastWasEmpty) {
          widgets.add(const SizedBox(height: 6));
          lastWasEmpty = true;
        }
        continue;
      }
      lastWasEmpty = false;

      // H4
      if (trimmed.startsWith('#### ')) {
        final text = trimmed.substring(5);
        widgets.add(
          Padding(
            padding: const EdgeInsets.only(top: 10, bottom: 4),
            child: Text(
              text,
              style: TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.bold,
                color: colorScheme.onSurface,
              ),
            ),
          ),
        );
        continue;
      }

      // H3
      if (trimmed.startsWith('### ')) {
        final text = trimmed.substring(4);
        widgets.add(
          Padding(
            padding: const EdgeInsets.only(top: 12, bottom: 6),
            child: Text(
              text,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.bold,
                color: colorScheme.primary,
              ),
            ),
          ),
        );
        continue;
      }

      // H1 & H2
      if (trimmed.startsWith('## ') || trimmed.startsWith('# ')) {
        final text = trimmed.replaceFirst(RegExp(r'^#+\s*'), '');
        widgets.add(
          Padding(
            padding: const EdgeInsets.only(top: 14, bottom: 6),
            child: Text(
              text,
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.bold,
                color: colorScheme.primary,
              ),
            ),
          ),
        );
        continue;
      }

      // Divider
      if (trimmed == '---' || trimmed == '***' || trimmed == '___') {
        widgets.add(
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Divider(
              height: 1,
              thickness: 0.8,
              color: colorScheme.outlineVariant,
            ),
          ),
        );
        continue;
      }

      // Blockquote
      if (trimmed.startsWith('> ')) {
        final quoteText = trimmed.substring(2);
        widgets.add(
          Container(
            margin: const EdgeInsets.symmetric(vertical: 3),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              border: Border(
                left: BorderSide(color: colorScheme.primary, width: 3),
              ),
              color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
            ),
            child: Text.rich(
              TextSpan(children: _parseInlineSpans(quoteText, colorScheme)),
              style: TextStyle(
                fontSize: 12.5,
                fontStyle: FontStyle.italic,
                color: colorScheme.outline,
              ),
            ),
          ),
        );
        continue;
      }

      // Bullets (*, -, +)
      final leadingSpaces = rawLine.length - rawLine.trimLeft().length;
      final isSubBullet =
          leadingSpaces >= 2 &&
          (trimmed.startsWith('* ') ||
              trimmed.startsWith('- ') ||
              trimmed.startsWith('+ '));
      final isTopBullet =
          !isSubBullet &&
          (trimmed.startsWith('* ') ||
              trimmed.startsWith('- ') ||
              trimmed.startsWith('+ '));

      if (isTopBullet || isSubBullet) {
        final content = trimmed.substring(2).trim();
        widgets.add(
          Padding(
            padding: EdgeInsets.only(
              left: isSubBullet ? 18.0 : 4.0,
              top: 2,
              bottom: 2,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isSubBullet ? '◦ ' : '• ',
                  style: TextStyle(
                    color: isSubBullet
                        ? colorScheme.outline
                        : colorScheme.primary,
                    fontSize: 13,
                    fontWeight: FontWeight.bold,
                    height: 1.45,
                  ),
                ),
                Expanded(
                  child: Text.rich(
                    TextSpan(
                      children: _parseInlineSpans(content, colorScheme),
                    ),
                    style: TextStyle(
                      fontSize: 13,
                      height: 1.45,
                      color: colorScheme.onSurface,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
        continue;
      }

      // Numbered list (e.g. 1. 2.)
      final numMatch = RegExp(r'^(\d+\.)\s+(.+)').firstMatch(trimmed);
      if (numMatch != null) {
        final numPrefix = numMatch.group(1)!;
        final content = numMatch.group(2)!;
        widgets.add(
          Padding(
            padding: EdgeInsets.only(
              left: leadingSpaces >= 2 ? 18.0 : 4.0,
              top: 2,
              bottom: 2,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '$numPrefix ',
                  style: TextStyle(
                    color: colorScheme.primary,
                    fontSize: 13,
                    fontWeight: FontWeight.bold,
                    height: 1.45,
                  ),
                ),
                Expanded(
                  child: Text.rich(
                    TextSpan(
                      children: _parseInlineSpans(content, colorScheme),
                    ),
                    style: TextStyle(
                      fontSize: 13,
                      height: 1.45,
                      color: colorScheme.onSurface,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
        continue;
      }

      // Normal paragraph
      widgets.add(
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Text.rich(
            TextSpan(
              children: _parseInlineSpans(trimmed, colorScheme),
            ),
            style: TextStyle(
              fontSize: 13,
              height: 1.45,
              color: colorScheme.onSurface,
            ),
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: widgets,
    );
  }

  // 解析行内富文本 (链接、加粗、代码块)
  static List<InlineSpan> _parseInlineSpans(
    String text,
    ColorScheme colorScheme, {
    bool isBold = false,
  }) {
    final List<InlineSpan> spans = [];
    final pattern = RegExp(
      r'(\[([^\]]+)\]\((https?://[^\)]+)\))|(\*\*([^*]+)\*\*)|(`([^`]+)`)',
    );

    int lastEnd = 0;
    for (final match in pattern.allMatches(text)) {
      if (match.start > lastEnd) {
        spans.add(
          TextSpan(
            text: text.substring(lastEnd, match.start),
            style: isBold ? const TextStyle(fontWeight: FontWeight.bold) : null,
          ),
        );
      }

      if (match.group(1) != null) {
        // Link [text](url)
        final linkText = match.group(2)!;
        final linkUrl = match.group(3)!;
        spans.add(
          WidgetSpan(
            alignment: PlaceholderAlignment.baseline,
            baseline: TextBaseline.alphabetic,
            child: GestureDetector(
              onTap: () => PageUtils.launchURL(linkUrl),
              child: Text(
                linkText,
                style: TextStyle(
                  color: colorScheme.primary,
                  fontWeight: isBold ? FontWeight.bold : FontWeight.w600,
                  decoration: TextDecoration.underline,
                  decorationColor: colorScheme.primary,
                ),
              ),
            ),
          ),
        );
      } else if (match.group(4) != null) {
        // Bold **text**
        final boldContent = match.group(5)!;
        spans.addAll(_parseInlineSpans(boldContent, colorScheme, isBold: true));
      } else if (match.group(6) != null) {
        // Code `code`
        final codeText = match.group(7)!;
        spans.add(
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: Container(
              margin: const EdgeInsets.symmetric(horizontal: 2),
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
              decoration: BoxDecoration(
                color: colorScheme.surfaceContainerHighest.withValues(
                  alpha: 0.6,
                ),
                borderRadius: BorderRadius.circular(4),
                border: Border.all(
                  color: colorScheme.outlineVariant.withValues(alpha: 0.5),
                  width: 0.6,
                ),
              ),
              child: Text(
                codeText,
                style: TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: colorScheme.primary,
                ),
              ),
            ),
          ),
        );
      }

      lastEnd = match.end;
    }

    if (lastEnd < text.length) {
      spans.add(
        TextSpan(
          text: text.substring(lastEnd),
          style: isBold ? const TextStyle(fontWeight: FontWeight.bold) : null,
        ),
      );
    }

    return spans;
  }

  static bool _isArm64AssetName(String lowerName) =>
      lowerName.contains('arm64') ||
      lowerName.contains('aarch64') ||
      lowerName.contains('apple-silicon');

  static bool _isX64AssetName(String lowerName) =>
      lowerName.contains('x86_64') ||
      lowerName.contains('amd64') ||
      lowerName.contains('intel') ||
      RegExp(r'(^|[_\-.])x64([_\-.]|$)').hasMatch(lowerName);

  static bool _matchesArch(String lowerName, String arch) {
    final normalized = arch.toLowerCase();
    if (normalized == 'arm64' || normalized == 'aarch64') {
      return _isArm64AssetName(lowerName);
    }
    if (normalized == 'x86_64' ||
        normalized == 'x64' ||
        normalized == 'amd64' ||
        normalized == 'intel') {
      return _isX64AssetName(lowerName);
    }
    return lowerName.contains(normalized);
  }

  static List<Map<String, dynamic>> _extractValidAssets(
    Map<dynamic, dynamic> releaseData,
  ) {
    final rawAssets = releaseData['assets'];
    if (rawAssets is! List || rawAssets.isEmpty) {
      return const [];
    }
    final result = <Map<String, dynamic>>[];
    for (final raw in rawAssets) {
      if (raw is! Map) continue;
      final name = raw['name']?.toString().trim() ?? '';
      final url = raw['browser_download_url']?.toString().trim() ?? '';
      if (name.isEmpty || url.isEmpty) continue;
      result.add(<String, dynamic>{
        'name': name,
        'browser_download_url': url,
      });
    }
    return result;
  }

  /// 按当前平台与 Release 资产列表生成更新弹窗的 GitHub 下载按钮清单
  static List<BiliUpdateDownloadTarget> buildDownloadTargets(
    Map<dynamic, dynamic> releaseData, {
    required String operatingSystem,
    String? currentArch,
    bool isPreview = false,
  }) {
    final os = operatingSystem.toLowerCase();
    final assets = _extractValidAssets(releaseData);

    if (os == 'windows') {
      const defaults = <BiliUpdateDownloadTarget>[
        (label: 'EXE 安装包', ext: '.exe', arch: null),
        (label: 'ZIP 便携版', ext: '.zip', arch: null),
      ];
      if (isPreview || assets.isEmpty) return defaults;
      final available = defaults
          .where(
            (t) =>
                resolveDownloadUrl(
                  releaseData,
                  operatingSystem: os,
                  ext: t.ext,
                ) !=
                null,
          )
          .toList(growable: false);
      return available.isNotEmpty ? available : defaults;
    }

    if (os == 'linux') {
      const defaults = <BiliUpdateDownloadTarget>[
        (label: 'AppImage', ext: '.appimage', arch: null),
        (label: 'DEB', ext: '.deb', arch: null),
        (label: 'RPM', ext: '.rpm', arch: null),
        (label: 'tar.gz', ext: '.tar.gz', arch: null),
      ];
      if (isPreview || assets.isEmpty) return defaults;
      final available = defaults
          .where(
            (t) =>
                resolveDownloadUrl(
                  releaseData,
                  operatingSystem: os,
                  ext: t.ext,
                ) !=
                null,
          )
          .toList(growable: false);
      return available.isNotEmpty ? available : defaults;
    }

    if (os == 'macos') {
      final preferIntel = currentArch?.toLowerCase() == 'x86_64';
      final dualDefaults = preferIntel
          ? const <BiliUpdateDownloadTarget>[
              (label: 'Intel', ext: '.dmg', arch: 'x86_64'),
              (label: 'Apple Silicon', ext: '.dmg', arch: 'arm64'),
            ]
          : const <BiliUpdateDownloadTarget>[
              (label: 'Apple Silicon', ext: '.dmg', arch: 'arm64'),
              (label: 'Intel', ext: '.dmg', arch: 'x86_64'),
            ];
      if (isPreview || assets.isEmpty) return dualDefaults;

      final macDmgs = assets.where((item) {
        final lower = (item['name'] as String).toLowerCase();
        return lower.endsWith('.dmg') && lower.contains('macos');
      }).toList(growable: false);
      final hasArm = macDmgs.any(
        (item) => _isArm64AssetName((item['name'] as String).toLowerCase()),
      );
      final hasX64 = macDmgs.any(
        (item) => _isX64AssetName((item['name'] as String).toLowerCase()),
      );
      if (hasArm && hasX64) {
        return dualDefaults;
      }
      if (hasArm) {
        return const [
          (label: 'Apple Silicon', ext: '.dmg', arch: 'arm64'),
        ];
      }
      if (hasX64) {
        return const [
          (label: 'Intel', ext: '.dmg', arch: 'x86_64'),
        ];
      }
      return [
        (label: 'GitHub', ext: '.dmg', arch: currentArch),
      ];
    }

    return const [
      (label: 'GitHub', ext: null, arch: null),
    ];
  }

  /// 按平台、后缀与架构解析 Release 中的最佳直链；未匹配到时返回 null（调用方回退 Releases 页）
  static String? resolveDownloadUrl(
    Map<dynamic, dynamic> releaseData, {
    required String operatingSystem,
    String? ext,
    String? arch,
    List<String> androidSupportedAbis = const [],
  }) {
    final assets = _extractValidAssets(releaseData);
    if (assets.isEmpty) return null;

    final os = operatingSystem.toLowerCase();
    final normalizedExt = (ext == null || ext.trim().isEmpty)
        ? null
        : (ext.trim().startsWith('.')
              ? ext.trim().toLowerCase()
              : '.${ext.trim().toLowerCase()}');
    final normalizedArch = arch?.trim().toLowerCase();

    if (os == 'android') {
      final apks = assets
          .where((item) => (item['name'] as String).toLowerCase().endsWith('.apk'))
          .toList(growable: false);
      if (apks.isEmpty) return null;

      for (final abi in androidSupportedAbis) {
        final lowerAbi = abi.trim().toLowerCase();
        if (lowerAbi.isEmpty) continue;
        for (final item in apks) {
          final lowerName = (item['name'] as String).toLowerCase();
          if (lowerName.contains(lowerAbi)) {
            return item['browser_download_url'] as String;
          }
        }
      }

      // 优先兜底通用包（不含特定 ABI 标识的 APK）
      for (final item in apks) {
        final lowerName = (item['name'] as String).toLowerCase();
        final isAbiSpecific =
            lowerName.contains('arm64-v8a') ||
            lowerName.contains('armeabi-v7a') ||
            lowerName.contains('x86_64') ||
            RegExp(r'(^|[_\-.])x86([_\-.]|$)').hasMatch(lowerName);
        if (!isAbiSpecific) {
          return item['browser_download_url'] as String;
        }
      }
      // 仅存在单一 APK 时直接返回，避免多架构分包下误下不兼容架构
      if (apks.length == 1) {
        return apks.first['browser_download_url'] as String;
      }
      return null;
    }

    if (os == 'ios') {
      for (final item in assets) {
        if ((item['name'] as String).toLowerCase().endsWith('.ipa')) {
          return item['browser_download_url'] as String;
        }
      }
      return null;
    }

    final matched = assets.where((item) {
      final lowerName = (item['name'] as String).toLowerCase();
      if (!lowerName.contains(os)) return false;
      if (normalizedExt != null && !lowerName.endsWith(normalizedExt)) {
        return false;
      }
      return true;
    }).toList(growable: false);

    if (matched.isEmpty) return null;

    if (normalizedArch != null && normalizedArch.isNotEmpty) {
      for (final item in matched) {
        final lowerName = (item['name'] as String).toLowerCase();
        if (_matchesArch(lowerName, normalizedArch)) {
          return item['browser_download_url'] as String;
        }
      }
      // 若不存在对应架构专属包，允许回退到未标注架构的通用包（例如旧版单一 macOS DMG）
      for (final item in matched) {
        final lowerName = (item['name'] as String).toLowerCase();
        if (!_isArm64AssetName(lowerName) && !_isX64AssetName(lowerName)) {
          return item['browser_download_url'] as String;
        }
      }
      return null;
    }

    return matched.first['browser_download_url'] as String;
  }

  // 下载适用于当前系统的安装包
  static Future<void> onDownload(
    Map data, {
    String? ext,
    String? arch,
  }) async {
    SmartDialog.dismiss();
    try {
      List<String> abis = const [];
      if (Platform.isAndroid) {
        try {
          abis = (await DeviceInfoPlugin().androidInfo).supportedAbis;
        } catch (_) {}
      }
      final url = resolveDownloadUrl(
        data,
        operatingSystem: Platform.operatingSystem,
        ext: ext,
        arch: arch ?? (Platform.isMacOS ? detectCurrentArch() : null),
        androidSupportedAbis: abis,
      );
      if (url != null && url.isNotEmpty) {
        PageUtils.launchURL(url);
        return;
      }
      throw UnsupportedError('platform asset not found');
    } catch (e) {
      if (kDebugMode) debugPrint('download error: $e');
      final htmlUrl = (data['html_url'] as String?)?.trim();
      PageUtils.launchURL(
        (htmlUrl != null && htmlUrl.startsWith('http'))
            ? htmlUrl
            : '${Constants.sourceCodeUrl}/releases/latest',
      );
    }
  }
}
