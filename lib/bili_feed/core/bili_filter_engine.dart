import 'package:PiliPlus/bili_feed/core/bili_video_blacklist_service.dart';
import 'package:PiliPlus/bili_feed/core/chinese_converter.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_video_item.dart';
import 'package:PiliPlus/models/search/result.dart';
import 'package:PiliPlus/utils/global_data.dart';
import 'package:PiliPlus/utils/storage_pref.dart';

/// 过滤条件的作用目标维度：标题、视频标签、UP 主名称
enum FilterTarget { title, tag, author }

/// 词法解析后的单个过滤词元
class FilterToken {
  /// 是否为负向排除条件（以 `-` 开头）
  final bool isNeg;

  /// 匹配目标维度（标题 / Tag / UP 主）
  final FilterTarget target;

  /// 是否启用引号精确匹配
  final bool isExact;

  /// 清洗并归一化（转简体、小写）后的匹配文本
  final String val;

  const FilterToken({
    required this.isNeg,
    required this.target,
    required this.isExact,
    required this.val,
  });

  @override
  String toString() =>
      'FilterToken(isNeg: $isNeg, target: $target, isExact: $isExact, val: $val)';
}

/// 解析后的结构化布尔查询对象
class SearchFilterQuery {
  /// 全局排除条件列表（任意命中即剔除，优先级最高）
  final List<FilterToken> exclusions;

  /// `|` 分隔的正向分支列表（分支间为 OR 关系，分支内为 AND 关系）
  final List<List<FilterToken>> branches;

  /// 是否包含有效筛选规则
  final bool hasRules;

  const SearchFilterQuery({
    required this.exclusions,
    required this.branches,
    required this.hasRules,
  });
}

/// 预清洗后的本地选推视频索引条目（避免每次按键重复执行繁简转换与正则清洗）
class CleanedFeedItemFields {
  final String title;
  final String author;
  final String rawTags;
  final List<String> tagList;
  final Set<String> tagSet;

  const CleanedFeedItemFields({
    required this.title,
    required this.author,
    required this.rawTags,
    required this.tagList,
    required this.tagSet,
  });

  factory CleanedFeedItemFields.fromItem(BiliFeedVideoItemModel item) {
    final videoTitle = BiliFilterEngine.cleanText(item.title);
    final videoAuthor = BiliFilterEngine.cleanText(item.owner.name ?? '');
    final rawTags = BiliFilterEngine.cleanText(item.tag ?? '');
    final tagList = rawTags.isEmpty
        ? const <String>[]
        : rawTags
              .split(BiliFilterEngine.tagSplitRegex)
              .map((t) => t.trim())
              .where((t) => t.isNotEmpty)
              .toList(growable: false);
    return CleanedFeedItemFields(
      title: videoTitle,
      author: videoAuthor,
      rawTags: rawTags,
      tagList: tagList,
      tagSet: tagList.isEmpty ? const <String>{} : tagList.toSet(),
    );
  }
}

/// BiliFeed 统一过滤与关键词处理引擎（2.2 高级布尔逻辑架构：三维排除、| 分支、引号精确匹配）
abstract final class BiliFilterEngine {
  static final RegExp _htmlAposRegex = RegExp(r"&#x27;|&#39;|&apos;");
  static final RegExp _singleQuoteRegex = RegExp(
    r"[\u2018\u2019\u201A\u201B\uFF07`]",
  );
  static final RegExp _doubleQuoteRegex = RegExp(r'[\u201C\u201D\uFF02]');
  static final RegExp tagSplitRegex = RegExp(r'[,，、\s]+');

  /// 通用文本清洗：繁简归一化、HTML实体反转义与全角标点标准化
  static String cleanText(String str) {
    if (str.isEmpty) return '';
    String s = ChineseConverter.toSimplified(str);
    if (s.contains('&')) {
      s = s
          .replaceAll(_htmlAposRegex, "'")
          .replaceAll('&quot;', '"')
          .replaceAll('&amp;', '&')
          .replaceAll('&lt;', '<')
          .replaceAll('&gt;', '>');
    }
    bool hasSpecialPunct = false;
    for (int i = 0; i < s.length; i++) {
      final cu = s.codeUnitAt(i);
      if (cu == 0x60 ||
          (cu >= 0x2018 && cu <= 0x201D) ||
          cu == 0xFF02 ||
          cu == 0xFF03 ||
          cu == 0xFF07 ||
          cu == 0xFF0D ||
          cu == 0xFF20 ||
          cu == 0xFF5C) {
        hasSpecialPunct = true;
        break;
      }
    }
    if (hasSpecialPunct) {
      s = s
          .replaceAll(_singleQuoteRegex, "'")
          .replaceAll(_doubleQuoteRegex, '"')
          .replaceAll('\uFF5C', '|')
          .replaceAll('\uFF03', '#')
          .replaceAll('\uFF20', '@')
          .replaceAll('\uFF0D', '-');
    }
    return s.trim().toLowerCase();
  }

