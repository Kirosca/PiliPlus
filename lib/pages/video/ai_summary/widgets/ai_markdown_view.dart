import 'package:PiliPlus/common/widgets/gesture/tap_gesture_recognizer.dart';
import 'package:PiliPlus/utils/duration_utils.dart';
import 'package:PiliPlus/utils/page_utils.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

/// 轻量 Markdown 渲染器。
///
/// 只覆盖 AI 总结实际会输出的子集：标题、段落、列表、引用、代码块、分割线，
/// 以及行内的粗体、斜体、行内代码、链接与 `[mm:ss]` 时间戳。
/// 时间戳可点击跳转，`*Content-[mm:ss]` 会被自动识别。
class AiMarkdownView extends StatelessWidget {
  const AiMarkdownView({
    super.key,
    required this.data,
    this.onSeek,
    this.frameBuilder,
    this.highlightSecond,
  });

  final String data;

  /// 点击时间戳时回调（单位：秒）
  final ValueChanged<int>? onSeek;

  /// 处理 `*Screenshot-[mm:ss]` 标记时的画面构建器
  final Widget Function(int seconds)? frameBuilder;

  /// 当前播放章节起始秒，用于目录/章节项高亮
  final ValueListenable<int>? highlightSecond;

  @override
  Widget build(BuildContext context) {
    final source = data
        .replaceAllMapped(
          RegExp(r'\*Content-(\[\d{1,2}:\d{2}(?::\d{2})?\])'),
          (match) => match.group(1)!,
        )
        .replaceAllMapped(
          RegExp(r'\*Screenshot-(\[\d{1,2}:\d{2}(?::\d{2})?\])'),
          (match) => '\n\nScreenshot-${match.group(1)}\n\n',
        );
    final blocks = _parse(source);
    final children = <Widget>[];
    for (var i = 0; i < blocks.length; i++) {
      if (i != 0) children.add(const SizedBox(height: 10));
      children.add(_buildBlock(context, blocks[i]));
    }
    if (children.isEmpty) {
      return Text(
        data,
        style: TextStyle(
          fontSize: 14.5,
          height: 1.55,
          color: Theme.of(context).colorScheme.onSurface,
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );
  }

  Widget _buildList(
    BuildContext context,
    bool ordered,
    List<String> items,
    TextStyle base,
  ) {
    final theme = Theme.of(context);

    Widget buildColumn(int? highlight) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < items.length; i++)
            Container(
              margin: const EdgeInsets.only(bottom: 3),
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
              decoration: _isCurrentChapter(items[i], highlight)
                  ? BoxDecoration(
                      color: theme.colorScheme.primary.withValues(alpha: 0.10),
                      borderRadius: BorderRadius.circular(4),
                    )
                  : null,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: ordered ? 22 : 14,
                    child: Text(
                      ordered ? '${i + 1}.' : '•',
                      style: base.copyWith(color: theme.colorScheme.primary),
                    ),
                  ),
                  Expanded(
                    child: Text.rich(
                      TextSpan(
                        style: base,
                        children: _inline(context, items[i], base),
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      );
    }

    final listener = highlightSecond;
    if (listener == null) return buildColumn(null);
    return ValueListenableBuilder<int>(
      valueListenable: listener,
      builder: (context, value, _) => buildColumn(value),
    );
  }

  bool _isCurrentChapter(String item, int? highlight) {
    if (highlight == null || highlight < 0) return false;
    final match = RegExp(r'(\d{1,2}:\d{2}(?::\d{2})?)').firstMatch(item);
    if (match == null) return false;
    return _parseTimestamp(match.group(1)!) == highlight;
  }

  Widget _buildBlock(BuildContext context, _Block block) {
    final theme = Theme.of(context);
    final base = TextStyle(
      fontSize: 14.5,
      height: 1.55,
      color: theme.colorScheme.onSurface,
    );
    return _buildBlockInner(context, block, theme, base);
  }

  Widget _buildBlockInner(
    BuildContext context,
    _Block block,
    ThemeData theme,
    TextStyle base,
  ) {
    return switch (block) {
      _Heading(:final level, :final text) => Padding(
        padding: EdgeInsets.only(top: level <= 2 ? 8 : 4, bottom: 2),
        child: Text.rich(
          TextSpan(
            style: TextStyle(
              fontSize: switch (level) {
                1 => 19,
                2 => 17,
                3 => 15.5,
                _ => 14.5,
              },
              fontWeight: FontWeight.w600,
              height: 1.4,
              color: theme.colorScheme.onSurface,
            ),
            children: _inline(context, text, base),
          ),
        ),
      ),
      _Paragraph(:final text) => Text.rich(
        TextSpan(style: base, children: _inline(context, text, base)),
      ),
      _List(:final ordered, :final items) => _buildList(
        context,
        ordered,
        items,
        base,
      ),
      _Quote(:final text) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerHighest.withValues(
            alpha: 0.5,
          ),
          border: Border(
            left: BorderSide(color: theme.colorScheme.primary, width: 3),
          ),
        ),
        child: Text.rich(
          TextSpan(
            style: base.copyWith(color: theme.colorScheme.onSurfaceVariant),
            children: _inline(context, text, base),
          ),
        ),
      ),
      _Code(:final code) => Container(
        width: double.infinity,
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(6),
        ),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Text(
            code,
            style: TextStyle(
              fontFamily: 'monospace',
              fontSize: 12.5,
              height: 1.5,
              color: theme.colorScheme.onSurface,
            ),
          ),
        ),
      ),
      _Divider() => Divider(
        height: 12,
        color: theme.dividerColor.withValues(alpha: 0.4),
      ),
      _Image(:final seconds) =>
        frameBuilder?.call(seconds) ??
            Text(
              '[${DurationUtils.formatDuration(seconds)}]',
              style: base.copyWith(color: theme.colorScheme.outline),
            ),
    };
  }

  List<InlineSpan> _inline(
    BuildContext context,
    String text,
    TextStyle style,
  ) {
    final theme = Theme.of(context);
    final spans = <InlineSpan>[];
    final pattern = RegExp(
      r'(\*\*[^*]+\*\*)'
      r'|(`[^`]+`)'
      r'|(\[[^\]]+\]\([^)]+\))'
      r'|(\*[^*\n]+\*)'
      r'|(\[\d{1,2}:\d{2}(?::\d{2})?\])'
      // 目录等场景常见的裸时间 / 全角括号时间：mm:ss / h:mm:ss
      r'|((?<![\d:\[])\d{1,2}:\d{2}(?::\d{2})?(?![\d:\]]))',
    );
    var index = 0;
    for (final match in pattern.allMatches(text)) {
      if (match.start > index) {
        spans.add(TextSpan(text: text.substring(index, match.start)));
      }
      final token = match.group(0)!;
      if (match.group(6) != null) {
        // 裸时间：与方括号时间一样可点击
        final seconds = _parseTimestamp(token);
        if (seconds != null && onSeek != null) {
          spans.add(
            TextSpan(
              text: token,
              style: TextStyle(
                color: theme.colorScheme.primary,
                fontWeight: FontWeight.w600,
              ),
              recognizer: NoDeadlineTapGestureRecognizer()
                ..onTap = () => onSeek!(seconds),
            ),
          );
        } else {
          spans.add(TextSpan(text: token));
        }
        index = match.end;
        continue;
      }
      if (token.startsWith('**')) {
        spans.add(
          TextSpan(
            text: token.substring(2, token.length - 2),
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
        );
      } else if (token.startsWith('`')) {
        spans.add(
          TextSpan(
            text: token.substring(1, token.length - 1),
            style: TextStyle(
              fontFamily: 'monospace',
              fontSize: (style.fontSize ?? 14) - 1,
              backgroundColor: theme.colorScheme.surfaceContainerHighest,
            ),
          ),
        );
      } else if (token.startsWith('[') && token.contains('](')) {
        final mid = token.indexOf('](');
        final label = token.substring(1, mid);
        final url = token.substring(mid + 2, token.length - 1);
        // 目录里的「章节链接」常带时间锚点，如 [#t=03:24]，直接当作时间戳跳转
        final anchorSeconds = _parseAnchorSeconds(url);
        if (anchorSeconds != null && onSeek != null) {
          spans.add(
            TextSpan(
              text: label,
              style: TextStyle(
                color: theme.colorScheme.primary,
                fontWeight: FontWeight.w600,
              ),
              recognizer: NoDeadlineTapGestureRecognizer()
                ..onTap = () => onSeek!(anchorSeconds),
            ),
          );
        } else if (url.startsWith('#')) {
          // 站内锚点但解析不出时间（如 #ai-总结）：不调用外部浏览器，避免报错
          spans.add(
            TextSpan(
              text: label,
              style: TextStyle(color: theme.colorScheme.onSurface),
            ),
          );
        } else {
          spans.add(
            TextSpan(
              text: label,
              style: TextStyle(
                color: theme.colorScheme.primary,
                decoration: TextDecoration.underline,
                decorationColor: theme.colorScheme.primary,
              ),
              recognizer: NoDeadlineTapGestureRecognizer()
                ..onTap = () => PageUtils.launchURL(url),
            ),
          );
        }
      } else if (token.startsWith('*')) {
        spans.add(
          TextSpan(
            text: token.substring(1, token.length - 1),
            style: const TextStyle(fontStyle: FontStyle.italic),
          ),
        );
      } else {
        final inner = token.substring(1, token.length - 1);
        final seconds = _parseTimestamp(inner);
        if (seconds != null && onSeek != null) {
          spans.add(
            TextSpan(
              text: inner,
              style: TextStyle(
                color: theme.colorScheme.primary,
                fontWeight: FontWeight.w600,
              ),
              recognizer: NoDeadlineTapGestureRecognizer()
                ..onTap = () => onSeek!(seconds),
            ),
          );
        } else {
          spans.add(TextSpan(text: token));
        }
      }
      index = match.end;
    }
    if (index < text.length) {
      spans.add(TextSpan(text: text.substring(index)));
    }
    return spans;
  }

  /// 解析目录锚点里的时间，支持 `#t=03:24`、`#03:24`、`#t=204`（秒），
  /// 以及模型常见的 `#标题-content-0000`（MMSS）格式。
  int? _parseAnchorSeconds(String url) {
    var value = url.trim();
    if (value.isEmpty) return null;
    if (!value.startsWith('#')) return null;
    value = value.substring(1);
    final queryIndex = value.indexOf('?');
    if (queryIndex >= 0) value = value.substring(0, queryIndex);

    // 形如 #标题-content-0000 / #标题-content-0115（分钟+秒）
    final contentMatch = RegExp(
      r'-content-(\d{3,6})$',
      caseSensitive: false,
    ).firstMatch(value);
    if (contentMatch != null) {
      final digits = contentMatch.group(1)!;
      final tail = digits.length >= 4
          ? digits.substring(digits.length - 4)
          : digits.padLeft(4, '0');
      final minutes = int.tryParse(tail.substring(0, 2));
      final seconds = int.tryParse(tail.substring(2, 4));
      if (minutes != null && seconds != null) {
        return minutes * 60 + seconds;
      }
    }

    final tIndex = value.indexOf('t=');
    if (tIndex >= 0) value = value.substring(tIndex + 2);
    value = value.trim();
    if (value.isEmpty) return null;
    if (RegExp(r'^\d+$').hasMatch(value)) return int.tryParse(value);
    return _parseTimestamp(value);
  }

  int? _parseTimestamp(String value) {
    final parts = value.split(':');
    if (parts.length != 2 && parts.length != 3) return null;
    final numbers = <int>[];
    for (final part in parts) {
      final number = int.tryParse(part);
      if (number == null) return null;
      numbers.add(number);
    }
    return numbers.length == 2
        ? numbers[0] * 60 + numbers[1]
        : numbers[0] * 3600 + numbers[1] * 60 + numbers[2];
  }

  List<_Block> _parse(String source) {
    final lines = source.replaceAll('\r\n', '\n').split('\n');
    final blocks = <_Block>[];
    final paragraph = <String>[];
    final listItems = <String>[];
    final code = <String>[];
    var ordered = false;
    var inCode = false;

    void flushParagraph() {
      if (paragraph.isNotEmpty) {
        blocks.add(_Paragraph(paragraph.join(' ')));
        paragraph.clear();
      }
    }

    void flushList() {
      if (listItems.isNotEmpty) {
        blocks.add(_List(ordered: ordered, items: List.of(listItems)));
        listItems.clear();
      }
    }

    void flushAll() {
      flushParagraph();
      flushList();
    }

    for (final rawLine in lines) {
      final line = rawLine.trimRight();
      if (line.trimLeft().startsWith('```')) {
        if (inCode) {
          blocks.add(_Code(code.join('\n')));
          code.clear();
          inCode = false;
        } else {
          flushAll();
          inCode = true;
        }
        continue;
      }
      if (inCode) {
        code.add(line);
        continue;
      }
      final text = line.trim();
      if (text.isEmpty) {
        flushAll();
        continue;
      }
      final shot = RegExp(
        r'^Screenshot-\[(\d{1,2}:\d{2}(?::\d{2})?)\]$',
      ).firstMatch(text);
      if (shot != null) {
        flushAll();
        final seconds = _parseTimestamp(shot.group(1)!);
        if (seconds != null) blocks.add(_Image(seconds));
        continue;
      }
      final heading = RegExp(r'^(#{1,6})\s+(.*)$').firstMatch(text);
      if (heading != null) {
        flushAll();
        blocks.add(
          _Heading(
            heading.group(1)!.length,
            heading.group(2)!.trim(),
          ),
        );
        continue;
      }
      if (RegExp(r'^(-{3,}|\*{3,}|_{3,})$').hasMatch(text)) {
        flushAll();
        blocks.add(const _Divider());
        continue;
      }
      final quote = RegExp(r'^>\s?(.*)$').firstMatch(text);
      if (quote != null) {
        flushAll();
        blocks.add(_Quote(quote.group(1)!));
        continue;
      }
      final bullet = RegExp(r'^[-*+]\s+(.*)$').firstMatch(text);
      if (bullet != null) {
        flushParagraph();
        if (listItems.isNotEmpty && ordered) flushList();
        ordered = false;
        listItems.add(bullet.group(1)!);
        continue;
      }
      final numbered = RegExp(r'^\d+[.)]\s+(.*)$').firstMatch(text);
      if (numbered != null) {
        flushParagraph();
        if (listItems.isNotEmpty && !ordered) flushList();
        ordered = true;
        listItems.add(numbered.group(1)!);
        continue;
      }
      flushList();
      paragraph.add(text);
    }
    if (inCode && code.isNotEmpty) {
      blocks.add(_Code(code.join('\n')));
    }
    flushAll();
    return blocks;
  }
}

sealed class _Block {
  const _Block();
}

class _Heading extends _Block {
  const _Heading(this.level, this.text);

  final int level;
  final String text;
}

class _Paragraph extends _Block {
  const _Paragraph(this.text);

  final String text;
}

class _List extends _Block {
  const _List({required this.ordered, required this.items});

  final bool ordered;
  final List<String> items;
}

class _Quote extends _Block {
  const _Quote(this.text);

  final String text;
}

class _Code extends _Block {
  const _Code(this.code);

  final String code;
}

class _Divider extends _Block {
  const _Divider();
}

class _Image extends _Block {
  const _Image(this.seconds);

  final int seconds;
}
