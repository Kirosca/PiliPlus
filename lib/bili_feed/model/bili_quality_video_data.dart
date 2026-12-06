import 'package:PiliPlus/bili_feed/model/bili_feed_video_item.dart';
import 'package:PiliPlus/grpc/bilibili/app/archive/v1.pb.dart' as archive_pb;
import 'package:PiliPlus/grpc/bilibili/app/interfaces/v1.pb.dart'
    as interfaces_pb;
import 'package:PiliPlus/models/model_hot_video_item.dart';
import 'package:PiliPlus/models/search/result.dart';

/// 品质评分引擎的统一视频输入模型
///
/// 当核心四项（[play]、[like]、[favorites]、[review]）任一缺失或 [play] <= 0 时，
/// 评分引擎严格返回 `null`（不降级估算、不展示徽章）。
class QualityVideoData {
  final int? play;
  final int? like;
  final int? favorites;
  final int? review;
  final int? danmaku;
  final int? duration;
  final int? pubdate;
  final String? title;
  final String? tag;
  final String? typename;

  const QualityVideoData({
    this.play,
    this.like,
    this.favorites,
    this.review,
    this.danmaku,
    this.duration,
    this.pubdate,
    this.title,
    this.tag,
    this.typename,
  });

  /// 数据是否满足完整评分前提
  bool get hasRequiredStats =>
      play != null &&
      play! > 0 &&
      like != null &&
      favorites != null &&
      review != null;

  /// 搜索页（综合 / 视频）适配器
  factory QualityVideoData.fromSearchItem(SearchVideoItemModel item) {
    final stat = item.stat;
    return QualityVideoData(
      play: stat.view,
      like: stat.like,
      favorites: stat is SearchStat ? stat.favorite : null,
      review: stat is SearchStat ? stat.reply : null,
      danmaku: stat.danmu,
      duration: item.duration > 0 ? item.duration : null,
      pubdate: item.pubdate,
      title: item.title,
      tag: item.tag,
      typename: item.typename,
    );
  }

  /// 选推页适配器（旧缓存缺 favorite/reply 时为 null，不显示徽章，刷新后补齐）
  factory QualityVideoData.fromFeedItem(BiliFeedVideoItemModel item) {
    final stat = item.stat;
    return QualityVideoData(
      play: stat.view,
      like: stat.like,
      favorites: stat is BiliFeedStat ? stat.favorite : null,
      review: stat is BiliFeedStat ? stat.reply : null,
      danmaku: stat.danmu,
      duration: item.duration > 0 ? item.duration : null,
      pubdate: item.pubdate,
      title: item.title,
      tag: item.tag,
      typename: item.typename,
    );
  }

  /// 热门 / 排行榜 / 相关视频 / 入站必刷 / 每周必看适配器
  factory QualityVideoData.fromHotItem(HotVideoItemModel item) {
    final stat = item.stat;
    return QualityVideoData(
      play: stat.view,
      like: stat.like,
      favorites: stat is HotStat ? stat.favorite : null,
      review: stat is HotStat ? stat.reply : null,
      danmaku: stat.danmu,
      duration: item.duration > 0 ? item.duration : null,
      pubdate: item.pubdate,
      title: item.title,
      tag: null,
      typename: item.tname,
    );
  }

  /// UP 主空间内视频搜索（gRPC `Arc.archive`）适配器
  factory QualityVideoData.fromGrpcArchive(archive_pb.Arc arc) {
    final stat = arc.stat;
    final cleanTitle = arc.title.replaceAll(RegExp(r'<[^>]*>'), '');
    final typeName = arc.typeName.trim();
    final tagStr = arc.tag.trim();
    return QualityVideoData(
      play: stat.view,
      like: stat.like,
      favorites: stat.fav,
      review: stat.reply,
      danmaku: stat.danmaku,
      duration: arc.duration.toInt() > 0 ? arc.duration.toInt() : null,
      pubdate: arc.pubdate.toInt() > 0 ? arc.pubdate.toInt() : null,
      title: cleanTitle,
      tag: tagStr.isNotEmpty ? tagStr : null,
      typename: typeName.isNotEmpty ? typeName : null,
    );
  }

  /// UP 主空间内视频搜索外层 `interfaces.v1.Arc` 快捷适配器
  factory QualityVideoData.fromSpaceSearchArc(interfaces_pb.Arc item) {
    return QualityVideoData.fromGrpcArchive(item.archive);
  }
}
