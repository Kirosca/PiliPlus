import 'package:PiliPlus/common/widgets/modal_bottom_sheet_layout.dart';
import 'package:PiliPlus/common/widgets/view_safe_area.dart';
import 'package:PiliPlus/models/common/search/video_search_type.dart';
import 'package:PiliPlus/pages/search/widgets/search_text.dart';
import 'package:PiliPlus/utils/date_utils.dart';
import 'package:material_ui/material_ui.dart';

/// 视频搜索三项筛选的不可变配置快照（发布时间 / 内容时长 / 内容分区）
class VideoSearchFilterSelection {
  /// 预设发布时间类型；为 `null` 且存在 [customBegin] 或 [customEnd] 时表示自定义日期范围
  final VideoPubTimeType? pubTimeType;

  /// 自定义发布起始日期（按自然日 `00:00:00` 生效）
  final DateTime? customBegin;

  /// 自定义发布截止日期（按自然日 `23:59:59` 生效）
  final DateTime? customEnd;

  /// 内容时长档位（关键词频道发往 B 站 API 的原生 5 档；UP 主频道恒为 `all`）
  final VideoDurationType durationType;

  /// 选推专属本地最低时长筛选（单位：分钟，`null` 表示不额外收紧当前档位下限）
  final int? minDurationMinutes;

  /// 内容分区（一级分区单选）
  final VideoZoneType zoneType;

  const VideoSearchFilterSelection({
    this.pubTimeType = VideoPubTimeType.all,
    this.customBegin,
    this.customEnd,
    this.durationType = VideoDurationType.all,
    this.minDurationMinutes,
    this.zoneType = VideoZoneType.all,
  });

  /// 默认空筛选（不限 / 全部时长 / 全部）
  static const VideoSearchFilterSelection empty = VideoSearchFilterSelection();

  /// 规范化后的本地最低时长（分钟）；无效或 ≤0 返回 `null`
  int? get normalizedMinDurationMinutes =>
      VideoSearchFilterHelper.normalizeMinDurationMinutes(minDurationMinutes);

  /// 结合当前时长档位解析真正生效的本地最低时长（在档位下限或 `60分钟+` 时返回 `null`）
  int? effectiveMinDurationMinutes({bool upSpaceFreeRange = false}) =>
      VideoSearchFilterHelper.resolveEffectiveMinDurationMinutes(
        durationType: durationType,
        minDurationMinutes: minDurationMinutes,
        upSpaceFreeRange: upSpaceFreeRange,
      );

  /// 是否启用了选推本地最低时长二次筛选
  bool get hasMinDurationFilter =>
      effectiveMinDurationMinutes() != null ||
      (durationType == VideoDurationType.all &&
          normalizedMinDurationMinutes != null);

  /// 发往 B 站搜索 API 的时长档位参数（直接对应原生 5 档，不受本地最低时长影响）
  VideoDurationType get effectiveApiDurationType => durationType;

  /// 是否启用了自定义日期范围
  bool get isCustomPubTime =>
      pubTimeType == null && (customBegin != null || customEnd != null);

  /// 规范化后的发布时间预设（自定义模式返回 `null`，其余回退为 [VideoPubTimeType.all]）
  VideoPubTimeType? get normalizedPubTimeType =>
      isCustomPubTime ? null : (pubTimeType ?? VideoPubTimeType.all);

  /// 是否存在任一非默认筛选项
  bool get hasActiveFilter =>
      isCustomPubTime ||
      (normalizedPubTimeType != null &&
          normalizedPubTimeType != VideoPubTimeType.all) ||
      normalizedMinDurationMinutes != null ||
      durationType != VideoDurationType.all ||
      zoneType != VideoZoneType.all;

  /// 非默认筛选项的中文标签列表；[upSpaceFreeRange] 为 `true` 时保留 UP 主 0~60 自由时长区间
  List<String> activeTagsFor({bool upSpaceFreeRange = false}) =>
      VideoSearchFilterHelper.buildActiveFilterTags(
        pubTimeType: normalizedPubTimeType,
        customBegin: isCustomPubTime ? customBegin : null,
        customEnd: isCustomPubTime ? customEnd : null,
        durationType: upSpaceFreeRange ? VideoDurationType.all : durationType,
        minDurationMinutes: normalizedMinDurationMinutes,
        zoneType: zoneType,
        upSpaceFreeRange: upSpaceFreeRange,
      );

  /// 非默认筛选项的中文标签列表
  List<String> get activeTags => activeTagsFor();

  /// 简洁筛选摘要文案
  String get summary => summaryText();

  /// 简洁筛选摘要文案；[includeZone] 为 `false` 时省略分区维度（如 UP 主空间直连频道）
  String summaryText({
    bool includeZone = true,
    bool upSpaceFreeRange = false,
  }) => VideoSearchFilterHelper.buildFilterSummary(
    pubTimeType: normalizedPubTimeType,
    customBegin: isCustomPubTime ? customBegin : null,
    customEnd: isCustomPubTime ? customEnd : null,
    durationType: upSpaceFreeRange ? VideoDurationType.all : durationType,
    minDurationMinutes: normalizedMinDurationMinutes,
    zoneType: includeZone ? zoneType : VideoZoneType.all,
    includeZone: includeZone,
    upSpaceFreeRange: upSpaceFreeRange,
  );

  Map<String, dynamic> toJson({bool upSpaceFreeRange = false}) {
    final normalizedPub = normalizedPubTimeType;
    final normalizedDates = isCustomPubTime
        ? VideoSearchFilterHelper.normalizeCustomDates(customBegin, customEnd)
        : (begin: null, end: null);
    final effectiveMin = effectiveMinDurationMinutes(
      upSpaceFreeRange: upSpaceFreeRange,
    );
    return {
      if (normalizedPub != null && normalizedPub != VideoPubTimeType.all)
        'pubTimeTypeName': normalizedPub.name,
      if (normalizedDates.begin != null)
        'customPubBeginMs': normalizedDates.begin!.millisecondsSinceEpoch,
      if (normalizedDates.end != null)
        'customPubEndMs': normalizedDates.end!.millisecondsSinceEpoch,
      if (!upSpaceFreeRange && durationType != VideoDurationType.all)
        'durationTypeName': durationType.name,
      'minDurationMinutes': ?effectiveMin,
      if (zoneType != VideoZoneType.all) 'zoneTypeName': zoneType.name,
    };
  }

