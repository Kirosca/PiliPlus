import 'package:PiliPlus/services/ai/ai_provider.dart';
import 'package:PiliPlus/services/ai/ai_summary_cache.dart';
import 'package:PiliPlus/services/ai/ai_summary_history.dart';
import 'package:PiliPlus/services/ai/request_chunker.dart';
import 'package:PiliPlus/services/ai/transcript.dart';
import 'package:flutter_test/flutter_test.dart';

AiSegment seg(int start, String text) =>
    AiSegment(start: start, end: start + 1, text: text);

void main() {
  group('AiChunker', () {
    test('短字幕合并为一块', () {
      final chunks = const AiChunker(maxChars: 100).chunk([
        seg(0, 'a' * 30),
        seg(1, 'b' * 30),
      ]);
      expect(chunks, hasLength(1));
      expect(chunks.first, hasLength(2));
    });

    test('超出预算时切分为多块', () {
      final chunks = const AiChunker(maxChars: 100).chunk([
        seg(0, 'a' * 40),
        seg(1, 'b' * 40),
        seg(2, 'c' * 40),
      ]);
      expect(chunks.length, greaterThan(1));
      for (final chunk in chunks) {
        final size = chunk.fold<int>(0, (sum, e) => sum + e.text.length);
        expect(size, lessThanOrEqualTo(100));
      }
    });

    test('单段超长时按预算硬切并保留时间戳', () {
      final chunks = const AiChunker(maxChars: 50).chunk([
        seg(42, 'x' * 120),
      ]);
      expect(chunks.length, 3);
      for (final chunk in chunks) {
        expect(chunk.single.start, 42);
        expect(chunk.single.text.length, lessThanOrEqualTo(50));
      }
    });

    test('空字幕返回空列表', () {
      expect(const AiChunker().chunk(const []), isEmpty);
    });
  });

  group('AiSummaryCache.buildKey', () {
    test('输出内容顺序不影响缓存键', () {
      final a = AiSummaryCache.buildKey(
        bvid: 'BV1xx411c7mD',
        cid: 123,
        model: 'deepseek-chat',
        style: 'detailed',
        formats: {'summary', 'link'},
      );
      final b = AiSummaryCache.buildKey(
        bvid: 'BV1xx411c7mD',
        cid: 123,
        model: 'deepseek-chat',
        style: 'detailed',
        formats: {'link', 'summary'},
      );
      expect(a, b);
    });

    test('模型或风格变化会产生不同缓存键', () {
      String key({String model = 'deepseek-chat', String style = 'detailed'}) =>
          AiSummaryCache.buildKey(
            bvid: 'BV1xx411c7mD',
            cid: 123,
            model: model,
            style: style,
            formats: {'link'},
          );
      expect(key(), isNot(key(model: 'gpt-4o-mini')));
      expect(key(), isNot(key(style: 'minimal')));
    });
  });

  group('AiProvider', () {
    test('接口地址末尾斜杠与空格会被归一化', () {
      final provider = AiProvider(
        baseUrl: ' https://api.deepseek.com/v1/ ',
        apiKey: 'key',
        model: ' deepseek-chat ',
      );
      expect(provider.baseUrl, 'https://api.deepseek.com/v1');
      expect(provider.model, 'deepseek-chat');
      expect(
        provider.endpoint,
        'https://api.deepseek.com/v1/chat/completions',
      );
      expect(provider.isConfigured, isTrue);
    });

    test('缺少 Key 时视为未配置', () {
      expect(
        AiProvider(
          baseUrl: 'https://api.deepseek.com/v1',
          apiKey: '',
          model: 'deepseek-chat',
        ).isConfigured,
        isFalse,
      );
    });
  });

  group('AiSummaryHistory.merge', () {
    AiSummaryHistoryEntry entry(String bvid, int cid, {int at = 0}) =>
        AiSummaryHistoryEntry(
          bvid: bvid,
          cid: cid,
          title: '标题',
          upName: 'UP',
          cover: '',
          model: 'deepseek-chat',
          style: 'detailed',
          createdAt: at,
          cacheKey: 'aiSummaryV1_${bvid}_$cid',
        );

    test('新记录置顶', () {
      final merged = AiSummaryHistory.merge([
        entry('BV1', 1),
        entry('BV2', 2),
      ], entry('BV3', 3));
      expect(merged.map((e) => e.bvid).toList(), ['BV3', 'BV1', 'BV2']);
    });

    test('相同 bvid+cid 被替换而非重复', () {
      final merged = AiSummaryHistory.merge([
        entry('BV1', 1, at: 1),
        entry('BV2', 2, at: 2),
      ], entry('BV1', 1, at: 9));
      expect(merged, hasLength(2));
      expect(merged.first.bvid, 'BV1');
      expect(merged.first.createdAt, 9);
    });

    test('超出上限时裁剪最旧记录', () {
      final existing = [
        for (var i = 0; i < AiSummaryHistory.maxEntries; i++)
          entry('BV$i', i, at: i),
      ];
      final merged = AiSummaryHistory.merge(
        existing,
        entry('BVnew', 999, at: 1000),
      );
      expect(merged, hasLength(AiSummaryHistory.maxEntries));
      expect(merged.first.bvid, 'BVnew');
      expect(merged.last.bvid, 'BV${AiSummaryHistory.maxEntries - 2}');
    });
  });
}
