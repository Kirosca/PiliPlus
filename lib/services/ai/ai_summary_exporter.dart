import 'dart:convert';
import 'dart:io';

import 'package:PiliPlus/utils/share_utils.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

enum AiExportFormat {
  markdown('Markdown', 'md', 'text/markdown'),
  html('HTML（可在浏览器中打印为 PDF）', 'html', 'text/html'),
  word('Word 文档', 'doc', 'application/msword');

  const AiExportFormat(this.label, this.extension, this.mimeType);

  final String label;
  final String extension;
  final String mimeType;
}

/// 把 AI 总结导出为 Markdown / HTML / Word 并通过系统分享面板发送。
///
/// 不引入 PDF 依赖：HTML 版本可直接用浏览器「打印为 PDF」。
abstract final class AiSummaryExporter {
  static Future<void> export({
    required String title,
    required String markdown,
    required AiExportFormat format,
  }) async {
    final baseName = _safeFileName(title.isEmpty ? 'AI 总结' : title);
    final content = switch (format) {
      AiExportFormat.markdown => markdown,
      AiExportFormat.html || AiExportFormat.word => _document(
        title,
        _toHtmlBody(markdown),
      ),
    };
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/$baseName.${format.extension}');
    await file.writeAsString(content, flush: true, encoding: utf8);
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(file.path, mimeType: format.mimeType)],
        subject: title,
        sharePositionOrigin: await ShareUtils.sharePositionOrigin,
      ),
    );
  }

  static String _safeFileName(String name) {
    final cleaned = name.replaceAll(RegExp(r'[\\/:*?"<>|\r\n\t]'), '_').trim();
    final truncated = cleaned.length > 60 ? cleaned.substring(0, 60) : cleaned;
    return truncated.isEmpty ? 'AI 总结' : truncated;
  }

  static String _escape(String text) => text
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;');

  static String _document(String title, String body) =>
      '''
<!DOCTYPE html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>${_escape(title)}</title>
<style>
body { font-family: -apple-system, "Segoe UI", "Microsoft YaHei", sans-serif; line-height: 1.7; color: #1a1a1a; max-width: 820px; margin: 0 auto; padding: 32px 20px; }
h1, h2, h3, h4, h5, h6 { line-height: 1.35; margin: 1.2em 0 .5em; }
h1 { font-size: 1.7em; }
h2 { font-size: 1.4em; border-bottom: 1px solid #eee; padding-bottom: .3em; }
h3 { font-size: 1.15em; }
p { margin: .6em 0; }
ul, ol { padding-left: 1.6em; }
li { margin: .25em 0; }
blockquote { margin: .8em 0; padding: .4em 1em; border-left: 3px solid #fb7299; color: #555; background: #fafafa; }
pre { background: #f5f5f5; padding: 12px; border-radius: 6px; overflow-x: auto; }
code { font-family: Consolas, monospace; background: #f2f2f2; padding: 1px 4px; border-radius: 3px; }
pre code { background: none; padding: 0; }
a { color: #00a1d6; }
.ts { color: #00a1d6; font-weight: 600; }
hr { border: none; border-top: 1px solid #ddd; margin: 1.5em 0; }
</style>
</head>
<body>
$body
</body>
</html>
''';

  static String _toHtmlBody(String markdown) {
    final buffer = StringBuffer();
    var inCode = false;
    String? listTag;
    var paragraph = <String>[];

    void closeList() {
      if (listTag != null) {
        buffer.writeln('</$listTag>');
        listTag = null;
      }
    }

    void flushParagraph() {
      if (paragraph.isNotEmpty) {
        buffer.writeln('<p>${_inline(paragraph.join(' '))}</p>');
        paragraph = [];
      }
    }

    for (final raw in markdown.replaceAll('\r\n', '\n').split('\n')) {
      final line = raw.trimRight();
      if (line.trimLeft().startsWith('```')) {
        flushParagraph();
        closeList();
        if (inCode) {
          buffer.writeln('</code></pre>');
          inCode = false;
        } else {
          buffer.writeln('<pre><code>');
          inCode = true;
        }
        continue;
      }
      if (inCode) {
        buffer.writeln(_escape(line));
        continue;
      }
      final text = line.trim();
      if (text.isEmpty) {
        flushParagraph();
        closeList();
        continue;
      }
      if (RegExp(r'^Screenshot-\[').hasMatch(text)) continue;

      final heading = RegExp(r'^(#{1,6})\s+(.*)$').firstMatch(text);
      if (heading != null) {
        flushParagraph();
        closeList();
        final level = heading.group(1)!.length;
        final content = _inline(heading.group(2)!.trim());
        buffer.writeln('<h$level>$content</h$level>');
        continue;
      }
      if (RegExp(r'^(-{3,}|\*{3,}|_{3,})$').hasMatch(text)) {
        flushParagraph();
        closeList();
        buffer.writeln('<hr>');
        continue;
      }
      final quote = RegExp(r'^>\s?(.*)$').firstMatch(text);
      if (quote != null) {
        flushParagraph();
        closeList();
        buffer.writeln('<blockquote>${_inline(quote.group(1)!)}</blockquote>');
        continue;
      }
      final bullet = RegExp(r'^[-*+]\s+(.*)$').firstMatch(text);
      if (bullet != null) {
        flushParagraph();
        if (listTag != 'ul') {
          closeList();
          buffer.writeln('<ul>');
          listTag = 'ul';
        }
        buffer.writeln('<li>${_inline(bullet.group(1)!)}</li>');
        continue;
      }
      final numbered = RegExp(r'^\d+[.)]\s+(.*)$').firstMatch(text);
      if (numbered != null) {
        flushParagraph();
        if (listTag != 'ol') {
          closeList();
          buffer.writeln('<ol>');
          listTag = 'ol';
        }
        buffer.writeln('<li>${_inline(numbered.group(1)!)}</li>');
        continue;
      }
      closeList();
      paragraph.add(text);
    }
    if (inCode) buffer.writeln('</code></pre>');
    flushParagraph();
    closeList();
    return buffer.toString();
  }

  static String _inline(String text) {
    var value = _escape(text);
    // 去掉章节标记前缀，只保留时间
    value = value.replaceAllMapped(
      RegExp(r'\*Content-(?=\[)'),
      (_) => '',
    );
    value = value.replaceAllMapped(
      RegExp(r'\[(\d{1,2}:\d{2}(?::\d{2})?)\]'),
      (m) => '<span class="ts">[${m.group(1)}]</span>',
    );
    value = value.replaceAllMapped(
      RegExp(r'\*\*([^*]+)\*\*'),
      (m) => '<strong>${m.group(1)}</strong>',
    );
    value = value.replaceAllMapped(
      RegExp(r'`([^`]+)`'),
      (m) => '<code>${m.group(1)}</code>',
    );
    value = value.replaceAllMapped(
      RegExp(r'\[([^\]]+)\]\(([^)]+)\)'),
      (m) => '<a href="${m.group(2)}">${m.group(1)}</a>',
    );
    value = value.replaceAllMapped(
      RegExp(r'\*([^*\n]+)\*'),
      (m) => '<em>${m.group(1)}</em>',
    );
    return value;
  }
}
