import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/http/video.dart';
import 'package:PiliPlus/models_new/video/video_shot/data.dart';

class AiFrame {
  const AiFrame({
    required this.url,
    required this.x,
    required this.y,
    required this.cellWidth,
    required this.cellHeight,
    required this.spriteWidth,
    required this.spriteHeight,
  });

  final String url;
  final int x;
  final int y;
  final double cellWidth;
  final double cellHeight;
  final double spriteWidth;
  final double spriteHeight;
}

/// B 站视频快照（storyboard）读取。同一分P只请求一次。
abstract final class AiVideoShotService {
  static final Map<String, Future<VideoShotData?>> _cache = {};

  static Future<VideoShotData?> load(String bvid, int cid) {
    final key = '${bvid}_$cid';
    final cached = _cache[key];
    if (cached != null) return cached;
    final future = _fetch(bvid, cid);
    _cache[key] = future;
    future.then((data) {
      if (data == null) _cache.remove(key);
    });
    return future;
  }

  static Future<VideoShotData?> _fetch(String bvid, int cid) async {
    final res = await VideoHttp.videoshot(bvid: bvid, cid: cid);
    if (res case Success(:final response)) {
      if (response.image.isNotEmpty && response.index.isNotEmpty) {
        return response;
      }
    }
    return null;
  }

  /// 找到不超过 [seconds] 的最后一帧；早于第一帧时返回 0。
  static int? frameIndexFor(List<int> index, int seconds) {
    if (index.isEmpty) return null;
    var result = 0;
    for (var i = 0; i < index.length; i++) {
      if (index[i] <= seconds) {
        result = i;
      } else {
        break;
      }
    }
    return result;
  }

  static AiFrame? frameAt(VideoShotData data, int seconds) {
    final index = frameIndexFor(data.index, seconds);
    if (index == null) return null;
    final perImage = data.totalPerImage;
    if (perImage <= 0 || data.imgXLen <= 0) return null;
    final pageIndex = (index ~/ perImage).clamp(0, data.image.length - 1);
    final cell = index % perImage;
    return AiFrame(
      url: data.image[pageIndex],
      x: cell % data.imgXLen,
      y: cell ~/ data.imgXLen,
      cellWidth: data.imgXSize,
      cellHeight: data.imgYSize,
      spriteWidth: data.imgXLen * data.imgXSize,
      spriteHeight: data.imgYLen * data.imgYSize,
    );
  }
}
