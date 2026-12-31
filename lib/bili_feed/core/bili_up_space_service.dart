import 'package:PiliPlus/grpc/bilibili/app/interfaces/v1.pb.dart'
    show Arc, SearchArchiveReply;
import 'package:PiliPlus/grpc/space.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/http/search.dart';
import 'package:PiliPlus/models/common/search/search_type.dart';
import 'package:PiliPlus/models/search/result.dart';
import 'package:PiliPlus/pages/search_panel/video/widgets/video_search_filter_sheet.dart';
import 'package:PiliPlus/utils/duration_utils.dart';
import 'package:PiliPlus/utils/em.dart';
import 'package:PiliPlus/utils/id_utils.dart';
import 'package:fixnum/fixnum.dart' show Int64;
import 'package:flutter/foundation.dart';

/// 搜索 UP 主点选弹窗使用的轻量候选模型
class BiliUpSearchCandidate {
  final int mid;
  final String name;
  final String face;
  final int fans;
  final int videos;
  final String sign;

  const BiliUpSearchCandidate({
    required this.mid,
    required this.name,
    required this.face,
    required this.fans,
    required this.videos,
    required this.sign,
  });
}

/// 空间投稿单页拉取结果
class BiliUpSpacePageResult {
  final List<SearchVideoItemModel> items;
  final int total;

  /// 本页按发布时间倒序扫描后是否已越过 `pubBegin` 下界（可提前结束翻页）
  final bool reachedPubBeginBoundary;

  /// 服务端返回的原始条数（用于判断是否已到底）
  final int rawCount;

  const BiliUpSpacePageResult({
    required this.items,
    required this.total,
    required this.reachedPubBeginBoundary,
    required this.rawCount,
  });
}

typedef UpSpaceUserSearcher =
    Future<LoadingState<SearchUserData>> Function(String keyword);

typedef UpSpaceArchiveFetcher =
    Future<LoadingState<SearchArchiveReply>> Function({
      required int mid,
      required int pn,
      required int ps,
    });

/// 「UP 主精选」频道专用的 UP 主搜索与空间投稿 gRPC 拉取服务
abstract final class BiliUpSpaceService {
  static const int defaultPageSize = 20;
  static final RegExp _htmlTagRe = RegExp(r'<[^>]*>');

  @visibleForTesting
  static UpSpaceUserSearcher? debugSearchUserFetcher;

  @visibleForTesting
  static UpSpaceArchiveFetcher? debugSpaceArchiveFetcher;

  @visibleForTesting
  static void resetForTest() {
    debugSearchUserFetcher = null;
    debugSpaceArchiveFetcher = null;
  }

  /// 规范化错误文案：避免空字符串/null，并在 Release 构建仅返回 `code` 时保留错误码以支持风控识别
  static String formatErrorMessage(
    String? errMsg, {
    int? code,
    required String fallback,
  }) {
    final trimmed = errMsg?.trim() ?? '';
    if (trimmed.isEmpty) {
      return code != null ? '$fallback ($code)' : fallback;
    }
    if (code != null && !trimmed.contains(code.toString())) {
      return '$trimmed ($code)';
    }
    return trimmed;
  }

  static Error _normalizeError(LoadingState<dynamic> res, String fallback) {
    if (res is Error) {
      return Error(
        formatErrorMessage(res.errMsg, code: res.code, fallback: fallback),
        code: res.code,
      );
    }
    return Error(fallback);
  }

  static String _sanitizeSearchText(String? raw) {
    if (raw == null || raw.isEmpty) return '';
    final stripped = raw.replaceAll(_htmlTagRe, '');
    return Em.parseHtml(stripped).replaceAll('&#39;', "'").trim();
  }

  /// 规范化 UP 主头像 URL（补齐协议头，避免 `//i0.hdslb.com/...` 加载失败）
  static String normalizeFaceUrl(String? raw) {
    final trimmed = raw?.trim() ?? '';
    if (trimmed.isEmpty) return '';
    if (trimmed.startsWith('//')) return 'https:$trimmed';
    if (trimmed.startsWith('http://')) {
      return 'https://${trimmed.substring(7)}';
    }
    return trimmed;
  }

  /// 按关键词搜索 UP 主（供「UP 主精选」频道设置页弹窗点选添加）
  static Future<LoadingState<List<BiliUpSearchCandidate>>> searchUsers(
    String keyword,
  ) async {
    final trimmed = keyword.trim();
    if (trimmed.isEmpty) {
      return const Success(<BiliUpSearchCandidate>[]);
    }
    final res = debugSearchUserFetcher != null
        ? await debugSearchUserFetcher!(trimmed)
        : await SearchHttp.searchByType<SearchUserData>(
            searchType: SearchType.bili_user,
            keyword: trimmed,
            page: 1,
            onSuccess: (_) {},
          );

    if (res case Success(:final response)) {
      final list = response.list ?? const <SearchUserItemModel>[];
      final candidates = <BiliUpSearchCandidate>[];
      final seenMids = <int>{};
      for (final user in list) {
        final mid = user.mid;
        if (mid == null || mid <= 0 || !seenMids.add(mid)) continue;
        final name = _sanitizeSearchText(user.uname);
        if (name.isEmpty) continue;
        candidates.add(
          BiliUpSearchCandidate(
            mid: mid,
            name: name,
            face: normalizeFaceUrl(user.upic),
            fans: user.fans ?? 0,
            videos: user.videos ?? 0,
            sign: _sanitizeSearchText(user.usign),
          ),
        );
      }
      return Success(candidates);
    }

    return _normalizeError(res, '搜索UP主失败');
  }

