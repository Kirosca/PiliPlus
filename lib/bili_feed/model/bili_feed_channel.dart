import 'package:PiliPlus/models/common/search/video_search_type.dart';
import 'package:PiliPlus/pages/search_panel/video/widgets/video_search_filter_sheet.dart';
import 'package:characters/characters.dart';

/// 选推频道类型：关键词选推（通用搜索）或 UP 主精选（空间 gRPC 直连）
enum BiliFeedChannelType {
  keyword('关键词'),
  upSpace('UP主');

  final String label;
  const BiliFeedChannelType(this.label);
}

/// 选推频道配置模型：首页每个独立的「选推」Tab 对应一个频道实例
class BiliFeedChannel {
  static const Object _unset = Object();
  static int _fallbackIdSeq = 0;

  /// 生成全局单调递增的兜底频道 ID，避免循环反序列化时因同毫秒碰撞
  static String generateFallbackId() =>
      '${DateTime.now().millisecondsSinceEpoch}_${++_fallbackIdSeq}';

  static String? _parseString(dynamic value) {
    if (value == null) return null;
    if (value is String) return value;
    if (value is num || value is bool) return value.toString();
    return null;
  }

  static String? _parseNonEmptyString(dynamic value) {
    final s = _parseString(value)?.trim();
    return (s != null && s.isNotEmpty) ? s : null;
  }

  static String? _parseEnumName(dynamic value) {
    if (value is! String) return null;
    final trimmed = value.trim();
    return trimmed.isNotEmpty ? trimmed : null;
  }