  /// 顶层按 `|` 切分 OR 分支（例如 `A B | C` 会拆分为 `["A B", "C"]`）
  /// 跳过单引号/双引号内部的 `|`，避免误切如 `"a|b" | c`
  static List<String> splitByTopLevelPipe(String str) {
    final branches = <String>[];
    final buffer = StringBuffer();
    bool inQuote = false;
    String quoteChar = '';

    for (int i = 0; i < str.length; i++) {
      final char = str[i];
      if (!inQuote && (char == '"' || char == "'")) {
        inQuote = true;
        quoteChar = char;
        buffer.write(char);
      } else if (inQuote && char == quoteChar) {
        inQuote = false;
        quoteChar = '';
        buffer.write(char);
      } else if (!inQuote && char == '|') {
        final segment = buffer.toString().trim();
        if (segment.isNotEmpty) branches.add(segment);
        buffer.clear();
      } else {
        buffer.write(char);
      }
    }
    final rest = buffer.toString().trim();
    if (rest.isNotEmpty) branches.add(rest);
    return branches;
  }

  /// 带引号容错的分支词法切词（将单个分支字符串拆分为独立词元列表）
  /// 支持将引号内的空格视为同一词元，例如 `-"ai 绘图"` 不会被空格拆开
  static List<String> tokenizeBranch(String branchStr) {
    final tokens = <String>[];
    final buffer = StringBuffer();
    bool inQuote = false;
    String quoteChar = '';

    void flush() {
      if (buffer.isNotEmpty) {
        tokens.add(buffer.toString());
        buffer.clear();
      }
    }

    for (int i = 0; i < branchStr.length; i++) {
      final char = branchStr[i];
      if (inQuote) {
        // 引号容错：若未闭合且遇空白后紧跟新操作符（@、#、-），自动截断当前未闭合 token
        if (RegExp(r'\s').hasMatch(char)) {
          final rest = branchStr.substring(i).trim();
          if (RegExp(r'^[-#@]').hasMatch(rest)) {
            flush();
            inQuote = false;
            quoteChar = '';
            continue;
          }
        }
        buffer.write(char);
        if (char == quoteChar) {
          inQuote = false;
          flush();
        }
      } else {
        if (char == '"' || char == "'") {
          final current = buffer.toString();
          if (current.isNotEmpty && !RegExp(r'^-?[@#]?$').hasMatch(current)) {
            flush();
          }
          inQuote = true;
          quoteChar = char;
          buffer.write(char);
        } else if (RegExp(r'\s').hasMatch(char)) {
          flush();
        } else {
          buffer.write(char);
        }
      }
    }
    flush();
    return tokens;
  }

  /// 单个 Token 解析：识别负向排除（-）、作用目标（#Tag / @UP / 标题）与引号精确度
  static FilterToken? parseToken(String rawToken) {
    String t = rawToken.trim();
    if (t.isEmpty) return null;

    bool isNeg = false;
    if (t.startsWith('-')) {
      isNeg = true;
      t = t.substring(1);
    }

    FilterTarget target = FilterTarget.title;
    if (t.startsWith('#')) {
      target = FilterTarget.tag;
      t = t.substring(1);
    } else if (t.startsWith('@')) {
      target = FilterTarget.author;
      t = t.substring(1);
    }

    bool isExact = false;
    String val = t;
    // 方案1（严格成对模式）：首尾成对出现引号时判定为精确匹配；单侧未闭合引号剥除后平滑退化为模糊匹配
    if ((val.startsWith('"') && val.endsWith('"') && val.length >= 2) ||
        (val.startsWith("'") && val.endsWith("'") && val.length >= 2)) {
      isExact = true;
      val = val.substring(1, val.length - 1);
    } else {
      val = val.replaceAll(RegExp(r"""^["']+|["']+$"""), '');
    }

    // 清洗残留在词内部的非配对单双引号
    val = val.replaceAll(RegExp(r"""["']"""), '').trim();

    final cleanVal = cleanText(val);
    if (cleanVal.isEmpty) return null;

    return FilterToken(
      isNeg: isNeg,
      target: target,
      isExact: isExact,
      val: cleanVal,
    );
  }

