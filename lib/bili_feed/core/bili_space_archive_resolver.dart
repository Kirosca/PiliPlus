import 'dart:convert';

import 'package:PiliPlus/bili_feed/core/bili_filter_engine.dart';
import 'package:PiliPlus/grpc/bilibili/app/interfaces/v1.pb.dart'
    show Arc, SearchArchiveReply;
import 'package:PiliPlus/grpc/space.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/http/search.dart';
import 'package:PiliPlus/models/common/search/search_type.dart';
import 'package:PiliPlus/models/search/result.dart';
import 'package:PiliPlus/pages/search_panel/video/widgets/video_search_filter_sheet.dart';
import 'package:PiliPlus/utils/duration_utils.dart';
import 'package:PiliPlus/utils/id_utils.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:fixnum/fixnum.dart' show Int64;
import 'package:flutter/foundation.dart';

/// 命中空间 gRPC 直连条件的结构化目标
class SpaceArchiveTarget {
  /// 直接由 `@纯数字UID` 解析出的 UP 主 mid（为 null 时需通过 [exactAuthorName] 精确查询）
  final int? mid;

  /// 引号精确 UP 主名称（已归一化为简体小写）
  final String? exactAuthorName;

  /// 规则中附带的正向标题关键词（拼为空格分隔串传给 `SpaceGrpc.searchArchive`，无则传 `''`）
  final String spaceKeyword;

  const SpaceArchiveTarget({
    this.mid,
    this.exactAuthorName,
    required this.spaceKeyword,
  });

  bool get isUidTarget => mid != null && mid! > 0;
}

/// 空间投稿单页拉取结果
class SpaceArchivePageResult {
  final List<SearchVideoItemModel> items;
  final int total;

  /// 本页按发布时间倒序扫描后是否已越过 `pubBegin` 下界（可提前结束翻页）
  final bool reachedPubBeginBoundary;

  /// 服务端返回的原始条数（用于判断是否已到底）
  final int rawCount;

  const SpaceArchivePageResult({
    required this.items,
    required this.total,
    required this.reachedPubBeginBoundary,
    required this.rawCount,
  });
}

typedef SpaceUserSearcher =
    Future<LoadingState<SearchUserData>> Function(String keyword);

typedef SpaceArchiveFetcher =
    Future<LoadingState<SearchArchiveReply>> Function({
      required int mid,
      required String keyword,
      required int pn,
      required int ps,
    });

/// `@UP主` 精确规则直连空间 gRPC（`SpaceGrpc.searchArchive`）解析、缓存与适配服务
///
/// 触发规则（严格防止误拉）：
/// 1. 仅限单个正向分支且该分支内仅有 1 个正向 `@` 词元；
/// 2. 该 `@` 词元必须为 **纯数字 UID**（如 `@946974`）或 **引号精确 UP 名**（如 `@"影视飓风"` / `@“影视飓风”`）；
/// 3. UP 名解析采用完全相等匹配（重名取粉丝最高），命中后写入 `localCache` 缓存 7 天；
///    查无完全匹配或 gRPC 报错时返回 `null`/错误，由调用方自动静默降级至原通用搜索。
abstract final class BiliSpaceArchiveResolver {
  static const String _cacheKey = 'bili_up_mid_cache_v1';
  static const int _maxCacheEntries = 500;
  static const Duration _cacheTtl = Duration(days: 7);
  static const int defaultPageSize = 20;

  static final RegExp _pureDigitsRe = RegExp(r'^\d+$');

  /// `cleanAuthorName -> {mid, updatedAtMs}`
  static final Map<String, ({int mid, int updatedAtMs})> _midCache = {};
  static bool _cacheLoaded = false;

  /// 单次会话内的负缓存（查无完全匹配的 UP 名），避免翻页/重试反复打用户搜索接口
  static final Set<String> _negativeCache = {};

  @visibleForTesting
  static SpaceUserSearcher? debugSearchUserFetcher;

  @visibleForTesting
  static SpaceArchiveFetcher? debugSpaceArchiveFetcher;

  @visibleForTesting
  static void resetForTest() {
    _midCache.clear();
    _negativeCache.clear();
    _cacheLoaded = false;
    debugSearchUserFetcher = null;
    debugSpaceArchiveFetcher = null;
  }

