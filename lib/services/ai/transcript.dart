import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/http/video.dart';
import 'package:PiliPlus/models_new/video/video_play_info/subtitle.dart';

class AiSegment {
  const AiSegment({
    required this.start,
    required this.end,
    required this.text,
  });

  /// 起始时间（秒）
  final int start;

  /// 结束时间（秒）
  final int end;

  final String text;

  AiSegment copyWith({int? start, int? end, String? text}) => AiSegment(
    start: start ?? this.start,
    end: end ?? this.end,
    text: text ?? this.text,
  );
}

class AiTranscript {
  const AiTranscript({required this.language, required this.segments});

  final String language;
  final List<AiSegment> segments;
}

class AiTranscriptException implements Exception {
  const AiTranscriptException(this.message);

  final String message;

  @override
  String toString() => message;
}

abstract final class AiTranscriptService {
  /// 获取当前视频的字幕分段。
  ///
  /// [known] 为播放页已经拿到的字幕列表，为空时会重新请求一次 playInfo。
  static Future<AiTranscript> load({
    required String bvid,
    required int cid,
    List<Subtitle>? known,
  }) async {
    var subtitles = known ?? const <Subtitle>[];
    if (subtitles.isEmpty) {
      final fetched = await _fetchSubtitles(bvid, cid);
      if (fetched == null) {
        throw const AiTranscriptException('字幕信息获取失败，请稍后重试');
      }
      subtitles = fetched;
    }
    if (subtitles.isEmpty) {
      throw const AiTranscriptException('该视频没有可用字幕，无法生成 AI 总结');
    }
    final track = _pick(subtitles);
    if (track == null) {
      throw const AiTranscriptException(
        '字幕轨需要登录后才能使用，请先登录后再试',
      );
    }
    final segments = await VideoHttp.getSubtitleSegments(
      track.subtitleUrl!,
    );
    if (segments == null || segments.isEmpty) {
      throw const AiTranscriptException('字幕内容获取失败，请稍后重试');
    }
    final result = <AiSegment>[
      for (final item in segments)
        if (item.text.isNotEmpty)
          AiSegment(start: item.start, end: item.end, text: item.text),
    ];
    if (result.isEmpty) {
      throw const AiTranscriptException('字幕内容为空，无法生成总结');
    }
    return AiTranscript(
      language: track.lanDoc ?? track.lan,
      segments: result,
    );
  }

  static Future<List<Subtitle>?> _fetchSubtitles(
    String bvid,
    int cid,
  ) async {
    final res = await VideoHttp.playInfo(bvid: bvid, cid: cid);
    if (res case Success(:final response)) {
      return response.subtitle?.subtitles ?? const <Subtitle>[];
    }
    return null;
  }

  /// 优先级：人工中文 > AI 中文 > 任意中文 > 任意可用
  static Subtitle? _pick(List<Subtitle> subtitles) {
    final usable = <Subtitle>[
      for (final subtitle in subtitles)
        if (subtitle.subtitleUrl?.isNotEmpty ?? false) subtitle,
    ];
    if (usable.isEmpty) return null;
    bool isZh(Subtitle subtitle) {
      final lan = subtitle.lan.toLowerCase();
      return lan.startsWith('zh') || lan == 'ai-zh';
    }

    for (final subtitle in usable) {
      if (isZh(subtitle) && !subtitle.isAi) return subtitle;
    }
    for (final subtitle in usable) {
      if (isZh(subtitle)) return subtitle;
    }
    return usable.first;
  }
}