  /// 将空间 gRPC 返回的 [Arc] 转换为通用 [SearchVideoItemModel]（保留完整 stat 以支持品质评分）
  static SearchVideoItemModel arcToSearchVideoItem(Arc item) {
    final arc = item.archive;
    final aid = arc.aid.toInt();
    final bvid = aid > 0 ? IdUtils.av2bv(aid) : '';
    final durationSec = arc.duration.toInt();
    final firstCid = arc.firstCid.toInt();
    final rawTag = arc.tag.trim();
    final tag = rawTag.isNotEmpty
        ? rawTag
        : arc.tags.where((t) => t.trim().isNotEmpty).join(',');
    final uri = item.uri.trim();
    final redirectUrl = arc.redirectUrl.trim();
    final arcurl = uri.isNotEmpty ? uri : redirectUrl;
    final bool isCharging =
        arc.rights.arcPay == 1 ||
        arc.rights.ugcPay == 1 ||
        item.badges.any((b) => b.contains('充电'));
    final model = SearchVideoItemModel.fromJson({
      'id': aid,
      'aid': aid,
      'bvid': bvid,
      'title': arc.title,
      'description': arc.desc,
      'pic': arc.pic,
      'pubdate': arc.pubdate.toInt(),
      'senddate': arc.ctime.toInt(),
      'duration': DurationUtils.formatDuration(durationSec),
      'typename': arc.typeName,
      if (tag.isNotEmpty) 'tag': tag,
      if (arcurl.isNotEmpty) 'arcurl': arcurl,
      'mid': arc.author.mid.toInt(),
      'author': arc.author.name,
      'upic': arc.author.face,
      'play': arc.stat.view,
      'danmaku': arc.stat.danmaku,
      'favorites': arc.stat.fav,
      'review': arc.stat.reply,
      'like': arc.stat.like,
      'type': item.isPugv ? 'ketang' : 'video',
      'is_charging_arc': isCharging,
    })
      ..duration = durationSec
      // gRPC 返回的 arc.title 已是纯文本，避免被 SearchVideoItemModel.fromJson 中的 Em.regTitle 误当作 HTML 解析
      ..title = arc.title
      ..titleList = [(isEm: false, text: arc.title)];
    if (firstCid > 0) {
      model.cid = firstCid;
    }
    if (redirectUrl.isNotEmpty) {
      model.redirectUrl = redirectUrl;
    }
    return model;
  }

  /// 对单页空间投稿执行发布时间区间过滤，并判断是否已越过 `pubBegin` 下界
  static ({List<SearchVideoItemModel> filtered, bool reachedPubBeginBoundary})
  filterByPubTime(
    List<SearchVideoItemModel> items, {
    int? pubBegin,
    int? pubEnd,
    bool isFirstPage = true,
  }) {
    if (pubBegin == null && pubEnd == null) {
      return (filtered: items, reachedPubBeginBoundary: false);
    }

    final filtered = <SearchVideoItemModel>[];
    for (final item in items) {
      final pub = item.pubdate;
      if (VideoSearchFilterHelper.matchesPubTimeFilter(
        pubdate: pub,
        pubBegin: pubBegin,
        pubEnd: pubEnd,
      )) {
        filtered.add(item);
      }
    }

    // 空间投稿按发布时间倒序返回（第 1 页第 1 条可能是置顶旧视频）：
    // 从尾部向前查找最后一条具备有效 pubdate (> 0) 的非置顶条目，
    // 当其早于 pubBegin 时即可提前结束翻页。
    bool reachedBoundary = false;
    if (pubBegin != null && items.isNotEmpty) {
      final int minIndex = isFirstPage ? 1 : 0;
      for (int i = items.length - 1; i >= minIndex; i--) {
        final pub = items[i].pubdate ?? 0;
        if (pub > 0) {
          reachedBoundary = pub < pubBegin;
          break;
        }
      }
    }

    return (
      filtered: filtered,
      reachedPubBeginBoundary: reachedBoundary,
    );
  }

  /// 直接通过持久化的 `mid` 拉取单页空间投稿（0 反查请求、无 50 页上限）
  static Future<LoadingState<BiliUpSpacePageResult>> fetchSpacePage({
    required int mid,
    required int pn,
    int ps = defaultPageSize,
    int? pubBegin,
    int? pubEnd,
  }) async {
    final res = debugSpaceArchiveFetcher != null
        ? await debugSpaceArchiveFetcher!(mid: mid, pn: pn, ps: ps)
        : await SpaceGrpc.searchArchive(
            mid: Int64(mid),
            keyword: '',
            pn: pn,
            ps: Int64(ps),
          );

    if (res case Success(:final response)) {
      final rawItems = response.archives
          .map(arcToSearchVideoItem)
          .toList(growable: false);
      final timeFiltered = filterByPubTime(
        rawItems,
        pubBegin: pubBegin,
        pubEnd: pubEnd,
        isFirstPage: pn == 1,
      );
      return Success(
        BiliUpSpacePageResult(
          items: timeFiltered.filtered,
          total: response.total.toInt(),
          reachedPubBeginBoundary: timeFiltered.reachedPubBeginBoundary,
          rawCount: rawItems.length,
        ),
      );
    }

    return _normalizeError(res, '空间投稿请求失败');
  }
}