  static String? _parseJsonString(dynamic value) {
    if (value is String) {
      final trimmed = value.trim();
      return trimmed.isEmpty ? null : trimmed;
    }
    return null;
  }

  static int? _parseJsonInt(dynamic value) {
    if (value == null) return null;
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) {
      final trimmed = value.trim();
      return int.tryParse(trimmed) ?? double.tryParse(trimmed)?.toInt();
    }
    return null;
  }

  factory VideoSearchFilterSelection.fromJson(Map<String, dynamic> json) {
    final rawPubName = _parseJsonString(json['pubTimeTypeName']);
    final beginMs = _parseJsonInt(json['customPubBeginMs']);
    final endMs = _parseJsonInt(json['customPubEndMs']);
    final parsedPreset = VideoSearchFilterHelper.parsePubTimeType(rawPubName);
    final hasCustom =
        parsedPreset == null &&
        (rawPubName == null || rawPubName == 'custom') &&
        (beginMs != null || endMs != null);
    final normalizedDates = hasCustom
        ? VideoSearchFilterHelper.normalizeCustomDates(
            beginMs != null
                ? DateTime.fromMillisecondsSinceEpoch(beginMs)
                : null,
            endMs != null ? DateTime.fromMillisecondsSinceEpoch(endMs) : null,
          )
        : (begin: null, end: null);
    final parsedDuration = VideoSearchFilterHelper.parseDurationType(
      _parseJsonString(json['durationTypeName']),
    );
    final minMins = VideoSearchFilterHelper.normalizeMinDurationMinutes(
      _parseJsonInt(json['minDurationMinutes']),
    );

    return VideoSearchFilterSelection(
      pubTimeType: hasCustom ? null : (parsedPreset ?? VideoPubTimeType.all),
      customBegin: normalizedDates.begin,
      customEnd: normalizedDates.end,
      durationType: parsedDuration,
      minDurationMinutes: minMins,
      zoneType: VideoSearchFilterHelper.parseZoneType(
        _parseJsonString(json['zoneTypeName']),
      ),
    );
  }
}

/// 视频搜索三项筛选的纯 Dart 工具类（搜索页与选推共用）
abstract final class VideoSearchFilterHelper {
  /// B 站建站日期，作为自定义发布时间的合法下限
  static final DateTime minCustomDate = DateTime(2009, 6, 26);

  /// 解析发布时间预设枚举名；非合法枚举名返回 `null`
  static VideoPubTimeType? parsePubTimeType(String? name) {
    if (name == null || name.isEmpty) return null;
    for (final value in VideoPubTimeType.values) {
      if (value.name == name) return value;
    }
    return null;
  }

  /// 解析时长档位枚举名；缺省或非法值回退为 [VideoDurationType.all]
  static VideoDurationType parseDurationType(String? name) {
    if (name == null || name.isEmpty) return VideoDurationType.all;
    for (final value in VideoDurationType.values) {
      if (value.name == name) return value;
    }
    return VideoDurationType.all;
  }

  /// 解析分区枚举名；缺省或非法值回退为 [VideoZoneType.all]
  static VideoZoneType parseZoneType(String? name) {
    if (name == null || name.isEmpty) return VideoZoneType.all;
    for (final value in VideoZoneType.values) {
      if (value.name == name) return value;
    }
    return VideoZoneType.all;
  }

  /// 规范化自定义起止日期（若起止倒挂则自动交换），均按自然日对齐
  static ({DateTime? begin, DateTime? end}) normalizeCustomDates(
    DateTime? customBegin,
    DateTime? customEnd,
  ) {
    DateTime? begin = customBegin == null
        ? null
        : DateTime(customBegin.year, customBegin.month, customBegin.day);
    DateTime? end = customEnd == null
        ? null
        : DateTime(customEnd.year, customEnd.month, customEnd.day);
    if (begin != null && end != null && begin.isAfter(end)) {
      final tmp = begin;
      begin = end;
      end = tmp;
    }
    return (begin: begin, end: end);
  }

  /// 初始化弹窗中的自定义起止日期草稿，避免未启用的占位日期篡改已启用的单边日期
  static ({DateTime pubBeginDate, DateTime pubEndDate}) initCustomDateDraft({
    required bool customPubBeginDate,
    required bool customPubEndDate,
    DateTime? customBegin,
    DateTime? customEnd,
    required DateTime defaultBegin,
    required DateTime defaultEnd,
  }) {
    DateTime pubBeginDate = customBegin ?? defaultBegin;
    DateTime pubEndDate = customEnd ?? defaultEnd;
    if (customPubBeginDate && customPubEndDate) {
      if (pubBeginDate.isAfter(pubEndDate)) {
        final tmp = pubBeginDate;
        pubBeginDate = pubEndDate;
        pubEndDate = tmp;
      }
    } else if (customPubEndDate && !customPubBeginDate) {
      if (pubBeginDate.isAfter(pubEndDate)) {
        pubBeginDate = pubEndDate;
      }
    } else if (customPubBeginDate && !customPubEndDate) {
      if (pubBeginDate.isAfter(pubEndDate)) {
        pubEndDate = pubBeginDate;
      }
    }
    return (pubBeginDate: pubBeginDate, pubEndDate: pubEndDate);
  }

  /// B 站建站日期 2009-06-26 00:00:00（北京时间 / UTC+8）对应的秒级时间戳
  static const int bilibiliLaunchPubBeginSec = 1245945600;

  /// 为视频搜索无感补齐全时段发布时间范围，用于关闭 B 站搜索接口的算法推荐混入。
  ///
  /// - `pubBegin == null` 时补齐为 [bilibiliLaunchPubBeginSec]（若 `pubEnd` 更早则取 `pubEnd`）；
  /// - `pubEnd == null` 时补齐为当前秒级时间戳（若 `effectiveBegin` 晚于当前时间则取 `effectiveBegin`）；
  /// - 双边均有值时原样返回。
  static ({int pubBegin, int pubEnd}) applyNoAlgoRcmdPubTimeFallback({
    required int? pubBegin,
    required int? pubEnd,
    DateTime? now,
  }) {
    final nowSec = (now ?? DateTime.now()).millisecondsSinceEpoch ~/ 1000;
    final effectiveBegin =
        pubBegin ??
        (pubEnd != null && pubEnd < bilibiliLaunchPubBeginSec
            ? pubEnd
            : bilibiliLaunchPubBeginSec);
    final effectiveEnd =
        pubEnd ?? (nowSec >= effectiveBegin ? nowSec : effectiveBegin);
    return (pubBegin: effectiveBegin, pubEnd: effectiveEnd);
  }

