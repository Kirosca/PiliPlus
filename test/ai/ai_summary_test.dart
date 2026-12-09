import 'package:PiliPlus/services/ai/ai_frame.dart';
import 'package:PiliPlus/services/ai/ai_provider.dart';
import 'package:PiliPlus/services/ai/ai_summary_cache.dart';
import 'package:PiliPlus/services/ai/ai_summary_history.dart';
import 'package:PiliPlus/services/ai/ai_summary_sync.dart';
import 'package:PiliPlus/services/ai/ai_usage.dart';
import 'package:PiliPlus/services/ai/prompt.dart';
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
    test('自定义提示词参与缓存键', () {
      String key({String extra = ''}) => AiSummaryCache.buildKey(
        bvid: 'BV1xx411c7mD',
        cid: 1,
        model: 'deepseek-chat',
        style: 'detailed',
        formats: {'link'},
        promptExtra: extra,
      );
      expect(key(), isNot(key(extra: '用表格对比')));
      expect(key(extra: '用表格对比'), key(extra: ' 用表格对比 '));
    });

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

  group('AiPrompt', () {
    test('自定义提示词追加在末尾', () {
      final prompt = AiPrompt.buildNote(
        title: 't',
        upName: 'u',
        segments: '[00:00] 内容',
        style: 'detailed',
        formats: {'link'},
        customPrompt: '用表格对比各方案',
      );
      expect(prompt, contains('附加要求'));
      expect(prompt, contains('用表格对比各方案'));
    });

    test('新增风格可生成对应要求', () {
      final prompt = AiPrompt.buildNote(
        title: 't',
        upName: 'u',
        segments: '[00:00] 内容',
        style: 'academic',
        formats: const {},
      );
      expect(prompt, contains('学术'));
    });
  });

  group('AiSummarySyncService', () {
    test('拼接备份文件地址时去除末尾斜杠', () {
      expect(
        AiSummarySyncService.endpoint('https://dav.example.com/dav/'),
        'https://dav.example.com/dav/PiliPlus_ai_summary.json',
      );
      expect(
        AiSummarySyncService.endpoint(' https://dav.example.com/dav '),
        'https://dav.example.com/dav/PiliPlus_ai_summary.json',
      );
    });
  });

  group('AiProvider.parseBalance', () {
    test('解析余额列表', () {
      final info = AiProvider.parseBalance({
        'is_available': true,
        'balance_infos': [
          {
            'currency': 'CNY',
            'total_balance': '12.34',
            'granted_balance': '2.00',
            'topped_up_balance': '10.34',
          },
        ],
      });
      expect(info.available, isTrue);
      expect(info.items, hasLength(1));
      expect(info.items.first.total, '12.34');
    });

    test('异常结构返回空结果', () {
      expect(AiProvider.parseBalance(null).isEmpty, isTrue);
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

    test('解析模型列表并去重排序', () {
      final models = AiProvider.parseModels({
        'object': 'list',
        'data': [
          {'id': 'deepseek-reasoner'},
          {'id': 'deepseek-chat'},
          {'id': 'deepseek-chat'},
          {'id': '  '},
          {'foo': 'bar'},
        ],
      });
      expect(models, ['deepseek-chat', 'deepseek-reasoner']);
    });

    test('异常结构返回空列表', () {
      expect(AiProvider.parseModels(null), isEmpty);
      expect(AiProvider.parseModels({'data': 'x'}), isEmpty);
    });
  });

  group('AiSummaryHistory', () {
    AiSummaryHistoryEntry entry(
      String bvid,
      int cid, {
      int prompt = 0,
      int completion = 0,
    }) => AiSummaryHistoryEntry(
      bvid: bvid,
      cid: cid,
      title: '标题',
      upName: 'UP',
      cover: '',
      model: 'deepseek-chat',
      style: 'detailed',
      createdAt: 0,
      cacheKey: 'aiSummaryV1_${bvid}_$cid',
      promptTokens: prompt,
      completionTokens: completion,
    );

    test('记录 key 由 bvid 与 cid 组成', () {
      expect(AiSummaryHistory.entryKey('BV1', 2), 'aiSummaryMeta_BV1_2');
    });

    test('旧记录缺 token 字段时默认为 0', () {
      final parsed = AiSummaryHistoryEntry.tryParse({
        'bvid': 'BV1',
        'cid': 1,
        'cacheKey': 'k',
        'title': 't',
      });
      expect(parsed, isNotNull);
      expect(parsed!.bvid, 'BV1');
      expect(parsed.totalTokens, 0);
    });

    test('token 总计包含输入与输出', () {
      final item = entry('BV1', 1, prompt: 800, completion: 200);
      expect(item.totalTokens, 1000);
    });
  });

  group('formatTokenCount', () {
    test('按量级格式化', () {
      expect(formatTokenCount(999), '999 tokens');
      expect(formatTokenCount(1500), '1.5k tokens');
      expect(formatTokenCount(2500000), '2.50M tokens');
    });
  });

  group('AiUsage', () {
    test('累加输入与输出 token', () {
      const a = AiUsage(promptTokens: 800, completionTokens: 200);
      const b = AiUsage(promptTokens: 100, completionTokens: 50);
      final total = a + b;
      expect(total.promptTokens, 900);
      expect(total.completionTokens, 250);
      expect(total.totalTokens, 1150);
      expect(total.isEmpty, isFalse);
      expect(const AiUsage().isEmpty, isTrue);
    });
  });

  group('AiVideoShotService.frameIndexFor', () {
    const index = [0, 5, 10, 15];

    test('返回不超过目标时间的最后一帧', () {
      expect(AiVideoShotService.frameIndexFor(index, 7), 1);
      expect(AiVideoShotService.frameIndexFor(index, 10), 2);
      expect(AiVideoShotService.frameIndexFor(index, 999), 3);
    });

    test('早于第一帧时退回 0', () {
      expect(AiVideoShotService.frameIndexFor(index, -5), 0);
    });

    test('空列表返回 null', () {
      expect(AiVideoShotService.frameIndexFor(const [], 5), isNull);
    });
  });
}