  /// 结构化解析检索式为布尔查询对象
  /// 规则：负向词元（`-` 开头）统一归入全局 `exclusions`；正向词元按 `|` 分支归入 `branches`
  static SearchFilterQuery parseSearchQuery(String keyword) {
    final cleaned = cleanText(keyword);
    if (cleaned.isEmpty) {
      return const SearchFilterQuery(
        exclusions: [],
        branches: [],
        hasRules: false,
      );
    }

    // 1. 先按顶层 | 切分多个 OR 分支
    final branchStrings = splitByTopLevelPipe(cleaned);
    final exclusions = <FilterToken>[];
    final branches = <List<FilterToken>>[];

    // 2. 对每个分支做词法切词与 Token 解析，分离负向排除与正向条件
    for (final bStr in branchStrings) {
      final rawTokens = tokenizeBranch(bStr);
      final posTokens = <FilterToken>[];

      for (final rt in rawTokens) {
        final parsed = parseToken(rt);
        if (parsed == null) continue;
        if (parsed.isNeg) {
          exclusions.add(parsed);
        } else {
          posTokens.add(parsed);
        }
      }
      if (posTokens.isNotEmpty) {
        branches.add(posTokens);
      }
    }

    return SearchFilterQuery(
      exclusions: exclusions,
      branches: branches,
      hasRules: exclusions.isNotEmpty || branches.isNotEmpty,
    );
  }

  /// 提取用于发送给 B 站 API 的搜索词（智能脱壳与负向规则剥离）
  /// 例如输入 `@影视飓风 "相机" -广告` -> 剥离语法符号后发送 `影视飓风 相机` 给 B 站接口
  static String cleanKeyword(String keyword) {
    if (keyword.trim().isEmpty) return '';
    final query = parseSearchQuery(keyword);
    if (!query.hasRules) {
      return ChineseConverter.toSimplified(keyword.trim());
    }

    final positiveTerms = <String>[];
    for (final branch in query.branches) {
      for (final cond in branch) {
        if (cond.val.isNotEmpty) {
          positiveTerms.add(cond.val);
        }
      }
    }

    // 剔除重复词，保持检索请求精简
    final uniqueTerms = positiveTerms.toSet().toList();
    final result = uniqueTerms.join(' ');
    return result.isEmpty
        ? ChineseConverter.toSimplified(
            keyword.replaceAll(RegExp(r'[-#@|]'), ' ').trim(),
          )
        : result;
  }