  /// 计算传给 B 站搜索 API 的发布时间秒级时间戳区间 `(pubBegin, pubEnd)`
  ///
  /// - [VideoPubTimeType.all] -> `(null, null)`
  /// - [VideoPubTimeType.day] -> 今日 `00:00:00` ~ 今日 `23:59:59`
  /// - [VideoPubTimeType.week] -> `now.day - 6` `00:00:00` ~ 今日 `23:59:59`
  /// - [VideoPubTimeType.halfYear] -> `now.day - 179` `00:00:00` ~ 今日 `23:59:59`
  /// - 自定义模式（`pubTimeType == null` 且 [customBegin] / [customEnd] 至少一项非空）：
  ///   `customBegin` 取当日 `00:00:00`（为空不设下限），`customEnd` 取当日 `23:59:59`（为空不设上限）
  static ({int? pubBegin, int? pubEnd}) computePubTimeRange({
    VideoPubTimeType? pubTimeType,
    DateTime? customBegin,
    DateTime? customEnd,
    DateTime? now,
  }) {
    if (pubTimeType != null) {
      if (pubTimeType == VideoPubTimeType.all) {
        return (pubBegin: null, pubEnd: null);
      }
      final current = now ?? DateTime.now();
      final offsetDays = switch (pubTimeType) {
        VideoPubTimeType.all => 0,
        VideoPubTimeType.day => 0,
        VideoPubTimeType.week => 6,
        VideoPubTimeType.halfYear => 179,
      };
      final begin = DateTime(
        current.year,
        current.month,
        current.day - offsetDays,
        0,
        0,
        0,
      );
      final end = DateTime(
        current.year,
        current.month,
        current.day,
        23,
        59,
        59,
      );
      return (
        pubBegin: begin.millisecondsSinceEpoch ~/ 1000,
        pubEnd: end.millisecondsSinceEpoch ~/ 1000,
      );
    }

    if (customBegin == null && customEnd == null) {
      return (pubBegin: null, pubEnd: null);
    }

    final normalized = normalizeCustomDates(customBegin, customEnd);
    final beginSec = normalized.begin == null
        ? null
        : DateTime(
                normalized.begin!.year,
                normalized.begin!.month,
                normalized.begin!.day,
                0,
                0,
                0,
              ).millisecondsSinceEpoch ~/
              1000;
    final endSec = normalized.end == null
        ? null
        : DateTime(
                normalized.end!.year,
                normalized.end!.month,
                normalized.end!.day,
                23,
                59,
                59,
              ).millisecondsSinceEpoch ~/
              1000;
    return (pubBegin: beginSec, pubEnd: endSec);
  }

  /// 选推专属本地最低时长固定总刻度尺（0~60 分钟共 16 档，15 格）
  static const List<int> customMinDurationStops = [
    0,
    2,
    3,
    5,
    8,
    10,
    15,
    20,
    25,
    30,
    35,
    40,
    45,
    50,
    55,
    60,
  ];

  /// 规范化选推本地最低时长（分钟）：缺省或 ≤0 返回 `null`，上限钳位至 60 分钟
  static int? normalizeMinDurationMinutes(int? minutes) {
    if (minutes == null || minutes <= 0) return null;
    if (minutes > 60) return 60;
    return minutes;
  }

  /// 返回指定时长档位在 [customMinDurationStops] 中允许拖动的 `[minIndex, maxIndex]` 闭区间；
  /// [upSpaceFreeRange] 为 `true`（UP 主频道无 5 档）时全区间 `0..15`（0~60 分钟）自由拖动。
  static ({int minIndex, int maxIndex}) minDurationStopBounds({
    required VideoDurationType durationType,
    bool upSpaceFreeRange = false,
  }) {
    if (upSpaceFreeRange) {
      return (minIndex: 0, maxIndex: customMinDurationStops.length - 1);
    }
    return switch (durationType) {
      VideoDurationType.all => (minIndex: 0, maxIndex: 7), // 0~20 分钟
      VideoDurationType.tenMins => (minIndex: 0, maxIndex: 4), // 0, 2, 3, 5, 8 分钟
      VideoDurationType.halfHour => (minIndex: 5, maxIndex: 8), // 10, 15, 20, 25 分钟
      VideoDurationType.hour => (minIndex: 9, maxIndex: 14), // 30~55 分钟
      VideoDurationType.hourPlus => (minIndex: 15, maxIndex: 15), // 锁定 60 分钟
    };
  }

  /// 将旧版 UP 主频道的原生 5 档时长折算为本地最低时长下限（`10-30 -> 10`、`30-60 -> 30`、`60+ -> 60`、`0-10/全部 -> null`）
  static int? migrateUpSpaceDurationToMinMinutes(VideoDurationType type) {
    return switch (type) {
      VideoDurationType.all || VideoDurationType.tenMins => null,
      VideoDurationType.halfHour => 10,
      VideoDurationType.hour => 30,
      VideoDurationType.hourPlus => 60,
    };
  }

  /// 结合当前时长档位解析真正生效的本地最低时长：
  /// - UP 主频道自由模式：`1..60` 原样保留；
  /// - 关键词频道：`60分钟+` 或数值 ≤ 档位下限时返回 `null`（不叠加额外本地过滤）；超出档位允许上限时钳位至上限。
  static int? resolveEffectiveMinDurationMinutes({
    required VideoDurationType durationType,
    required int? minDurationMinutes,
    bool upSpaceFreeRange = false,
  }) {
    final normalized = normalizeMinDurationMinutes(minDurationMinutes);
    if (normalized == null) return null;
    if (upSpaceFreeRange) return normalized;
    if (durationType == VideoDurationType.hourPlus) return null;
    final bounds = minDurationStopBounds(durationType: durationType);
    final floorMins = customMinDurationStops[bounds.minIndex];
    final ceilMins = customMinDurationStops[bounds.maxIndex];
    if (normalized <= floorMins) return null;
    if (normalized > ceilMins) return ceilMins;
    return normalized;
  }

