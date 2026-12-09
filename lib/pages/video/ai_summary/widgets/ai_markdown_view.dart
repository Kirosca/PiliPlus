import 'package:PiliPlus/common/widgets/gesture/tap_gesture_recognizer.dart';
import 'package:PiliPlus/utils/duration_utils.dart';
import 'package:PiliPlus/utils/page_utils.dart';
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
  });

  final String data;

  /// 点击时间戳时回调（单位：秒）
  final ValueChanged<int>? onSeek;

  /// 处理 `*Screenshot-[mm:ss]` 标记时的画面构建器
  final Widget Function(int seconds)? frameBuilder;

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

  Widget _buildBlock(BuildContext context, _Block block) {
    final theme = Theme.of(context);
    final base = TextStyle(
      fontSize: 14.5,
      height: 1.55,
      color: theme.colorScheme.onSurface,
    );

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
      _List(:final ordered, :final items) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < items.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 3),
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
      r'|(\[\d{1,2}:\d{2}(?::\d{2})?\])',
    );
    var index = 0;
    for (final match in pattern.allMatches(text)) {
      if (match.start > index) {
        spans.add(TextSpan(text: text.substring(index, match.start)));
      }
      final token = match.group(0)!;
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
