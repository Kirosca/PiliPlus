import 'dart:math';

import 'package:PiliPlus/models_new/video/video_play_info/subtitle.dart';
import 'package:PiliPlus/services/ai/ai_message.dart';
import 'package:PiliPlus/services/ai/ai_provider.dart';
import 'package:PiliPlus/services/ai/prompt.dart';
import 'package:PiliPlus/services/ai/request_chunker.dart';
import 'package:PiliPlus/services/ai/transcript.dart';
import 'package:PiliPlus/utils/duration_utils.dart';

class AiSummaryProgress {
  const AiSummaryProgress(this.stage);

  final String stage;
}

class AiSummaryService {
  const AiSummaryService({
    required this.provider,
    this.chunker = const AiChunker(),
    this.maxChunks = 20,
    this.mergeGroupSize = 3,
    this.maxMergeDepth = 6,
  });

  final AiProvider provider;
  final AiChunker chunker;
  final int maxChunks;
  final int mergeGroupSize;
  final int maxMergeDepth;

  Future<String> generate({
    required String bvid,
    required int cid,
    required String title,
    required String upName,
    required String style,
    required Set<String> formats,
    List<Subtitle>? subtitles,
    void Function(AiSummaryProgress progress)? onProgress,
  }) async {
    onProgress?.call(const AiSummaryProgress('正在获取字幕'));
    final transcript = await AiTranscriptService.load(
      bvid: bvid,
      cid: cid,
      known: subtitles,
    );

    final chunks = chunker.chunk(transcript.segments);
    if (chunks.isEmpty) {
      throw const AiTranscriptException('字幕内容为空，无法生成总结');
    }
    if (chunks.length > maxChunks) {
      throw AiTranscriptException(
        '视频字幕过长（${chunks.length} 段），暂不支持一次性总结',
      );
    }

    final notes = <String>[];
    for (var i = 0; i < chunks.length; i++) {
      onProgress?.call(
        AiSummaryProgress(
          chunks.length == 1 ? '正在生成总结' : '正在总结第 ${i + 1}/${chunks.length} 段',
        ),
      );
      notes.add(
        await provider.chat(
          messages: [
            const AiMessage.system(AiPrompt.system),
            AiMessage.user(
              AiPrompt.buildNote(
                title: title,
                upName: upName,
                segments: _formatSegments(chunks[i]),
                style: style,
                formats: formats,
              ),
            ),
          ],
        ),
      );
    }

    if (notes.length == 1) return notes.first;

    var current = notes;
    var depth = 0;
    while (current.length > 1 && depth < maxMergeDepth) {
      depth++;
      onProgress?.call(const AiSummaryProgress('正在合并分段笔记'));
      final next = <String>[];
      for (var i = 0; i < current.length; i += mergeGroupSize) {
        final group = current.sublist(
          i,
          min(i + mergeGroupSize, current.length),
        );
        if (group.length == 1) {
          next.add(group.first);
          continue;
        }
        next.add(
          await provider.chat(
            messages: [
              const AiMessage.system(AiPrompt.system),
              AiMessage.user(AiPrompt.buildMerge(group)),
            ],
          ),
        );
      }
      current = next;
    }
    return current.join('\n\n');
  }

  String _formatSegments(List<AiSegment> segments) => segments
      .map(
        (segment) =>
            '[${DurationUtils.formatDuration(segment.start)}] ${segment.text}',
      )
      .join('\n');
}