  /// 将分钟数映射到最接近的 [customMinDurationStops] 索引（供滑块吸附显示）
  static int minDurationStopIndex(int? minutes) {
    final normalized = normalizeMinDurationMinutes(minutes);
    if (normalized == null) return 0;
    var bestIdx = 0;
    var bestDiff = (customMinDurationStops[0] - normalized).abs();
    for (int i = 1; i < customMinDurationStops.length; i++) {
      final diff = (customMinDurationStops[i] - normalized).abs();
      if (diff < bestDiff) {
        bestDiff = diff;
        bestIdx = i;
      }
    }
    return bestIdx;
  }

  /// 合并格式化最终生效的时长标签（如 `'20-30分钟'`、`'45-60分钟'`、`'≥5分钟'`、`'60分钟+'`）；全默认时返回 `null`
  static String? formatDurationTag({
    VideoDurationType? durationType,
    int? minDurationMinutes,
    bool upSpaceFreeRange = false,
  }) {
    final effectiveType = upSpaceFreeRange
        ? VideoDurationType.all
        : (durationType ?? VideoDurationType.all);
    final effectiveMin = resolveEffectiveMinDurationMinutes(
      durationType: effectiveType,
      minDurationMinutes: minDurationMinutes,
      upSpaceFreeRange: upSpaceFreeRange,
    );
    if (upSpaceFreeRange || effectiveType == VideoDurationType.all) {
      return effectiveMin != null ? '≥$effectiveMin分钟' : null;
    }
    return switch (effectiveType) {
      VideoDurationType.all => null,
      VideoDurationType.tenMins =>
        effectiveMin != null ? '$effectiveMin-10分钟' : effectiveType.label,
      VideoDurationType.halfHour =>
        effectiveMin != null ? '$effectiveMin-30分钟' : effectiveType.label,
      VideoDurationType.hour =>
        effectiveMin != null ? '$effectiveMin-60分钟' : effectiveType.label,
      VideoDurationType.hourPlus => effectiveType.label,
    };
  }

  /// 客户端时长二次校验，支持原生档位校验以及叠加选推本地最低时长下限
  static bool matchesDurationFilter({
    required int durationSeconds,
    required bool isLive,
    VideoDurationType? durationType,
    int? minDurationMinutes,
  }) {
    final normalizedMin = normalizeMinDurationMinutes(minDurationMinutes);
    final hasBucket = durationType != null && durationType != VideoDurationType.all;
    if (!hasBucket && normalizedMin == null) {
      return true;
    }
    if (isLive) return false;
    if (hasBucket) {
      final matchesBucket = switch (durationType) {
        VideoDurationType.all => true,
        VideoDurationType.tenMins =>
          durationSeconds >= 0 && durationSeconds <= 600,
        VideoDurationType.halfHour =>
          durationSeconds >= 600 && durationSeconds <= 1800,
        VideoDurationType.hour =>
          durationSeconds >= 1800 && durationSeconds <= 3600,
        VideoDurationType.hourPlus => durationSeconds >= 3600,
      };
      if (!matchesBucket) return false;
    }
    if (normalizedMin != null && durationSeconds < normalizedMin * 60) {
      return false;
    }
    return true;
  }

  /// 客户端发布时间二次校验；缺少有效 `pubdate` 时放行以免误杀
  static bool matchesPubTimeFilter({
    required int? pubdate,
    int? pubBegin,
    int? pubEnd,
  }) {
    if (pubBegin == null && pubEnd == null) {
      return true;
    }
    if (pubdate == null || pubdate <= 0) {
      return true;
    }
    return (pubBegin == null || pubdate >= pubBegin) &&
        (pubEnd == null || pubdate <= pubEnd);
  }

  /// 仅返回非默认项的简洁中文标签（如 `'最近一周'`、`'2026-01-01~2026-02-01'`、`'20-30分钟'`、`'≥5分钟'`、`'科技'`）
  static List<String> buildActiveFilterTags({
    VideoPubTimeType? pubTimeType,
    DateTime? customBegin,
    DateTime? customEnd,
    VideoDurationType? durationType,
    int? minDurationMinutes,
    VideoZoneType? zoneType,
    bool upSpaceFreeRange = false,
  }) {
    final tags = <String>[];
    if (pubTimeType != null) {
      if (pubTimeType != VideoPubTimeType.all) {
        tags.add(pubTimeType.label);
      }
    } else if (customBegin != null || customEnd != null) {
      final normalized = normalizeCustomDates(customBegin, customEnd);
      if (normalized.begin != null && normalized.end != null) {
        tags.add(
          '${DateFormatUtils.longFormat.format(normalized.begin!)}~'
          '${DateFormatUtils.longFormat.format(normalized.end!)}',
        );
      } else if (normalized.begin != null) {
        tags.add('${DateFormatUtils.longFormat.format(normalized.begin!)}起');
      } else if (normalized.end != null) {
        tags.add('至${DateFormatUtils.longFormat.format(normalized.end!)}');
      }
    }

    final durationTag = formatDurationTag(
      durationType: durationType,
      minDurationMinutes: minDurationMinutes,
      upSpaceFreeRange: upSpaceFreeRange,
    );
    if (durationTag != null) {
      tags.add(durationTag);
    }

    if (zoneType != null && zoneType != VideoZoneType.all) {
      tags.add(zoneType.label);
    }

    return tags;
  }

  /// 构建筛选摘要文案；无激活项默认返回 `'不限 · 全部时长 · 全部'`
  /// （[includeZone] 为 `false` 时返回 `'不限 · 全部时长'`），有激活项用 `' · '` 拼接
  static String buildFilterSummary({
    VideoPubTimeType? pubTimeType,
    DateTime? customBegin,
    DateTime? customEnd,
    VideoDurationType? durationType,
    int? minDurationMinutes,
    VideoZoneType? zoneType,
    bool includeZone = true,
    bool upSpaceFreeRange = false,
  }) {
    final tags = buildActiveFilterTags(
      pubTimeType: pubTimeType,
      customBegin: customBegin,
      customEnd: customEnd,
      durationType: durationType,
      minDurationMinutes: minDurationMinutes,
      zoneType: includeZone ? zoneType : null,
      upSpaceFreeRange: upSpaceFreeRange,
    );
    if (tags.isEmpty) {
      return includeZone ? '不限 · 全部时长 · 全部' : '不限 · 全部时长';
    }
    return tags.join(' · ');
  }
}