  /// 解析关键词是否满足空间 gRPC 直连条件；不满足返回 `null`
  static SpaceArchiveTarget? parseTarget(String keyword) {
    final query = BiliFilterEngine.parseSearchQuery(keyword);
    if (!query.hasRules || query.branches.length != 1) {
      return null;
    }

    final branch = query.branches.first;
    final authorTokens = branch
        .where((t) => t.target == FilterTarget.author && !t.isNeg)
        .toList();
    if (authorTokens.length != 1) {
      return null;
    }

    final authorToken = authorTokens.first;
    if (authorToken.val.isEmpty) {
      return null;
    }

    final titleTerms = branch
        .where((t) => t.target == FilterTarget.title && !t.isNeg && t.val.isNotEmpty)
        .map((t) => t.val)
        .toSet()
        .toList();
    final spaceKeyword = titleTerms.join(' ');

    // 情况 1：@ 后为纯数字 -> 直接判定为 UP 主 UID
    if (_pureDigitsRe.hasMatch(authorToken.val)) {
      final parsedMid = int.tryParse(authorToken.val);
      if (parsedMid != null && parsedMid > 0) {
        return SpaceArchiveTarget(
          mid: parsedMid,
          spaceKeyword: spaceKeyword,
        );
      }
      return null;
    }

    // 情况 2：@"UP主名" 引号精确匹配语法
    if (authorToken.isExact) {
      return SpaceArchiveTarget(
        exactAuthorName: authorToken.val,
        spaceKeyword: spaceKeyword,
      );
    }

    // 普通不带引号的模糊 @UP名 不触发空间直连，继续走原有通用搜索
    return null;
  }