  static int? _parseInt(dynamic value) {
    if (value == null) return null;
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) {
      final trimmed = value.trim();
      return int.tryParse(trimmed) ?? double.tryParse(trimmed)?.toInt();
    }
    return null;
  }

  static bool? _parseBool(dynamic value) {
    if (value == null) return null;
    if (value is bool) return value;
    if (value is num) return value != 0;
    if (value is String) {
      final lower = value.trim().toLowerCase();
      if (lower == 'true' || lower == '1') return true;
      if (lower == 'false' || lower == '0') return false;
    }
    return null;
  }

  /// 频道名称最大视觉宽度：3 个全角字符（等效 6 个半角字符，如 3 个汉字或 `AI前沿`）
  static const int maxNameFullWidth = 3;

  /// 频道名称最大半角宽度单位（1 个全角/汉字 = 2 单位，1 个半角英文/数字 = 1 单位）
  static const int maxNameUnits = maxNameFullWidth * 2;

  /// 频道唯一标识（默认频道为 `'default'`，新建频道使用时间戳生成）
  final String id;

  /// 首页 Tab 栏显示的频道名称（支持用户自定义修改）
  String name;

  /// 是否启用并在首页 Tab 栏展示
  bool enabled;

  /// 频道排序序号（越小越靠前）
  int order;

  /// 是否对该频道的规则应用布尔筛选语法
  ///
  /// 关闭后规则按纯关键词搜索，`@`、`#`、`-`、`|` 等符号不再参与解析与过滤。
  /// 可空以兼容旧数据与热重载后的旧对象，读取时统一用 [filterSyntaxEnabled]。
  bool? useFilterSyntax;

  bool get filterSyntaxEnabled => useFilterSyntax ?? true;

  /// 是否仅展示精选品级视频（默认关闭，开启后在流内即时过滤）
  bool? onlyCuratedQuality;

  bool get curatedOnlyEnabled => onlyCuratedQuality ?? false;

  /// 频道级内容筛选：发布时间预设枚举名（`all` / `day` / `week` / `halfYear`；自定义日期时为 `null` 或 `'custom'`）
  String? pubTimeTypeName;

  /// 频道级内容筛选：自定义发布起始日期毫秒时间戳（自然日 `00:00:00`）
  int? customPubBeginMs;

  /// 频道级内容筛选：自定义发布截止日期毫秒时间戳（自然日 `00:00:00`）
  int? customPubEndMs;

  /// 频道级内容筛选：内容时长枚举名（对应 [VideoDurationType.name]）
  String? durationTypeName;

  /// 频道级内容筛选：选推本地最低时长（单位：分钟，`null` 表示未启用）
  int? minDurationMinutes;

  /// 频道级内容筛选：内容分区枚举名（对应 [VideoZoneType.name]）
  String? zoneTypeName;

  /// 频道级排序方式枚举名（对应 [ArchiveFilterType.name]，默认排序时为 `null`）
  String? sortOrderName;

  /// 频道类型枚举名（对应 [BiliFeedChannelType.name]，缺省为 `keyword`）
  String? channelTypeName;

  /// 所属一级分组 ID（`null` 表示独立一级频道）
  String? groupId;

  BiliFeedChannel({
    required this.id,
    required this.name,
    this.enabled = true,
    this.order = 0,
    this.useFilterSyntax,
    this.onlyCuratedQuality,
    this.pubTimeTypeName,
    this.customPubBeginMs,
    this.customPubEndMs,
    this.durationTypeName,
    this.minDurationMinutes,
    this.zoneTypeName,
    this.sortOrderName,
    this.channelTypeName,
    this.groupId,
  });

  /// 解析频道类型枚举名（缺省或非法值回退为 [BiliFeedChannelType.keyword]）
  static BiliFeedChannelType parseChannelType(String? raw) {
    final normalized = raw?.trim();
    if (normalized == null || normalized.isEmpty) {
      return BiliFeedChannelType.keyword;
    }
    for (final value in BiliFeedChannelType.values) {
      if (value.name == normalized) return value;
    }
    return BiliFeedChannelType.keyword;
  }

  /// 解析后的频道类型
  BiliFeedChannelType get resolvedChannelType =>
      parseChannelType(channelTypeName);

  /// 是否为 UP 主精选频道（直连空间投稿 gRPC）
  bool get isUpSpaceChannel =>
      resolvedChannelType == BiliFeedChannelType.upSpace;

  /// 解析频道排序方式枚举名（缺省、空白或非法值回退为 [ArchiveFilterType.totalrank]）
  static ArchiveFilterType parseSortOrder(String? raw) {
    final normalized = raw?.trim();
    if (normalized == null || normalized.isEmpty) {
      return ArchiveFilterType.totalrank;
    }
    for (final value in ArchiveFilterType.values) {
      if (value.name == normalized) return value;
    }
    return ArchiveFilterType.totalrank;
  }

  /// 解析后的频道排序方式（缺省或非法值回退为 [ArchiveFilterType.totalrank]；UP 主频道固定按新发布倒序）
  ArchiveFilterType get resolvedSortOrder => isUpSpaceChannel
      ? ArchiveFilterType.pubdate
      : parseSortOrder(sortOrderName);

  /// 当前频道是否配置了非默认排序方式（UP 主频道固定时间倒序，不展示额外排序徽章）
  bool get hasCustomSortOrder =>
      !isUpSpaceChannel && resolvedSortOrder != ArchiveFilterType.totalrank;

  /// 传给搜索接口的 `order` 参数（默认综合排序返回空字符串）
  String get searchOrderParam => resolvedSortOrder == ArchiveFilterType.totalrank
      ? ''
      : resolvedSortOrder.name;

  /// 解析后的发布时间预设；自定义日期模式返回 `null`，缺省或非法枚举名回退为 [VideoPubTimeType.all]
  VideoPubTimeType? get resolvedPubTimeType {
    final parsedPreset = VideoSearchFilterHelper.parsePubTimeType(
      pubTimeTypeName,
    );
    if (parsedPreset != null) return parsedPreset;
    final allowCustom =
        pubTimeTypeName == null || pubTimeTypeName == 'custom';
    if (allowCustom && (customPubBeginMs != null || customPubEndMs != null)) {
      return null;
    }
    return VideoPubTimeType.all;
  }

  /// 是否启用了自定义发布日期范围
  bool get hasCustomPubTime =>
      resolvedPubTimeType == null &&
      (customPubBeginMs != null || customPubEndMs != null);

  /// 自定义起始日期（仅自定义模式有效）
  DateTime? get customPubBeginDate => hasCustomPubTime && customPubBeginMs != null
      ? DateTime.fromMillisecondsSinceEpoch(customPubBeginMs!)
      : null;

  /// 自定义截止日期（仅自定义模式有效）
  DateTime? get customPubEndDate => hasCustomPubTime && customPubEndMs != null
      ? DateTime.fromMillisecondsSinceEpoch(customPubEndMs!)
      : null;

  /// 解析后的内容时长档位（UP 主频道无原生 5 档，恒返回 [VideoDurationType.all]）
  VideoDurationType get resolvedDurationType => isUpSpaceChannel
      ? VideoDurationType.all
      : VideoSearchFilterHelper.parseDurationType(durationTypeName);

  /// 解析后的选推本地最低时长（分钟）：
  /// - UP 主频道：全区间 `0~60` 自由筛选，并自动将旧版 5 档折算为本地下限（10/30/60）；
  /// - 关键词频道：结合当前 [resolvedDurationType] 校验合法区段，位于档位下限或 `60分钟+` 时返回 `null`。
  int? get resolvedMinDurationMinutes {
    if (isUpSpaceChannel) {
      final explicit = VideoSearchFilterHelper.normalizeMinDurationMinutes(
        minDurationMinutes,
      );
      if (explicit != null) return explicit;
      if (durationTypeName != null) {
        return VideoSearchFilterHelper.migrateUpSpaceDurationToMinMinutes(
          VideoSearchFilterHelper.parseDurationType(durationTypeName),
        );
      }
      return null;
    }
    return VideoSearchFilterHelper.resolveEffectiveMinDurationMinutes(
      durationType: resolvedDurationType,
      minDurationMinutes: minDurationMinutes,
    );
  }

  /// 解析后的内容分区（缺省或非法值回退为 [VideoZoneType.all]；UP 主频道不支持分区筛选，恒返回全部）
  VideoZoneType get resolvedZoneType => isUpSpaceChannel
      ? VideoZoneType.all
      : VideoSearchFilterHelper.parseZoneType(zoneTypeName);

  /// 当前频道是否配置了任一非默认内容筛选
  bool get hasActiveSearchFilter =>
      hasCustomPubTime ||
      (resolvedPubTimeType != null &&
          resolvedPubTimeType != VideoPubTimeType.all) ||
      resolvedMinDurationMinutes != null ||
      resolvedDurationType != VideoDurationType.all ||
      resolvedZoneType != VideoZoneType.all;

  /// 当前生效的非默认筛选中文标签列表
  List<String> get activeFilterTags =>
      VideoSearchFilterHelper.buildActiveFilterTags(
        pubTimeType: resolvedPubTimeType,
        customBegin: customPubBeginDate,
        customEnd: customPubEndDate,
        durationType: resolvedDurationType,
        minDurationMinutes: resolvedMinDurationMinutes,
        zoneType: resolvedZoneType,
        upSpaceFreeRange: isUpSpaceChannel,
      );

  /// 当前筛选摘要文案
  String get searchFilterSummary =>
      VideoSearchFilterHelper.buildFilterSummary(
        pubTimeType: resolvedPubTimeType,
        customBegin: customPubBeginDate,
        customEnd: customPubEndDate,
        durationType: resolvedDurationType,
        minDurationMinutes: resolvedMinDurationMinutes,
        zoneType: resolvedZoneType,
        includeZone: !isUpSpaceChannel,
        upSpaceFreeRange: isUpSpaceChannel,
      );

  /// 稳定的请求级筛选配置指纹，仅包含真正影响接口请求参数的维度（发布时间 / 接口时长档位 / 分区）；
  /// 本地最低时长二次筛选属于存量展示层的即时隐藏/显示，不触发缓存失效与重新请求。
  String get searchFilterFingerprint {
    final pubKey = resolvedPubTimeType?.name ?? 'custom';
    final beginKey = hasCustomPubTime ? (customPubBeginMs ?? '') : '';
    final endKey = hasCustomPubTime ? (customPubEndMs ?? '') : '';
    final apiDurKey = resolvedDurationType.name;
    return '$pubKey|$beginKey|$endKey|$apiDurKey|${resolvedZoneType.name}';
  }

  /// 稳定的频道级配置指纹（频道类型 + 筛选语法开关 + 内容筛选 + 排序方式），
  /// 供控制器与本地缓存快照校验配置是否一致
  String get configFingerprint => isUpSpaceChannel
      ? 'type:upSpace|filter:$searchFilterFingerprint'
      : 'syntax:$filterSyntaxEnabled|filter:$searchFilterFingerprint|sort:${resolvedSortOrder.name}';

  /// 转换为筛选弹窗使用的不可变快照对象
  VideoSearchFilterSelection get searchFilterSelection =>
      VideoSearchFilterSelection(
        pubTimeType: resolvedPubTimeType,
        customBegin: customPubBeginDate,
        customEnd: customPubEndDate,
        durationType: resolvedDurationType,
        minDurationMinutes: resolvedMinDurationMinutes,
        zoneType: resolvedZoneType,
      );

  /// 仅导出当前频道的筛选配置字典（不含非筛选频道字段）
  Map<String, dynamic> searchFilterToJson() =>
      searchFilterSelection.toJson(upSpaceFreeRange: isUpSpaceChannel);

  /// 应用新的筛选快照至当前频道实例
  void applySearchFilter(VideoSearchFilterSelection selection) {
    final normalizedPub = selection.normalizedPubTimeType;
    if (selection.isCustomPubTime) {
      final normalizedDates = VideoSearchFilterHelper.normalizeCustomDates(
        selection.customBegin,
        selection.customEnd,
      );
      pubTimeTypeName = null;
      customPubBeginMs = normalizedDates.begin?.millisecondsSinceEpoch;
      customPubEndMs = normalizedDates.end?.millisecondsSinceEpoch;
    } else {
      pubTimeTypeName =
          normalizedPub == null || normalizedPub == VideoPubTimeType.all
          ? null
          : normalizedPub.name;
      customPubBeginMs = null;
      customPubEndMs = null;
    }
    if (isUpSpaceChannel) {
      durationTypeName = null;
      minDurationMinutes =
          selection.normalizedMinDurationMinutes ??
          VideoSearchFilterHelper.migrateUpSpaceDurationToMinMinutes(
            selection.durationType,
          );
    } else {
      durationTypeName = selection.durationType == VideoDurationType.all
          ? null
          : selection.durationType.name;
      minDurationMinutes =
          VideoSearchFilterHelper.resolveEffectiveMinDurationMinutes(
            durationType: selection.durationType,
            minDurationMinutes: selection.minDurationMinutes,
          );
    }
    zoneTypeName =
        (isUpSpaceChannel || selection.zoneType == VideoZoneType.all)
        ? null
        : selection.zoneType.name;
  }

  /// 清空当前频道的三项内容筛选，恢复默认（不限 / 全部时长 / 全部）
  void resetSearchFilter() {
    pubTimeTypeName = null;
    customPubBeginMs = null;
    customPubEndMs = null;
    durationTypeName = null;
    minDurationMinutes = null;
    zoneTypeName = null;
  }

  /// 应用新的排序方式至当前频道实例
  void applySortOrder(ArchiveFilterType sortOrder) {
    sortOrderName = sortOrder == ArchiveFilterType.totalrank
        ? null
        : sortOrder.name;
  }

  /// 重置当前频道排序方式为默认排序（综合排序）
  void resetSortOrder() {
    sortOrderName = null;
  }

  BiliFeedChannel copyWith({
    String? id,
    String? name,
    bool? enabled,
    int? order,
    Object? useFilterSyntax = _unset,
    Object? onlyCuratedQuality = _unset,
    Object? pubTimeTypeName = _unset,
    Object? customPubBeginMs = _unset,
    Object? customPubEndMs = _unset,
    Object? durationTypeName = _unset,
    Object? minDurationMinutes = _unset,
    Object? zoneTypeName = _unset,
    Object? sortOrderName = _unset,
    Object? channelTypeName = _unset,
    Object? groupId = _unset,
    bool clearSearchFilter = false,
    bool clearSortOrder = false,
  }) {
    return BiliFeedChannel(
      id: id ?? this.id,
      name: name ?? this.name,
      enabled: enabled ?? this.enabled,
      order: order ?? this.order,
      useFilterSyntax: identical(useFilterSyntax, _unset)
          ? this.useFilterSyntax
          : useFilterSyntax as bool?,
      onlyCuratedQuality: identical(onlyCuratedQuality, _unset)
          ? this.onlyCuratedQuality
          : onlyCuratedQuality as bool?,
      pubTimeTypeName: clearSearchFilter
          ? null
          : identical(pubTimeTypeName, _unset)
          ? this.pubTimeTypeName
          : pubTimeTypeName as String?,
      customPubBeginMs: clearSearchFilter
          ? null
          : identical(customPubBeginMs, _unset)
          ? this.customPubBeginMs
          : customPubBeginMs as int?,
      customPubEndMs: clearSearchFilter
          ? null
          : identical(customPubEndMs, _unset)
          ? this.customPubEndMs
          : customPubEndMs as int?,
      durationTypeName: clearSearchFilter
          ? null
          : identical(durationTypeName, _unset)
          ? this.durationTypeName
          : durationTypeName as String?,
      minDurationMinutes: clearSearchFilter
          ? null
          : identical(minDurationMinutes, _unset)
          ? this.minDurationMinutes
          : minDurationMinutes as int?,
      zoneTypeName: clearSearchFilter
          ? null
          : identical(zoneTypeName, _unset)
          ? this.zoneTypeName
          : zoneTypeName as String?,
      sortOrderName: clearSortOrder
          ? null
          : identical(sortOrderName, _unset)
          ? this.sortOrderName
          : sortOrderName as String?,
      channelTypeName: identical(channelTypeName, _unset)
          ? this.channelTypeName
          : channelTypeName as String?,
      groupId: identical(groupId, _unset) ? this.groupId : groupId as String?,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': normalizeName(name),
    'enabled': enabled,
    'order': order,
    'useFilterSyntax': filterSyntaxEnabled,
    'onlyCuratedQuality': curatedOnlyEnabled,
    if (pubTimeTypeName != null) 'pubTimeTypeName': pubTimeTypeName,
    if (customPubBeginMs != null) 'customPubBeginMs': customPubBeginMs,
    if (customPubEndMs != null) 'customPubEndMs': customPubEndMs,
    if (!isUpSpaceChannel && resolvedDurationType != VideoDurationType.all)
      'durationTypeName': resolvedDurationType.name,
    if (resolvedMinDurationMinutes != null)
      'minDurationMinutes': resolvedMinDurationMinutes,
    if (!isUpSpaceChannel && zoneTypeName != null) 'zoneTypeName': zoneTypeName,
    if (!isUpSpaceChannel && sortOrderName != null)
      'sortOrderName': sortOrderName,
    if (isUpSpaceChannel) 'channelTypeName': BiliFeedChannelType.upSpace.name,
    if (groupId != null && groupId!.trim().isNotEmpty)
      'groupId': groupId!.trim(),
  };

  factory BiliFeedChannel.fromJson(Map<String, dynamic> json) =>
      BiliFeedChannel(
        id: _parseNonEmptyString(json['id']) ?? generateFallbackId(),
        name: normalizeName(_parseString(json['name'])),
        enabled: _parseBool(json['enabled']) ?? true,
        order: _parseInt(json['order']) ?? 0,
        useFilterSyntax: _parseBool(json['useFilterSyntax']),
        onlyCuratedQuality: _parseBool(json['onlyCuratedQuality']),
        pubTimeTypeName: _parseEnumName(json['pubTimeTypeName']),
        customPubBeginMs: _parseInt(json['customPubBeginMs']),
        customPubEndMs: _parseInt(json['customPubEndMs']),
        durationTypeName: _parseEnumName(json['durationTypeName']),
        minDurationMinutes: VideoSearchFilterHelper.normalizeMinDurationMinutes(
          _parseInt(json['minDurationMinutes']),
        ),
        zoneTypeName: _parseEnumName(json['zoneTypeName']),
        sortOrderName: _parseEnumName(json['sortOrderName']),
        channelTypeName: _parseEnumName(json['channelTypeName']),
        groupId: _parseNonEmptyString(json['groupId']),
      );

  static int _graphemeWidthUnits(String grapheme) {
    final runes = grapheme.runes;
    if (runes.length > 1) return 2;
    final cp = runes.first;
    // 基本拉丁、拉丁补充/扩展与半角片假名/符号按半角 1 单位计；
    // 中文、全角标点、Emoji 等宽字符按全角 2 单位计。
    if (cp <= 0x024F ||
        (cp >= 0xFF61 && cp <= 0xFFDC) ||
        (cp >= 0xFFE8 && cp <= 0xFFEE)) {
      return 1;
    }
    return 2;
  }

  /// 计算频道名称的半角宽度单位总数
  static int nameWidthUnits(String text) {
    var total = 0;
    for (final g in text.characters) {
      total += _graphemeWidthUnits(g);
    }
    return total;
  }

  /// 校验频道名称是否不超过 [maxNameFullWidth] 个全角字符宽度
  static bool isNameWithinLimit(String text) =>
      nameWidthUnits(text) <= maxNameUnits;

  /// 按 [maxNameUnits] 自动截断频道名称（按字形簇安全截断，不拆断 Emoji/代理对）
  static String truncateName(String text) {
    if (text.isEmpty) return text;
    final buffer = StringBuffer();
    var used = 0;
    for (final g in text.characters) {
      final w = _graphemeWidthUnits(g);
      if (used + w > maxNameUnits) break;
      buffer.write(g);
      used += w;
    }
    return buffer.toString();
  }

  /// 规范化频道名称：去除首尾空白、空值回退为「选推」并自动截断至 3 全角以内
  static String normalizeName(String? raw) {
    final name = raw?.trim() ?? '';
    if (name.isEmpty) return '选推';
    final truncated = truncateName(name).trim();
    return truncated.isEmpty ? '选推' : truncated;
  }
}