/// 共享三段式视频搜索筛选 UI（发布时间 / 内容时长 / 内容分区），无 Controller 耦合
class VideoSearchFilterSections extends StatelessWidget {
  final VideoPubTimeType? pubTimeType;
  final DateTime pubBeginDate;
  final DateTime pubEndDate;
  final bool customPubBeginDate;
  final bool customPubEndDate;
  final VideoDurationType? durationType;
  final int? minDurationMinutes;
  final VideoZoneType? zoneType;
  final ValueChanged<VideoPubTimeType> onPubTimeSelected;
  final ValueChanged<DateTime> onCustomBeginDateSelected;
  final ValueChanged<DateTime> onCustomEndDateSelected;
  final ValueChanged<VideoDurationType> onDurationSelected;
  final ValueChanged<int?>? onMinDurationChanged;
  final ValueChanged<VideoZoneType> onZoneSelected;

  /// 是否允许在仅启用单边自定义日期时放宽未启用端的日期选择约束
  ///
  /// 搜索页保持 `false`（与原行为 100% 一致）；选推筛选弹窗设为 `true`，
  /// 支持直接单边选择早于本月 1 日的截止日期或晚于占位日期的起始日期。
  final bool allowOpenEndedCustomRange;
  final bool showZoneFilter;

  /// 是否展示原生 5 档时长胶囊（关键词频道与搜索页开启；UP 主频道关闭，仅展示 0~60 本地滑块）
  final bool showDurationPresets;

  /// 是否展示选推专属的本地最低时长滑块（仅选推筛选弹窗开启，搜索页默认关闭）
  final bool showMinDurationSlider;

  const VideoSearchFilterSections({
    super.key,
    required this.pubTimeType,
    required this.pubBeginDate,
    required this.pubEndDate,
    required this.customPubBeginDate,
    required this.customPubEndDate,
    required this.durationType,
    this.minDurationMinutes,
    required this.zoneType,
    required this.onPubTimeSelected,
    required this.onCustomBeginDateSelected,
    required this.onCustomEndDateSelected,
    required this.onDurationSelected,
    this.onMinDurationChanged,
    required this.onZoneSelected,
    this.allowOpenEndedCustomRange = false,
    this.showZoneFilter = true,
    this.showDurationPresets = true,
    this.showMinDurationSlider = false,
  });

  static DateTime _clampDate(DateTime value, DateTime min, DateTime max) {
    if (value.isBefore(min)) return min;
    if (value.isAfter(max)) return max;
    return value;
  }