  /// 关闭筛选语法时使用：只去掉语法符号，保留全部词汇作为普通关键词
  static String stripSyntax(String keyword) {
    final raw = keyword.trim();
    if (raw.isEmpty) return '';
    final normalized = raw
        .replaceAll(RegExp(r"[\u2018\u2019\u201A\u201B\uFF07`]"), "'")
        .replaceAll(RegExp(r'[\u201C\u201D\uFF02]'), '"')
        .replaceAll('\uFF5C', '|')
        .replaceAll('\uFF03', '#')
        .replaceAll('\uFF20', '@')
        .replaceAll('\uFF0D', '-');
    final stripped = normalized
        .replaceAll(RegExp(r'[@#|"]'), ' ')
        .replaceAll(RegExp(r'(?:(?<=^)|(?<=\s))-+'), ' ')
        .replaceAll(RegExp(r"(?:(?<=^)|(?<=\s))'+|'+(?:(?=\s)|(?=$))"), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return ChineseConverter.toSimplified(stripped);
  }

  /// 搜索视频列表的二级精确过滤（2.2 布尔引擎：NOT 优先 -> OR 分支 -> AND 分支内全匹配）
  static List<SearchVideoItemModel> filterSearchVideos(
    List<SearchVideoItemModel> list, {
    required String keyword,
    bool enableSyntax = true,
    bool titleMatchOnly = true,
    Set<String>? seenVideoIds,
  }) {
    final query = enableSyntax ? parseSearchQuery(keyword) : null;
    Set<int>? globalBlackMids;
    Set<int>? prefBlackMids;

    final filteredList = list.where((item) {
      // 0. 黑名单 UP 主与单视频黑名单一票否决（关闭筛选语法时依然生效）
      final authorMid = item.owner.mid;
      if (authorMid != null &&
          ((globalBlackMids ??= GlobalData().blackMids).contains(authorMid) ||
              (prefBlackMids ??= Pref.blackMids).contains(authorMid))) {
        return false;
      }
      if (BiliVideoBlacklistService.isBlacklisted(item.bvid)) {
        return false;
      }

      // 规则存在时执行安检过滤（将视频标题、UP 主名、Tag 列表统一转简体小写后比对）
      if (query != null && query.hasRules) {
        final videoTitle = cleanText(item.title);
        final videoAuthor = cleanText(item.owner.name ?? '');
        final rawTags = cleanText(item.tag ?? '');
        final tagList = rawTags
            .split(RegExp(r'[,，、\s]+'))
            .map((t) => t.trim())
            .where((t) => t.isNotEmpty)
            .toList();
        final tagSet = tagList.toSet();

        // 1. 全局排除检查（NOT）：只要命中任一排除条件（标题/UP/Tag），一票否决
        for (final ex in query.exclusions) {
          switch (ex.target) {
            case FilterTarget.title:
              if (videoTitle.contains(ex.val)) return false;
            case FilterTarget.author:
              if (ex.isExact
                  ? (videoAuthor == ex.val)
                  : videoAuthor.contains(ex.val)) {
                return false;
              }
            case FilterTarget.tag:
              if (ex.isExact
                  ? tagSet.contains(ex.val)
                  : (tagList.any((t) => t.contains(ex.val)) ||
                        rawTags.contains(ex.val))) {
                return false;
              }
          }
        }

        // 2. 如果只有排除条件没有正向分支条件，排除通过即保留
        if (query.branches.isNotEmpty) {
          // 3. 多分支判定（OR）：满足任意一个分支即可放行
          final anyBranchMatch = query.branches.any((branch) {
            // (1) 标题条件全满足 (AND)
            if (titleMatchOnly) {
              final titleConds = branch.where(
                (c) => c.target == FilterTarget.title,
              );
              final titleMatch = titleConds.every(
                (c) => videoTitle.contains(c.val),
              );
              if (!titleMatch) return false;
            }

            // (2) 标签条件全满足 (AND)
            final tagConds = branch.where((c) => c.target == FilterTarget.tag);
            final tagMatch = tagConds.every(
              (c) => c.isExact
                  ? tagSet.contains(c.val)
                  : (tagList.any((t) => t.contains(c.val)) ||
                        rawTags.contains(c.val)),
            );
            if (!tagMatch) return false;

            // (3) 作者条件宽松匹配 (OR)：同一分支内满足任一指定 UP 主即可
            final authorConds = branch.where(
              (c) => c.target == FilterTarget.author,
            );
            final authorMatch =
                authorConds.isEmpty ||
                authorConds.any(
                  (c) => c.isExact
                      ? videoAuthor == c.val
                      : videoAuthor.contains(c.val),
                );
            return authorMatch;
          });

          if (!anyBranchMatch) return false;
        }
      }

      // 4. 实体去重
      if (seenVideoIds != null) {
        final idKey = (item.bvid != null && item.bvid!.isNotEmpty)
            ? item.bvid
            : (item.aid != null && item.aid != 0)
            ? item.aid.toString()
            : (item.seasonId != null && item.seasonId != 0)
            ? 'season_${item.seasonId}'
            : (item.roomId != null && item.roomId != 0)
            ? 'room_${item.roomId}'
            : (item.id != null && item.id != 0)
            ? item.id.toString()
            : null;

        if (idKey != null && idKey.isNotEmpty) {
          if (seenVideoIds.contains(idKey)) {
            return false;
          }
          // 容量保护：超过 1500 条时淘汰最早记录的 300 条，防止长时间挂起内存膨胀
          if (seenVideoIds.length >= 1500) {
            seenVideoIds.removeAll(seenVideoIds.take(300).toList());
          }
          seenVideoIds.add(idKey);
        }
      }

      return true;
    }).toList();

    return filteredList;
  }

  /// 选推频道本地存量视频的即时检索匹配（复用布尔语法引擎）：
  /// - 排除项（`-词` / `-#标签` / `-@UP主`）遵循各自目标维度，命中即排除；
  /// - 正向普通词支持跨「标题 / UP主 / 标签」命中，兼顾日常模糊找视频与布尔精确筛选；
  /// - `#标签` 与 `@UP主` 显式语法保持严格维度匹配，并自动繁简归一化。
  /// 可传入预清洗的 [preCleaned] 避免每次按键重复做繁简转换与正则清洗。
  static bool matchesLocalFeedItem(
    BiliFeedVideoItemModel item, {
    required SearchFilterQuery query,
    CleanedFeedItemFields? preCleaned,
  }) {
    if (!query.hasRules) return true;

    final cleaned = preCleaned ?? CleanedFeedItemFields.fromItem(item);
    final videoTitle = cleaned.title;
    final videoAuthor = cleaned.author;
    final rawTags = cleaned.rawTags;
    final tagList = cleaned.tagList;
    final tagSet = cleaned.tagSet;

    // 1. 全局排除检查（NOT）
    for (final ex in query.exclusions) {
      switch (ex.target) {
        case FilterTarget.title:
          if (videoTitle.contains(ex.val)) return false;
        case FilterTarget.author:
          if (ex.isExact
              ? (videoAuthor == ex.val)
              : videoAuthor.contains(ex.val)) {
            return false;
          }
        case FilterTarget.tag:
          if (ex.isExact
              ? tagSet.contains(ex.val)
              : (tagList.any((t) => t.contains(ex.val)) ||
                    rawTags.contains(ex.val))) {
            return false;
          }
      }
    }

    // 2. 仅有排除条件时，未被排除即命中
    if (query.branches.isEmpty) return true;

    // 3. 多分支 OR，分支内 AND
    return query.branches.any((branch) {
      // (1) 普通词（FilterTarget.title）：跨标题 / UP主 / 标签均可命中
      final generalConds = branch.where((c) => c.target == FilterTarget.title);
      final generalMatch = generalConds.every((c) {
        if (videoTitle.contains(c.val)) return true;
        if (c.isExact ? (videoAuthor == c.val) : videoAuthor.contains(c.val)) {
          return true;
        }
        return c.isExact
            ? tagSet.contains(c.val)
            : (tagList.any((t) => t.contains(c.val)) ||
                  rawTags.contains(c.val));
      });
      if (!generalMatch) return false;

      // (2) 显式 #标签 条件全满足 (AND)
      final tagConds = branch.where((c) => c.target == FilterTarget.tag);
      final tagMatch = tagConds.every(
        (c) => c.isExact
            ? tagSet.contains(c.val)
            : (tagList.any((t) => t.contains(c.val)) ||
                  rawTags.contains(c.val)),
      );
      if (!tagMatch) return false;

      // (3) 显式 @UP主 条件宽松匹配 (OR)
      final authorConds = branch.where((c) => c.target == FilterTarget.author);
      return authorConds.isEmpty ||
          authorConds.any(
            (c) => c.isExact
                ? videoAuthor == c.val
                : videoAuthor.contains(c.val),
          );
    });
  }

  /// 对选推本地存量视频列表执行即时过滤（0 网络请求）
  static List<BiliFeedVideoItemModel> filterLocalFeedItems(
    List<BiliFeedVideoItemModel> list, {
    required String keyword,
    CleanedFeedItemFields Function(BiliFeedVideoItemModel item)?
    cleanedFieldsProvider,
  }) {
    if (keyword.trim().isEmpty) return list;
    final query = parseSearchQuery(keyword);
    if (!query.hasRules) return list;
    return list
        .where(
          (item) => matchesLocalFeedItem(
            item,
            query: query,
            preCleaned: cleanedFieldsProvider?.call(item),
          ),
        )
        .toList();
  }

  /// 充电专属视频识别（支持繁简归一化与各字段扫描）
  static bool isChargingVideo(SearchVideoItemModel item) {
    if (item.isCharging == true) return true;
    if (item.badge == '充电专属') return true;
    final title = ChineseConverter.toSimplified(item.title.toLowerCase());
    if (title.contains('充电专属') ||
        title.contains('充电专享') ||
        title.contains('包月充电')) {
      return true;
    }
    final tag = ChineseConverter.toSimplified((item.tag ?? '').toLowerCase());
    if (tag.contains('充电专属') || tag.contains('充电专享')) {
      return true;
    }
    final desc = ChineseConverter.toSimplified((item.desc ?? '').toLowerCase());
    if (desc.contains('充电专属') || desc.contains('包月充电观看')) {
      return true;
    }
    return false;
  }

  /// 课堂视频识别（支持各形态 cheese 课堂 URI 检测）
  static bool isClassroomVideo(dynamic item) {
    String? uri;
    if (item is SearchVideoItemModel) {
      if (item.badge == '课堂' || item.isPugv == true) {
        return true;
      }
      uri = item.arcurl;
    } else {
      try {
        uri = (item as dynamic).uri as String?;
      } catch (_) {}
    }
    final lowerUri = (uri ?? '').toLowerCase();
    if (lowerUri.contains('/cheese/') ||
        lowerUri.contains('bilibili://cheese')) {
      return true;
    }
    return false;
  }
}
