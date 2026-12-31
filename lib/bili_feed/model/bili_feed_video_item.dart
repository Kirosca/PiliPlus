import 'package:PiliPlus/models/horizontal_video_model.dart';
import 'package:PiliPlus/models/model_rec_video_item.dart';
import 'package:PiliPlus/models/model_video.dart';
import 'package:PiliPlus/models/search/result.dart';
import 'package:PiliPlus/models_new/video/video_detail/dimension.dart';

int? _parseInt(dynamic value) {
  if (value == null) return null;
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) {
    final trimmed = value.trim();
    return int.tryParse(trimmed) ?? double.tryParse(trimmed)?.toInt();
  }
  return null;
}

String? _parseString(dynamic value) {
  if (value == null) return null;
  if (value is String) return value;
  if (value is num || value is bool) return value.toString();
  return null;
}

/// 选推视频作者信息模型（继承通用 BaseOwner 以复用视频卡片组件）
class BiliFeedOwner extends BaseOwner {
  BiliFeedOwner({int? mid, String? name}) {
    this.mid = mid;
    this.name = name;
  }

  Map<String, dynamic> toJson() => {
    'mid': mid,
    'name': name,
  };

  factory BiliFeedOwner.fromJson(Map<String, dynamic> json) => BiliFeedOwner(
    mid: _parseInt(json['mid']),
    name: _parseString(json['name']),
  );
}

/// 选推视频统计数据模型（播放量、弹幕数、点赞数、收藏数、评论数）
class BiliFeedStat extends BaseStat {
  int? favorite;
  int? reply;

  BiliFeedStat({
    int? view,
    int? danmu,
    int? like,
    this.favorite,
    this.reply,
  }) {
    this.view = view;
    this.danmu = danmu;
    this.like = like;
  }

  Map<String, dynamic> toJson() => {
    'view': view,
    'danmu': danmu,
    'like': like,
    if (favorite != null) 'favorite': favorite,
    if (reply != null) 'reply': reply,
  };

  factory BiliFeedStat.fromJson(Map<String, dynamic> json) => BiliFeedStat(
    view: _parseInt(json['view']),
    danmu: _parseInt(json['danmu']),
    like: _parseInt(json['like']),
    favorite: _parseInt(json['favorite']),
    reply: _parseInt(json['reply']),
  );
}

/// 选推信息流视频卡片模型（继承 BaseRcmdVideoItemModel 并实现 HorizontalVideoModel，
/// 同时兼容通用 VideoCardV 竖卡与 VideoCardH 横卡渲染）
class BiliFeedVideoItemModel extends BaseRcmdVideoItemModel
    implements HorizontalVideoModel {
  @override
  bool? isPugv;
  @override
  int? seasonId;
  @override
  int? roomId;
  @override
  bool? isLive;
  @override
  Dimension? dimension;
  @override
  String? badge;
  @override
  num? progress;
  @override
  String? redirectUrl;
  @override
  List<({bool isEm, String text})>? titleList;

  /// 命中该视频的选推规则关键词（用于溯源）
  String? fromKeyword;

  /// 视频分区名称（供品质评分使用；旧缓存缺失时为 null）
  String? typename;

  /// 视频标签（逗号分隔字符串，供品质评分使用；旧缓存缺失时为 null）
  String? tag;

  BiliFeedVideoItemModel({
    required String title,
    String? bvid,
    int? aid,
    int? cid,
    String? cover,
    int duration = -1,
    int? pubdate,
    BaseOwner? owner,
    BaseStat? stat,
    String? goto = 'av',
    String? uri,
    String? rcmdReason,
    this.fromKeyword,
    this.typename,
    this.tag,
  }) {
    this.title = title;
    this.bvid = bvid;
    this.aid = aid;
    this.cid = cid;
    this.cover = cover;
    this.duration = duration;
    this.pubdate = pubdate;
    this.owner = owner ?? BiliFeedOwner();
    this.stat = stat ?? BiliFeedStat();
    this.goto = goto ?? 'av';
    this.uri = uri;
    this.rcmdReason = rcmdReason;
  }

  /// 将搜索接口返回的 SearchVideoItemModel 转换为选推卡片模型
  factory BiliFeedVideoItemModel.fromSearchItem(
    SearchVideoItemModel item, [
    String? keyword,
  ]) {
    final searchStat = item.stat;
    return BiliFeedVideoItemModel(
      title: item.title,
      bvid: item.bvid,
      aid: item.aid,
      cid: item.cid,
      cover: item.cover,
      duration: item.duration,
      pubdate: item.pubdate,
      owner: BiliFeedOwner(mid: item.owner.mid, name: item.owner.name),
      stat: BiliFeedStat(
        view: item.stat.view,
        danmu: item.stat.danmu,
        like: item.stat.like,
        favorite: searchStat is SearchStat ? searchStat.favorite : null,
        reply: searchStat is SearchStat ? searchStat.reply : null,
      ),
      goto: 'av',
      uri: item.arcurl,
      fromKeyword: keyword,
      typename: item.typename,
      tag: item.tag,
    );
  }

  Map<String, dynamic> toJson() => {
    'title': title,
    'bvid': bvid,
    'aid': aid,
    'cid': cid,
    'cover': cover,
    'duration': duration,
    'pubdate': pubdate,
    'owner': (owner is BiliFeedOwner)
        ? (owner as BiliFeedOwner).toJson()
        : {'mid': owner.mid, 'name': owner.name},
    'stat': (stat is BiliFeedStat)
        ? (stat as BiliFeedStat).toJson()
        : {'view': stat.view, 'danmu': stat.danmu, 'like': stat.like},
    'goto': goto,
    'uri': uri,
    'rcmdReason': rcmdReason,
    'fromKeyword': fromKeyword,
    if (typename != null) 'typename': typename,
    if (tag != null) 'tag': tag,
  };

  factory BiliFeedVideoItemModel.fromJson(Map<String, dynamic> json) =>
      BiliFeedVideoItemModel(
        title: _parseString(json['title']) ?? '',
        bvid: _parseString(json['bvid']),
        aid: _parseInt(json['aid']),
        cid: _parseInt(json['cid']),
        cover: _parseString(json['cover']),
        duration: _parseInt(json['duration']) ?? -1,
        pubdate: _parseInt(json['pubdate']),
        owner: json['owner'] is Map
            ? BiliFeedOwner.fromJson(
                Map<String, dynamic>.from(json['owner'] as Map),
              )
            : null,
        stat: json['stat'] is Map
            ? BiliFeedStat.fromJson(
                Map<String, dynamic>.from(json['stat'] as Map),
              )
            : null,
        goto: _parseString(json['goto']) ?? 'av',
        uri: _parseString(json['uri']),
        rcmdReason: _parseString(json['rcmdReason']),
        fromKeyword: _parseString(json['fromKeyword']),
        typename: _parseString(json['typename']),
        tag: _parseString(json['tag']),
      );
}

// 别名保证 100% 向后兼容
typedef CuratedVideoItemModel = BiliFeedVideoItemModel;
typedef CuratedOwner = BiliFeedOwner;
typedef CuratedStat = BiliFeedStat;