  Widget _buildDateButton(BuildContext context, {required bool isFirst}) {
    final theme = Theme.of(context);
    final enable =
        pubTimeType == null &&
        (isFirst ? customPubBeginDate : customPubEndDate);
    final displayDate = isFirst ? pubBeginDate : pubEndDate;

    return SearchText(
      text: DateFormatUtils.longFormat.format(displayDate),
      textAlign: TextAlign.center,
      onTap: (_) {
        final now = DateTime.now();
        final todayEnd = DateTime(now.year, now.month, now.day, 23, 59, 59);
        final minDate = VideoSearchFilterHelper.minCustomDate;
        final constrainByEnd =
            !allowOpenEndedCustomRange ||
            (pubTimeType == null && customPubEndDate);
        final constrainByBegin =
            !allowOpenEndedCustomRange ||
            (pubTimeType == null && customPubBeginDate);
        final DateTime firstDate;
        final DateTime lastDate;
        if (isFirst) {
          firstDate = minDate;
          lastDate = constrainByEnd
              ? _clampDate(pubEndDate, minDate, todayEnd)
              : todayEnd;
        } else {
          firstDate = constrainByBegin
              ? _clampDate(pubBeginDate, minDate, todayEnd)
              : minDate;
          lastDate = todayEnd;
        }
        final initialDate = _clampDate(displayDate, firstDate, lastDate);

        showDatePicker(
          context: context,
          initialDate: initialDate,
          firstDate: firstDate,
          lastDate: lastDate,
        ).then((selectedDate) {
          if (selectedDate != null) {
            if (isFirst) {
              onCustomBeginDateSelected(selectedDate);
            } else {
              onCustomEndDateSelected(selectedDate);
            }
          }
        });
      },
      bgColor: enable
          ? theme.colorScheme.secondaryContainer
          : theme.colorScheme.outline.withValues(alpha: 0.1),
      textColor: enable
          ? theme.colorScheme.onSecondaryContainer
          : theme.colorScheme.outline.withValues(alpha: 0.8),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('发布时间', style: TextStyle(fontSize: 16)),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: VideoPubTimeType.values.map((e) {
            final isCurr = e == pubTimeType;
            return SearchText(
              text: e.label,
              onTap: (_) => onPubTimeSelected(e),
              bgColor: isCurr ? theme.colorScheme.secondaryContainer : null,
              textColor: isCurr
                  ? theme.colorScheme.onSecondaryContainer
                  : null,
            );
          }).toList(),
        ),
        const SizedBox(height: 8),
        Row(
          spacing: 8,
          children: [
            Expanded(child: _buildDateButton(context, isFirst: true)),
            const Text('至', style: TextStyle(fontSize: 13)),
            Expanded(child: _buildDateButton(context, isFirst: false)),
          ],
        ),
        const SizedBox(height: 20),
        const Text('内容时长', style: TextStyle(fontSize: 16)),
        if (showDurationPresets) ...[
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: VideoDurationType.values.map((e) {
              final isCurr = e == durationType;
              return SearchText(
                text: e.label,
                onTap: (_) => onDurationSelected(e),
                bgColor: isCurr ? theme.colorScheme.secondaryContainer : null,
                textColor: isCurr
                    ? theme.colorScheme.onSecondaryContainer
                    : null,
              );
            }).toList(),
          ),
        ],
        if (showMinDurationSlider) ...[
          SizedBox(height: showDurationPresets ? 12 : 8),
          Builder(
            builder: (context) {
              const stops = VideoSearchFilterHelper.customMinDurationStops;
              final bool isFreeRange = !showDurationPresets;
              final VideoDurationType activeBucket = isFreeRange
                  ? VideoDurationType.all
                  : (durationType ?? VideoDurationType.all);
              final bounds = VideoSearchFilterHelper.minDurationStopBounds(
                durationType: activeBucket,
                upSpaceFreeRange: isFreeRange,
              );
              final bool isLocked = bounds.minIndex == bounds.maxIndex;
              final int? effectiveMin =
                  VideoSearchFilterHelper.resolveEffectiveMinDurationMinutes(
                    durationType: activeBucket,
                    minDurationMinutes: minDurationMinutes,
                    upSpaceFreeRange: isFreeRange,
                  );
              final int stopIndex = isLocked
                  ? bounds.minIndex
                  : (effectiveMin == null
                        ? bounds.minIndex
                        : VideoSearchFilterHelper.minDurationStopIndex(
                            effectiveMin,
                          ).clamp(bounds.minIndex, bounds.maxIndex));
              final bool hasLocalRefinement = effectiveMin != null;
              final String? mergedTag =
                  VideoSearchFilterHelper.formatDurationTag(
                    durationType: activeBucket,
                    minDurationMinutes: effectiveMin,
                    upSpaceFreeRange: isFreeRange,
                  );
              final String rightStatusText = isLocked
                  ? '60分钟+（已锁定）'
                  : (mergedTag ?? '不限');
              final bool highlightStatus = hasLocalRefinement || isLocked;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Text(
                        '最低时长（本地筛选）',
                        style: TextStyle(
                          fontSize: 13,
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const Spacer(),
                      Text(
                        rightStatusText,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: highlightStatus
                              ? FontWeight.w600
                              : FontWeight.normal,
                          color: hasLocalRefinement
                              ? theme.colorScheme.primary
                              : theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                  SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      trackHeight: 4,
                      trackShape: _RangedSliderTrackShape(
                        minIndex: bounds.minIndex,
                        maxIndex: bounds.maxIndex,
                        totalSteps: stops.length - 1,
                        disabledTrackColor: theme.colorScheme.outline
                            .withValues(alpha: 0.16),
                        availableTrackColor: theme.colorScheme.primary
                            .withValues(alpha: 0.24),
                        activeTrackColor: theme.colorScheme.primary,
                      ),
                      thumbShape: const RoundSliderThumbShape(
                        enabledThumbRadius: 8,
                      ),
                      overlayShape: const RoundSliderOverlayShape(
                        overlayRadius: 14,
                      ),
                      tickMarkShape: SliderTickMarkShape.noTickMark,
                    ),
                    child: Slider(
                      min: 0,
                      max: (stops.length - 1).toDouble(),
                      divisions: stops.length - 1,
                      value: stopIndex.toDouble(),
                      label: stopIndex == 0
                          ? '不限'
                          : '≥ ${stops[stopIndex]}分钟',
                      onChanged: isLocked
                          ? null
                          : (raw) {
                              final clamped = raw.round().clamp(
                                bounds.minIndex,
                                bounds.maxIndex,
                              );
                              final mins = stops[clamped];
                              onMinDurationChanged?.call(
                                clamped == bounds.minIndex ? null : mins,
                              );
                            },
                    ),
                  ),
                  SizedBox(
                    height: 24,
                    width: double.infinity,
                    child: CustomPaint(
                      painter: _MinDurationRulerPainter(
                        stops: stops,
                        minIndex: bounds.minIndex,
                        maxIndex: bounds.maxIndex,
                        selectedIndex: stopIndex,
                        isActive: hasLocalRefinement,
                        horizontalInset: 16,
                        majorTickColor: theme.colorScheme.outline,
                        minorTickColor: theme.colorScheme.outline.withValues(
                          alpha: 0.5,
                        ),
                        disabledTickColor: theme.colorScheme.outline.withValues(
                          alpha: 0.2,
                        ),
                        activeColor: theme.colorScheme.primary,
                        labelStyle: TextStyle(
                          fontSize: 10.5,
                          color: theme.colorScheme.outline,
                        ),
                        disabledLabelStyle: TextStyle(
                          fontSize: 10.5,
                          color: theme.colorScheme.outline.withValues(
                            alpha: 0.3,
                          ),
                        ),
                        activeLabelStyle: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                          color: theme.colorScheme.primary,
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ],
        if (showZoneFilter) ...[
          const SizedBox(height: 20),
          const Text('内容分区', style: TextStyle(fontSize: 16)),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: VideoZoneType.values.map((e) {
              final isCurr = e == zoneType;
              return SearchText(
                text: e.label,
                onTap: (_) => onZoneSelected(e),
                bgColor: isCurr ? theme.colorScheme.secondaryContainer : null,
                textColor: isCurr
                    ? theme.colorScheme.onSecondaryContainer
                    : null,
              );
            }).toList(),
          ),
        ],
      ],
    );
  }
}

/// 选推频道规则页专用的底部内容筛选弹窗
///
/// 支持在弹窗内连续选择发布时间、内容时长、内容分区不提前关闭，点击「完成」返回最新筛选配置。
Future<VideoSearchFilterSelection?> showBiliFeedSearchFilterSheet(
  BuildContext context, {
  required VideoSearchFilterSelection initialSelection,
  bool showZoneFilter = true,
  bool showDurationPresets = true,
}) {
  final now = DateTime.now();
  DateTime defaultBegin() => DateTime(now.year, now.month, 1, 0, 0, 0);
  DateTime defaultEnd() => DateTime(now.year, now.month, now.day, 23, 59, 59);

  VideoPubTimeType? pubTimeType = initialSelection.normalizedPubTimeType;
  bool customPubBeginDate =
      initialSelection.isCustomPubTime && initialSelection.customBegin != null;
  bool customPubEndDate =
      initialSelection.isCustomPubTime && initialSelection.customEnd != null;
  final initialDates = VideoSearchFilterHelper.initCustomDateDraft(
    customPubBeginDate: customPubBeginDate,
    customPubEndDate: customPubEndDate,
    customBegin: initialSelection.customBegin,
    customEnd: initialSelection.customEnd,
    defaultBegin: defaultBegin(),
    defaultEnd: defaultEnd(),
  );
  DateTime pubBeginDate = initialDates.pubBeginDate;
  DateTime pubEndDate = initialDates.pubEndDate;
  final bool isUpSpaceFreeDuration = !showDurationPresets;
  VideoDurationType durationType = isUpSpaceFreeDuration
      ? VideoDurationType.all
      : initialSelection.durationType;
  int? minDurationMinutes = isUpSpaceFreeDuration
      ? (initialSelection.normalizedMinDurationMinutes ??
            VideoSearchFilterHelper.migrateUpSpaceDurationToMinMinutes(
              initialSelection.durationType,
            ))
      : VideoSearchFilterHelper.resolveEffectiveMinDurationMinutes(
          durationType: durationType,
          minDurationMinutes: initialSelection.minDurationMinutes,
        );
  VideoZoneType zoneType = showZoneFilter
      ? initialSelection.zoneType
      : VideoZoneType.all;

  return showModalBottomSheet<VideoSearchFilterSelection>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    showDragHandle: true,
    constraints: BoxConstraints(
      maxHeight: MediaQuery.sizeOf(context).height * 0.9,
    ),
    builder: (sheetContext) => StatefulBuilder(
      builder: (context, setState) {
        final hasAnyDraft =
            (pubTimeType != null && pubTimeType != VideoPubTimeType.all) ||
            (pubTimeType == null && (customPubBeginDate || customPubEndDate)) ||
            minDurationMinutes != null ||
            (!isUpSpaceFreeDuration && durationType != VideoDurationType.all) ||
            (showZoneFilter && zoneType != VideoZoneType.all);

        VideoSearchFilterSelection buildResult() {
          final effectiveZone = showZoneFilter ? zoneType : VideoZoneType.all;
          final effectiveDuration = isUpSpaceFreeDuration
              ? VideoDurationType.all
              : durationType;
          final effectiveMinDur =
              VideoSearchFilterHelper.resolveEffectiveMinDurationMinutes(
                durationType: effectiveDuration,
                minDurationMinutes: minDurationMinutes,
                upSpaceFreeRange: isUpSpaceFreeDuration,
              );
          if (pubTimeType != null) {
            return VideoSearchFilterSelection(
              pubTimeType: pubTimeType,
              durationType: effectiveDuration,
              minDurationMinutes: effectiveMinDur,
              zoneType: effectiveZone,
            );
          }
          if (!customPubBeginDate && !customPubEndDate) {
            return VideoSearchFilterSelection(
              pubTimeType: VideoPubTimeType.all,
              durationType: effectiveDuration,
              minDurationMinutes: effectiveMinDur,
              zoneType: effectiveZone,
            );
          }
          return VideoSearchFilterSelection(
            pubTimeType: null,
            customBegin: customPubBeginDate
                ? DateTime(
                    pubBeginDate.year,
                    pubBeginDate.month,
                    pubBeginDate.day,
                  )
                : null,
            customEnd: customPubEndDate
                ? DateTime(
                    pubEndDate.year,
                    pubEndDate.month,
                    pubEndDate.day,
                  )
                : null,
            durationType: effectiveDuration,
            minDurationMinutes: effectiveMinDur,
            zoneType: effectiveZone,
          );
        }

        final child = SingleChildScrollView(
          child: ViewSafeArea.bottom(
            minTop: 4,
            minLeft: 16,
            minRight: 16,
            minBottom: 24,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        '内容筛选',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: hasAnyDraft
                          ? () {
                              setState(() {
                                pubTimeType = VideoPubTimeType.all;
                                customPubBeginDate = false;
                                customPubEndDate = false;
                                pubBeginDate = defaultBegin();
                                pubEndDate = defaultEnd();
                                durationType = VideoDurationType.all;
                                minDurationMinutes = null;
                                zoneType = VideoZoneType.all;
                              });
                            }
                          : null,
                      child: const Text('重置筛选'),
                    ),
                    const SizedBox(width: 4),
                    FilledButton(
                      onPressed: () =>
                          Navigator.of(sheetContext).pop(buildResult()),
                      child: const Text('完成'),
                    ),
                  ],
                ),
                const Divider(),
                const SizedBox(height: 10),
                VideoSearchFilterSections(
                  pubTimeType: pubTimeType,
                  pubBeginDate: pubBeginDate,
                  pubEndDate: pubEndDate,
                  customPubBeginDate: customPubBeginDate,
                  customPubEndDate: customPubEndDate,
                  durationType: durationType,
                  minDurationMinutes: minDurationMinutes,
                  zoneType: zoneType,
                  allowOpenEndedCustomRange: true,
                  showZoneFilter: showZoneFilter,
                  showDurationPresets: showDurationPresets,
                  showMinDurationSlider: true,
                  onPubTimeSelected: (e) {
                    setState(() {
                      pubTimeType = e;
                      customPubBeginDate = false;
                      customPubEndDate = false;
                    });
                  },
                  onCustomBeginDateSelected: (selectedDate) {
                    setState(() {
                      customPubBeginDate = true;
                      pubBeginDate = selectedDate;
                      if (!customPubEndDate &&
                          pubBeginDate.isAfter(pubEndDate)) {
                        pubEndDate = selectedDate;
                      }
                      pubTimeType = null;
                    });
                  },
                  onCustomEndDateSelected: (selectedDate) {
                    setState(() {
                      customPubEndDate = true;
                      pubEndDate = selectedDate;
                      if (!customPubBeginDate &&
                          pubBeginDate.isAfter(pubEndDate)) {
                        pubBeginDate = selectedDate;
                      }
                      pubTimeType = null;
                    });
                  },
                  onDurationSelected: (e) {
                    setState(() {
                      durationType = e;
                      minDurationMinutes = null;
                    });
                  },
                  onMinDurationChanged: (mins) {
                    setState(() {
                      minDurationMinutes = mins;
                    });
                  },
                  onZoneSelected: (e) {
                    setState(() {
                      zoneType = e;
                    });
                  },
                ),
              ],
            ),
          ),
        );
        return ModalBottomSheetLayout.width(child: child);
      },
    ),
  );
}

