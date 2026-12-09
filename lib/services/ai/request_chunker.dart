import 'package:PiliPlus/services/ai/transcript.dart';

/// 按字符预算把字幕分段切块，避免单次请求超出模型上下文。
///
/// 中文场景下 1 个字符约等于 1 个 token，默认 6000 字符留有充足余量。
class AiChunker {
  const AiChunker({this.maxChars = 6000});

  final int maxChars;

  List<List<AiSegment>> chunk(List<AiSegment> segments) {
    final chunks = <List<AiSegment>>[];
    var current = <AiSegment>[];
    var size = 0;

    void flush() {
      if (current.isNotEmpty) {
        chunks.add(current);
        current = [];
        size = 0;
      }
    }

    for (final segment in segments) {
      var text = segment.text;
      // 极长单段：先按预算硬切，时间戳沿用原值
      while (text.length > maxChars) {
        flush();
        chunks.add([
          segment.copyWith(text: text.substring(0, maxChars)),
        ]);
        text = text.substring(maxChars);
      }
      if (text.isEmpty) continue;
      final item = text == segment.text
          ? segment
          : segment.copyWith(text: text);
      final itemSize = text.length + 16; // 预留 "[mm:ss] " 与换行
      if (size + itemSize > maxChars && current.isNotEmpty) {
        flush();
      }
      current.add(item);
      size += itemSize;
    }
    flush();
    return chunks;
  }
}