  static void _ensureCacheLoaded() {
    if (_cacheLoaded) return;
    _cacheLoaded = true;
    _midCache.clear();
    try {
      final raw = GStorage.localCache.get(_cacheKey);
      if (raw is String && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          final nowMs = DateTime.now().millisecondsSinceEpoch;
          decoded.forEach((k, v) {
            if (k is String && v is Map) {
              final mid = v['m'];
              final ts = v['t'];
              if (mid is int &&
                  mid > 0 &&
                  ts is int &&
                  nowMs - ts <= _cacheTtl.inMilliseconds) {
                _midCache[k] = (mid: mid, updatedAtMs: ts);
              }
            }
          });
        }
      }
    } catch (_) {}
  }

  static void _saveCache() {
    try {
      if (_midCache.length > _maxCacheEntries) {
        final sorted = _midCache.entries.toList()
          ..sort((a, b) => b.value.updatedAtMs.compareTo(a.value.updatedAtMs));
        _midCache
          ..clear()
          ..addEntries(sorted.take(_maxCacheEntries));
      }
      final payload = jsonEncode({
        for (final e in _midCache.entries)
          e.key: {'m': e.value.mid, 't': e.value.updatedAtMs},
      });
      GStorage.localCache.put(_cacheKey, payload);
    } catch (_) {}
  }

  /// 解析目标 UP 主的 `mid`；若查无完全匹配账号则返回 `null`（调用方应降级通用搜索）
  static Future<int?> resolveMid(SpaceArchiveTarget target) async {
    if (target.mid != null && target.mid! > 0) {
      return target.mid;
    }
    final exactName = target.exactAuthorName;
    if (exactName == null || exactName.isEmpty) {
      return null;
    }

    _ensureCacheLoaded();
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final cached = _midCache[exactName];
    if (cached != null && nowMs - cached.updatedAtMs <= _cacheTtl.inMilliseconds) {
      return cached.mid;
    }
    if (_negativeCache.contains(exactName)) {
      return null;
    }

    final res = debugSearchUserFetcher != null
        ? await debugSearchUserFetcher!(exactName)
        : await SearchHttp.searchByType<SearchUserData>(
            searchType: SearchType.bili_user,
            keyword: exactName,
            page: 1,
            onSuccess: (_) {},
          );

    if (res case Success(:final response)) {
      final list = response.list;
      if (list != null && list.isNotEmpty) {
        SearchUserItemModel? bestMatch;
        for (final user in list) {
          final mid = user.mid;
          if (mid == null || mid <= 0) continue;
          final cleanUname = BiliFilterEngine.cleanText(user.uname ?? '');
          if (cleanUname != exactName) continue;
          if (bestMatch == null ||
              (user.fans ?? 0) > (bestMatch.fans ?? 0)) {
            bestMatch = user;
          }
        }
        if (bestMatch != null && bestMatch.mid != null) {
          _midCache[exactName] = (
            mid: bestMatch.mid!,
            updatedAtMs: nowMs,
          );
          _saveCache();
          return bestMatch.mid!;
        }
      }
      // 接口成功但无完全同名账号 -> 记入会话负缓存并降级
      _negativeCache.add(exactName);
      return null;
    }

    // 网络异常时不写入负缓存，方便下次重试，本次降级通用搜索
    return null;
  }

  /// 将空间 gRPC 返回的 [Arc] 转换为通用 [SearchVideoItemModel]（保留完整 stat 以支持品质评分）
  static SearchVideoItemModel arcToSearchVideoItem(Arc item) {
    final arc = item.archive;
    final aid = arc.aid.toInt();
    final bvid = IdUtils.av2bv(aid);
    final durationSec = arc.duration.toInt();
    return SearchVideoItemModel.fromJson({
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
      'mid': arc.author.mid.toInt(),
      'author': arc.author.name,
      'upic': arc.author.face,
      'play': arc.stat.view,
      'danmaku': arc.stat.danmaku,
      'favorites': arc.stat.fav,
      'review': arc.stat.reply,
      'like': arc.stat.like,
      'type': item.isPugv ? 'ketang' : 'video',
      'is_charging_arc': arc.rights.arcPay == 1,
    })..duration = durationSec;
  }

  /// 对单页空间投稿执行发布时间区间过滤，并判断是否已越过 `pubBegin` 下界
  static ({List<SearchVideoItemModel> filtered, bool reachedPubBeginBoundary})
  filterByPubTime(
    List<SearchVideoItemModel> items, {
    int? pubBegin,
    int? pubEnd,
  }) {
    if (pubBegin == null && pubEnd == null) {
      return (filtered: items, reachedPubBeginBoundary: false);
    }

    final filtered = <SearchVideoItemModel>[];
    int olderThanBeginCount = 0;
    for (final item in items) {
      final pub = item.pubdate;
      if (pub != null && pub > 0 && pubBegin != null && pub < pubBegin) {
        olderThanBeginCount++;
      }
      if (VideoSearchFilterHelper.matchesPubTimeFilter(
        pubdate: pub,
        pubBegin: pubBegin,
        pubEnd: pubEnd,
      )) {
        filtered.add(item);
      }
    }

    // 空间投稿按发布时间倒序返回（第 1 条可能是置顶旧视频），
    // 当本页末条早于 pubBegin（且本页非仅 1 条置顶视频）时即可提前结束翻页。
    final bool lastIsOlder =
        pubBegin != null &&
        items.isNotEmpty &&
        (items.last.pubdate ?? 0) > 0 &&
        items.last.pubdate! < pubBegin;
    final bool reachedBoundary =
        lastIsOlder && (items.length > 1 || olderThanBeginCount > 0);

    return (
      filtered: filtered,
      reachedPubBeginBoundary: reachedBoundary,
    );
  }

  /// 拉取单页空间投稿并转换为 [SearchVideoItemModel] 列表
  static Future<LoadingState<SpaceArchivePageResult>> fetchPage({
    required int mid,
    required String keyword,
    required int pn,
    int ps = defaultPageSize,
    int? pubBegin,
    int? pubEnd,
  }) async {
    final res = debugSpaceArchiveFetcher != null
        ? await debugSpaceArchiveFetcher!(
            mid: mid,
            keyword: keyword,
            pn: pn,
            ps: ps,
          )
        : await SpaceGrpc.searchArchive(
            mid: Int64(mid),
            keyword: keyword,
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
      );
      return Success(
        SpaceArchivePageResult(
          items: timeFiltered.filtered,
          total: response.total.toInt(),
          reachedPubBeginBoundary: timeFiltered.reachedPubBeginBoundary,
          rawCount: rawItems.length,
        ),
      );
    }

    return Error(res is Error ? res.errMsg : '空间投稿请求失败');
  }
}