/// 固定 0~60 轨道的区段高亮绘制器：区间外置灰、可用区段浅高亮、已拉过区段主色填充
class _RangedSliderTrackShape extends RoundedRectSliderTrackShape {
  final int minIndex;
  final int maxIndex;
  final int totalSteps;
  final Color disabledTrackColor;
  final Color availableTrackColor;
  final Color activeTrackColor;

  const _RangedSliderTrackShape({
    required this.minIndex,
    required this.maxIndex,
    required this.totalSteps,
    required this.disabledTrackColor,
    required this.availableTrackColor,
    required this.activeTrackColor,
  });

  @override
  void paint(
    PaintingContext context,
    Offset offset, {
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required Animation<double> enableAnimation,
    required TextDirection textDirection,
    required Offset thumbCenter,
    Offset? secondaryOffset,
    bool isDiscrete = false,
    bool isEnabled = false,
    double additionalActiveTrackHeight = 2,
  }) {
    if (sliderTheme.trackHeight == null || sliderTheme.trackHeight! <= 0) {
      return;
    }
    final trackRect = getPreferredRect(
      parentBox: parentBox,
      offset: offset,
      sliderTheme: sliderTheme,
      isEnabled: isEnabled,
      isDiscrete: isDiscrete,
    );
    final canvas = context.canvas;
    final radius = Radius.circular(trackRect.height / 2);

    // 1. 整条底轨（置灰不可用底色）
    canvas.drawRRect(
      RRect.fromRectAndRadius(trackRect, radius),
      Paint()..color = disabledTrackColor,
    );

    if (totalSteps <= 0) return;
    final pad = trackRect.height / 2;
    final usableWidth = trackRect.width - pad * 2;
    if (usableWidth <= 0) return;

    double xOf(int idx) => trackRect.left + pad + usableWidth * (idx / totalSteps);
    final availLeft = (xOf(minIndex) - pad).clamp(trackRect.left, trackRect.right);
    final availRight = (xOf(maxIndex) + pad).clamp(trackRect.left, trackRect.right);

    // 2. 当前档位允许拖动的区段底轨
    if (availRight > availLeft) {
      canvas.drawRRect(
        RRect.fromLTRBAndCorners(
          availLeft,
          trackRect.top,
          availRight,
          trackRect.bottom,
          topLeft: radius,
          bottomLeft: radius,
          topRight: radius,
          bottomRight: radius,
        ),
        Paint()..color = availableTrackColor,
      );
    }

    // 3. 当前档位下限到滑块手柄之间的主色激活段
    final activeRight = thumbCenter.dx.clamp(availLeft, availRight);
    if (activeRight > availLeft + 0.5) {
      canvas.drawRRect(
        RRect.fromLTRBAndCorners(
          availLeft,
          trackRect.top,
          activeRight,
          trackRect.bottom,
          topLeft: radius,
          bottomLeft: radius,
          topRight: radius,
          bottomRight: radius,
        ),
        Paint()..color = activeTrackColor,
      );
    }
  }
}

/// 选推最低时长滑块底部的固定 0~60 细竖线刻度尺（区间外置灰，精准对齐 16 个吸附点）
class _MinDurationRulerPainter extends CustomPainter {
  static const Map<int, String> _tickLabels = {
    0: '不限',
    2: '2',
    3: '3',
    5: '5',
    8: '8',
    10: '10',
    20: '20',
    30: '30',
    40: '40',
    50: '50',
    60: '60分',
  };
  static const Set<int> _majorMinutes = {0, 10, 20, 30, 40, 50, 60};

  final List<int> stops;
  final int minIndex;
  final int maxIndex;
  final int selectedIndex;
  final bool isActive;
  final double horizontalInset;
  final Color majorTickColor;
  final Color minorTickColor;
  final Color disabledTickColor;
  final Color activeColor;
  final TextStyle labelStyle;
  final TextStyle disabledLabelStyle;
  final TextStyle activeLabelStyle;

  const _MinDurationRulerPainter({
    required this.stops,
    required this.minIndex,
    required this.maxIndex,
    required this.selectedIndex,
    required this.isActive,
    required this.horizontalInset,
    required this.majorTickColor,
    required this.minorTickColor,
    required this.disabledTickColor,
    required this.activeColor,
    required this.labelStyle,
    required this.disabledLabelStyle,
    required this.activeLabelStyle,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (stops.length < 2) return;
    final usableWidth = size.width - horizontalInset * 2;
    if (usableWidth <= 0) return;

    final maxIdx = stops.length - 1;
    final tickPaint = Paint()..strokeCap = StrokeCap.round;

    for (int i = 0; i <= maxIdx; i++) {
      final mins = stops[i];
      final label = _tickLabels[mins];
      final isMajor = _majorMinutes.contains(mins);
      final hasLabel = label != null;
      final inRange = i >= minIndex && i <= maxIndex;
      final isSelected = isActive && i == selectedIndex;
      final isPassed = isActive && inRange && i >= minIndex && i <= selectedIndex;
      final x = horizontalInset + usableWidth * (i / maxIdx);

      final double tickHeight = isSelected
          ? 9.0
          : (isMajor ? 7.5 : (hasLabel ? 5.5 : 4.0));
      tickPaint
        ..strokeWidth = isSelected ? 1.6 : (isMajor ? 1.2 : 1.0)
        ..color = !inRange
            ? disabledTickColor
            : isSelected
            ? activeColor
            : isPassed
            ? activeColor.withValues(alpha: isMajor ? 0.75 : 0.45)
            : (isMajor ? majorTickColor : minorTickColor);

      canvas.drawLine(Offset(x, 0), Offset(x, tickHeight), tickPaint);

      if (hasLabel) {
        final tp = TextPainter(
          text: TextSpan(
            text: label,
            style: !inRange
                ? disabledLabelStyle
                : (isSelected ? activeLabelStyle : labelStyle),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        final dx = (x - tp.width / 2).clamp(0.0, size.width - tp.width);
        tp.paint(canvas, Offset(dx, 10.5));
      }
    }
  }

  @override
  bool shouldRepaint(covariant _MinDurationRulerPainter oldDelegate) {
    return oldDelegate.minIndex != minIndex ||
        oldDelegate.maxIndex != maxIndex ||
        oldDelegate.selectedIndex != selectedIndex ||
        oldDelegate.isActive != isActive ||
        oldDelegate.majorTickColor != majorTickColor ||
        oldDelegate.activeColor != activeColor;
  }
}
