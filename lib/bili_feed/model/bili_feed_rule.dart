import 'package:PiliPlus/bili_feed/core/bili_feed_cache_store.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_channel.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_group.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_video_item.dart';
import 'package:PiliPlus/models/common/search/video_search_type.dart';
import 'package:PiliPlus/pages/search_panel/video/widgets/video_search_filter_sheet.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';

/// 选推单条订阅规则模型（对应设置页中的一条关键词/语法规则）
class BiliFeedRule {
  static int _fallbackIdSeq = 0;

  /// 生成全局单调递增的兜底规则 ID，避免循环反序列化时因同毫秒碰撞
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

  /// 规则唯一标识
  final String id;

  /// 搜索词或高级筛选表达式（支持 `@UP主`、`#标签`、`-排除`、`|` 等语法）
  String keyword;

  /// 是否启用该规则参与信息流拉取
  bool enabled;

  /// 规则排序序号（越小越靠前）
  int order;

  /// 该规则当前的分页游标，用于断点续翻，刷新后会持久化
  int currentPage;

  /// UP 主精选频道专属：目标 UP 主 UID（`mid > 0` 表示该条目为 UP 主空间直连订阅）
  int? upMid;

  /// UP 主精选频道专属：UP 主头像 URL（仅用于设置页展示）
  String? upFace;

  /// 是否为 UP 主空间直连条目
  bool get isUpRule => upMid != null && upMid! > 0;

  BiliFeedRule({
    required this.id,
    required this.keyword,
    this.enabled = true,
    this.order = 0,
    this.currentPage = 1,
    this.upMid,
    this.upFace,
  });

  Map<String, dynamic> toJson() => {
    'id': id,
    'keyword': keyword,
    'enabled': enabled,
    'order': order,
    'currentPage': currentPage,
    if (upMid != null && upMid! > 0) 'upMid': upMid,
    if (upFace != null && upFace!.isNotEmpty) 'upFace': upFace,
  };

  factory BiliFeedRule.fromJson(Map<String, dynamic> json) {
    final rawPage = _parseInt(json['currentPage']) ?? 1;
    final rawUpMid = _parseInt(json['upMid']);
    return BiliFeedRule(
      id: _parseNonEmptyString(json['id']) ?? generateFallbackId(),
      keyword: _parseString(json['keyword']) ?? '',
      enabled: _parseBool(json['enabled']) ?? true,
      order: _parseInt(json['order']) ?? 0,
      currentPage: rawPage < 1 ? 1 : rawPage,
      upMid: (rawUpMid != null && rawUpMid > 0) ? rawUpMid : null,
      upFace: _parseNonEmptyString(json['upFace']),
    );
  }
}

/// 选推规则与缓存的本地持久化管理（基于 Hive `GStorage.setting`）
class BiliFeedStorage {
  /// 默认频道 ID（兼容旧版单实例数据）
  static const String defaultChannelId = 'default';

  /// 首次使用或重置时的默认推荐词条
  static const List<String> defaultKeywords = [
    '@影视飓风',
    'TED 演讲',
    '斯坦福',
  ];

  static String _rulesKey(String channelId) => channelId == defaultChannelId
      ? SettingBoxKey.curatedFeedRules
      : '${SettingBoxKey.curatedFeedRules}_$channelId';

  static String _lastDataKey(String channelId) => channelId == defaultChannelId
      ? SettingBoxKey.curatedFeedLastData
      : '${SettingBoxKey.curatedFeedLastData}_$channelId';

  static String _lastDataFingerprintKey(String channelId) =>
      '${_lastDataKey(channelId)}_fp';

  /// 默认关键词频道的标准配置指纹（用于旧版无指纹缓存的精准过期校验）
  static final String _defaultKeywordConfigFingerprint =
      'syntax:true|filter:all|||all|all|sort:${ArchiveFilterType.totalrank.name}';

  /// 默认频道旧版规则迁移版本号（持久化于 `GStorage.setting`，避免重复改写用户自定义规则）
  static const String _defaultRulesMigrationVersionKey =
      'curatedFeedDefaultRulesMigrationVer';
  static const int _currentDefaultRulesMigrationVersion = 1;

  /// 判断缓存中记录的配置指纹是否与当前频道配置冲突（过期/脏读）
  ///
  /// 兼容升级前无指纹的旧缓存：仅当当前频道仍为默认关键词频道配置（语法开启 + 全默认筛选 + 默认排序）
  /// 时允许读取一次；一旦指纹不匹配，或旧无指纹缓存遇上任意非默认配置，即判定为过期缓存。
  static bool isCacheFingerprintStale({
    required String? savedFingerprint,
    required String expectedFingerprint,
  }) {
    if (savedFingerprint != null && savedFingerprint.isNotEmpty) {
      return savedFingerprint != expectedFingerprint;
    }
    return expectedFingerprint != _defaultKeywordConfigFingerprint;
  }

  /// 检查指定频道在 Hive 中的首屏缓存是否与当前配置指纹不匹配
  static bool isLastFeedCacheStale({
    String channelId = defaultChannelId,
    required String expectedConfigFingerprint,
  }) {
    try {
      final key = _lastDataKey(channelId);
      final cached = GStorage.localCache.get(key);
      final hasCachedItems =
          (cached is List && cached.isNotEmpty) ||
          (GStorage.setting.get(key) is List &&
              (GStorage.setting.get(key) as List).isNotEmpty);
      if (!hasCachedItems) return false;
      final savedFp = GStorage.localCache.get(
        _lastDataFingerprintKey(channelId),
      );
      return isCacheFingerprintStale(
        savedFingerprint: savedFp is String ? savedFp : null,
        expectedFingerprint: expectedConfigFingerprint,
      );
    } catch (_) {
      return false;
    }
  }

  /// 读取全部选推频道列表；首次升级时自动创建默认「选推」频道以无缝继承旧版规则与缓存
  static List<BiliFeedChannel> getChannels() {
    try {
      final raw = GStorage.setting.get(SettingBoxKey.curatedFeedChannels);
      if (raw is List && raw.isNotEmpty) {
        final channels =
            raw
                .whereType<Map>()
                .map(
                  (e) => BiliFeedChannel.fromJson(Map<String, dynamic>.from(e)),
                )
                .toList()
              ..sort((a, b) => a.order.compareTo(b.order));
        if (channels.isNotEmpty) {
          return channels;
        }
      }
    } catch (_) {}

    final defaultChannel = BiliFeedChannel(
      id: defaultChannelId,
      name: '选推',
      enabled: true,
      order: 0,
    );
    saveChannels([defaultChannel]);
    return [defaultChannel];
  }

  /// 读取指定频道配置
  static BiliFeedChannel? getChannel(String channelId) {
    for (final channel in getChannels()) {
      if (channel.id == channelId) return channel;
    }
    return null;
  }

  /// 持久化保存频道列表
  static Future<void> saveChannels(List<BiliFeedChannel> channels) async {
    final list = channels.map((c) => c.toJson()).toList();
    await GStorage.setting.put(SettingBoxKey.curatedFeedChannels, list);
  }

  /// 读取全部选推一级分组列表（按 `order` 升序）
  static List<BiliFeedGroup> getGroups() {
    try {
      final raw = GStorage.setting.get(SettingBoxKey.curatedFeedGroups);
      if (raw is List && raw.isNotEmpty) {
        final groups =
            raw
                .whereType<Map>()
                .map((e) => BiliFeedGroup.fromJson(Map<String, dynamic>.from(e)))
                .toList()
              ..sort((a, b) => a.order.compareTo(b.order));
        return groups;
      }
    } catch (_) {}
    return <BiliFeedGroup>[];
  }

  /// 读取指定一级分组配置
  static BiliFeedGroup? getGroup(String groupId) {
    for (final group in getGroups()) {
      if (group.id == groupId) return group;
    }
    return null;
  }

  /// 持久化保存一级分组列表
  static Future<void> saveGroups(List<BiliFeedGroup> groups) async {
    final list = groups.map((g) => g.toJson()).toList();
    await GStorage.setting.put(SettingBoxKey.curatedFeedGroups, list);
  }

  /// 根据当前频道与分组构建顶层有序列表（独立频道 + 含成员的分组文件夹，自动过滤 0 成员空组与悬空 groupId）
  static List<BiliFeedTopLevelItem> buildTopLevelItems(
    List<BiliFeedChannel> channels,
    List<BiliFeedGroup> groups,
  ) {
    final groupById = <String, BiliFeedGroup>{
      for (final g in groups) g.id: g,
    };
    final groupedChannels = <String, List<BiliFeedChannel>>{};
    final standalone = <BiliFeedChannel>[];

    for (final ch in channels) {
      final gid = ch.groupId;
      if (gid != null && groupById.containsKey(gid)) {
        groupedChannels.putIfAbsent(gid, () => <BiliFeedChannel>[]).add(ch);
      } else {
        standalone.add(ch);
      }
    }

    final indexed = <({int order, int tieBreaker, BiliFeedTopLevelItem item})>[];
    int seq = 0;

    for (final ch in standalone) {
      indexed.add((
        order: ch.order,
        tieBreaker: seq++,
        item: BiliFeedStandaloneItem(ch),
      ));
    }

    for (final g in groups) {
      final members = groupedChannels[g.id];
      if (members == null || members.isEmpty) continue;
      members.sort((a, b) => a.order.compareTo(b.order));
      indexed.add((
        order: g.order,
        tieBreaker: seq++,
        item: BiliFeedGroupItem(group: g, channels: members),
      ));
    }

    indexed.sort((a, b) {
      final cmp = a.order.compareTo(b.order);
      return cmp != 0 ? cmp : a.tieBreaker.compareTo(b.tieBreaker);
    });
    return indexed.map((e) => e.item).toList();
  }

  /// 从持久化存储构建当前顶层有序条目列表
  static List<BiliFeedTopLevelItem> getTopLevelEntries() =>
      buildTopLevelItems(getChannels(), getGroups());

  /// 计算追加新独立频道或新分组时应使用的顶层末尾 `order`
  static int nextTopLevelOrder(
    List<BiliFeedChannel> channels,
    List<BiliFeedGroup> groups,
  ) {
    int maxOrder = -1;
    final groupIds = groups.map((g) => g.id).toSet();
    for (final ch in channels) {
      if (ch.groupId == null || !groupIds.contains(ch.groupId)) {
        if (ch.order > maxOrder) maxOrder = ch.order;
      }
    }
    for (final g in groups) {
      if (g.order > maxOrder) maxOrder = g.order;
    }
    return maxOrder + 1;
  }

  /// 同步规范化顶层与组内 `order`，自动清理空分组与悬空 `groupId`（供 UI 拖拽松手同帧更新，避免回弹闪烁）
  static ({List<BiliFeedChannel> channels, List<BiliFeedGroup> groups})
  normalizeTopLevelItems(List<BiliFeedTopLevelItem> items) {
    final normalizedChannels = <BiliFeedChannel>[];
    final normalizedGroups = <BiliFeedGroup>[];

    int topOrder = 0;
    for (final item in items) {
      switch (item) {
        case BiliFeedStandaloneItem(:final channel):
          channel
            ..groupId = null
            ..order = topOrder++;
          normalizedChannels.add(channel);
        case BiliFeedGroupItem(:final group, :final channels):
          if (channels.isEmpty) continue;
          group.order = topOrder++;
          normalizedGroups.add(group);
          for (int i = 0; i < channels.length; i++) {
            channels[i]
              ..groupId = group.id
              ..order = i;
            normalizedChannels.add(channels[i]);
          }
      }
    }

    return (channels: normalizedChannels, groups: normalizedGroups);
  }

  /// 按顶层有序条目统一重排顶层与组内 `order`，自动清理空分组与悬空 `groupId` 并原子落盘
  static Future<({List<BiliFeedChannel> channels, List<BiliFeedGroup> groups})>
  saveTopLevelItems(List<BiliFeedTopLevelItem> items) async {
    final normalized = normalizeTopLevelItems(items);
    await saveGroups(normalized.groups);
    await saveChannels(normalized.channels);
    return normalized;
  }

  /// 规范化保存全量频道与分组（清理 0 成员空组与悬空 `groupId` 并重排顶层及组内 `order`）
  static Future<({List<BiliFeedChannel> channels, List<BiliFeedGroup> groups})>
  saveChannelsAndGroups({
    required List<BiliFeedChannel> channels,
    required List<BiliFeedGroup> groups,
  }) {
    final topItems = buildTopLevelItems(channels, groups);
    return saveTopLevelItems(topItems);
  }

  /// 更新指定频道的内容筛选配置（发布时间 / 内容时长 / 内容分区）并持久化
  static Future<BiliFeedChannel?> updateChannelSearchFilter(
    String channelId,
    VideoSearchFilterSelection selection,
  ) async {
    final channels = getChannels();
    BiliFeedChannel? target;
    for (final channel in channels) {
      if (channel.id == channelId) {
        channel.applySearchFilter(selection);
        target = channel;
        break;
      }
    }
    if (target != null) {
      await saveChannels(channels);
    }
    return target;
  }

  /// 重置指定频道的内容筛选配置为默认值（不限 / 全部时长 / 全部）并持久化
  static Future<BiliFeedChannel?> resetChannelSearchFilter(String channelId) =>
      updateChannelSearchFilter(channelId, VideoSearchFilterSelection.empty);

  /// 更新指定频道的排序方式并持久化
  static Future<BiliFeedChannel?> updateChannelSortOrder(
    String channelId,
    ArchiveFilterType sortOrder,
  ) async {
    final channels = getChannels();
    BiliFeedChannel? target;
    for (final channel in channels) {
      if (channel.id == channelId) {
        channel.applySortOrder(sortOrder);
        target = channel;
        break;
      }
    }
    if (target != null) {
      await saveChannels(channels);
    }
    return target;
  }

  /// 重置指定频道的排序方式为默认排序并持久化
  static Future<BiliFeedChannel?> resetChannelSortOrder(String channelId) =>
      updateChannelSortOrder(channelId, ArchiveFilterType.totalrank);

  /// 导出单频道规则、筛选、排序与开关配置（打包为 `{channelName, channelTypeName?, useFilterSyntax, onlyCuratedQuality, rules, filter, sortOrderName?}`）
  static Map<String, dynamic> exportSingleChannelData({
    String channelId = defaultChannelId,
    List<BiliFeedRule>? rules,
    BiliFeedChannel? channel,
  }) {
    final targetRules = rules ?? getRules(channelId: channelId);
    final targetChannel = channel ?? getChannel(channelId);
    final isUpSpace = targetChannel?.isUpSpaceChannel ?? false;
    return {
      if (targetChannel != null) 'channelName': targetChannel.name,
      if (isUpSpace) 'channelTypeName': BiliFeedChannelType.upSpace.name,
      if (!isUpSpace && targetChannel != null)
        'useFilterSyntax': targetChannel.filterSyntaxEnabled,
      if (targetChannel != null)
        'onlyCuratedQuality': targetChannel.curatedOnlyEnabled,
      'rules': targetRules.map((r) => r.toJson()).toList(),
      'filter': targetChannel?.searchFilterToJson() ?? <String, dynamic>{},
      if (!isUpSpace)
        'sortOrderName':
            targetChannel?.resolvedSortOrder.name ??
            ArchiveFilterType.totalrank.name,
    };
  }

  /// 导出单个完整频道配置包（含完整 `channel` 元数据与 `rules` 列表，供频道管理页「导出频道」使用）
  static Map<String, dynamic> exportSingleChannelPackage(
    String channelId, {
    BiliFeedChannel? channel,
    List<BiliFeedRule>? rules,
  }) {
    final targetChannel =
        channel ??
        getChannel(channelId) ??
        BiliFeedChannel(id: channelId, name: '选推');
    final targetRules = rules ?? getRules(channelId: targetChannel.id);
    return {
      'channel': targetChannel.toJson(),
      'rules': targetRules.map((r) => r.toJson()).toList(),
    };
  }

  /// 解析单频道导入 JSON：同时支持完整频道包 `{channel: {...}, rules: [...]}`、
  /// 规则包 `{rules: [...], filter: {...}, sortOrderName: '...', channelTypeName?: '...'}`
  /// 与历史纯数组 `[...]` / `{curatedFeedRules: [...]}`
  ///
  /// 返回解析出的规则列表、可选的筛选配置、可选的排序方式、可选的频道类型及可选开关配置
  /// （历史格式不含对应字段时返回 `null`，调用方可保留原配置）。
  static ({
    List<BiliFeedRule> rules,
    VideoSearchFilterSelection? filter,
    ArchiveFilterType? sortOrder,
    BiliFeedChannelType? channelType,
    bool? useFilterSyntax,
    bool? onlyCuratedQuality,
  })
  parseSingleChannelData(dynamic json) {
    final List list;
    VideoSearchFilterSelection? filter;
    ArchiveFilterType? sortOrder;
    BiliFeedChannelType? channelType;
    bool? useFilterSyntax;
    bool? onlyCuratedQuality;
    if (json is List) {
      list = json;
    } else if (json is Map && json['channel'] is Map && json['rules'] is List) {
      final rawChMap = Map<String, dynamic>.from(json['channel'] as Map);
      final ch = BiliFeedChannel.fromJson(rawChMap);
      list = json['rules'] as List;
      channelType = ch.resolvedChannelType;
      filter = ch.searchFilterSelection;
      if (!ch.isUpSpaceChannel) {
        sortOrder = ch.resolvedSortOrder;
        if (rawChMap.containsKey('useFilterSyntax')) {
          useFilterSyntax = BiliFeedRule._parseBool(
            rawChMap['useFilterSyntax'],
          );
        }
      }
      if (rawChMap.containsKey('onlyCuratedQuality')) {
        onlyCuratedQuality = BiliFeedRule._parseBool(
          rawChMap['onlyCuratedQuality'],
        );
      }
    } else if (json is Map && json['curatedFeedRules'] is List) {
      list = json['curatedFeedRules'] as List;
      if (json['channelTypeName'] is String) {
        channelType = BiliFeedChannel.parseChannelType(
          json['channelTypeName'] as String,
        );
      }
      if (json['filter'] is Map) {
        filter = VideoSearchFilterSelection.fromJson(
          Map<String, dynamic>.from(json['filter'] as Map),
        );
      }
      if (json.containsKey('sortOrderName')) {
        final rawSortOrder = json['sortOrderName'];
        sortOrder = BiliFeedChannel.parseSortOrder(
          rawSortOrder is String ? rawSortOrder : null,
        );
      }
      useFilterSyntax = BiliFeedRule._parseBool(json['useFilterSyntax']);
      onlyCuratedQuality = BiliFeedRule._parseBool(json['onlyCuratedQuality']);
    } else if (json is Map && json['rules'] is List) {
      list = json['rules'] as List;
      if (json['channelTypeName'] is String) {
        channelType = BiliFeedChannel.parseChannelType(
          json['channelTypeName'] as String,
        );
      }
      if (json['filter'] is Map) {
        filter = VideoSearchFilterSelection.fromJson(
          Map<String, dynamic>.from(json['filter'] as Map),
        );
      }
      if (json.containsKey('sortOrderName')) {
        final rawSortOrder = json['sortOrderName'];
        sortOrder = BiliFeedChannel.parseSortOrder(
          rawSortOrder is String ? rawSortOrder : null,
        );
      }
      useFilterSyntax = BiliFeedRule._parseBool(json['useFilterSyntax']);
      onlyCuratedQuality = BiliFeedRule._parseBool(json['onlyCuratedQuality']);
    } else {
      throw '数据格式错误，须为规则数组';
    }

    final newRules = <BiliFeedRule>[];
    for (int i = 0; i < list.length; i++) {
      final item = list[i];
      if (item is Map) {
        final rule = BiliFeedRule.fromJson(Map<String, dynamic>.from(item))
          ..order = i;
        newRules.add(rule);
      } else if (item is String && item.trim().isNotEmpty) {
        newRules.add(
          BiliFeedRule(
            id: BiliFeedRule.generateFallbackId(),
            keyword: item.trim(),
            order: i,
          ),
        );
      }
    }
    if (newRules.isEmpty) {
      throw '未找到有效的选推规则';
    }
    return (
      rules: newRules,
      filter: filter,
      sortOrder: sortOrder,
      channelType: channelType,
      useFilterSyntax: useFilterSyntax,
      onlyCuratedQuality: onlyCuratedQuality,
    );
  }

  static List<BiliFeedRule> _ensureUniqueRuleIds(List<BiliFeedRule> rules) {
    final seenIds = <String>{};
    final result = <BiliFeedRule>[];
    for (final rule in rules) {
      final rawId = rule.id.trim();
      if (rawId.isNotEmpty && seenIds.add(rawId)) {
        result.add(rule);
      } else {
        String nextId;
        do {
          nextId = BiliFeedRule.generateFallbackId();
        } while (!seenIds.add(nextId));
        result.add(
          BiliFeedRule(
            id: nextId,
            keyword: rule.keyword,
            enabled: rule.enabled,
            order: rule.order,
            currentPage: rule.currentPage,
            upMid: rule.upMid,
            upFace: rule.upFace,
          ),
        );
      }
    }
    return result;
  }

  /// 导入单频道规则及可选的筛选、排序与开关配置并持久化
  static Future<
    ({
      List<BiliFeedRule> rules,
      VideoSearchFilterSelection? filter,
      ArchiveFilterType? sortOrder,
      BiliFeedChannelType? channelType,
      bool? useFilterSyntax,
      bool? onlyCuratedQuality,
    })
  >
  importSingleChannelData(
    dynamic json, {
    String channelId = defaultChannelId,
  }) async {
    final parsed = parseSingleChannelData(json);
    final targetChannel = getChannel(channelId);
    final isUpSpaceTarget = targetChannel?.isUpSpaceChannel ?? false;

    List<BiliFeedRule> effectiveRules = parsed.rules;
    VideoSearchFilterSelection? effectiveFilter = parsed.filter;
    ArchiveFilterType? effectiveSortOrder = parsed.sortOrder;
    bool? effectiveUseFilterSyntax = parsed.useFilterSyntax;
    final bool? effectiveOnlyCuratedQuality = parsed.onlyCuratedQuality;

    if (isUpSpaceTarget) {
      if (parsed.channelType == BiliFeedChannelType.keyword) {
        throw '该配置属于「关键词选推」频道，无法导入到「UP主精选」频道';
      }
      final seenMids = <int>{};
      effectiveRules = [
        for (final r in parsed.rules)
          if (r.isUpRule && seenMids.add(r.upMid!)) r,
      ];
      if (effectiveRules.isEmpty) {
        throw '未找到有效的UP主信息，请检查配置是否完整';
      }
      for (int i = 0; i < effectiveRules.length; i++) {
        final rule = effectiveRules[i];
        if (rule.keyword.trim().isEmpty) {
          rule.keyword = 'UID:${rule.upMid}';
        }
        rule.order = i;
      }
      if (effectiveFilter != null) {
        effectiveFilter = VideoSearchFilterSelection(
          pubTimeType: effectiveFilter.pubTimeType,
          customBegin: effectiveFilter.customBegin,
          customEnd: effectiveFilter.customEnd,
          durationType: VideoDurationType.all,
          minDurationMinutes:
              effectiveFilter.normalizedMinDurationMinutes ??
              VideoSearchFilterHelper.migrateUpSpaceDurationToMinMinutes(
                effectiveFilter.durationType,
              ),
          zoneType: VideoZoneType.all,
        );
      }
      effectiveSortOrder = null;
      effectiveUseFilterSyntax = null;
    } else if (parsed.channelType == BiliFeedChannelType.upSpace) {
      throw '该配置属于「UP主精选」频道，请导入到UP主频道';
    }

    for (final rule in effectiveRules) {
      rule.currentPage = 1;
    }
    effectiveRules = _ensureUniqueRuleIds(effectiveRules);

    await saveRules(effectiveRules, channelId: channelId);
    if (effectiveFilter != null ||
        effectiveSortOrder != null ||
        effectiveUseFilterSyntax != null ||
        effectiveOnlyCuratedQuality != null) {
      final channels = getChannels();
      bool changed = false;
      for (final ch in channels) {
        if (ch.id == channelId) {
          if (effectiveFilter != null) {
            ch.applySearchFilter(effectiveFilter);
            changed = true;
          }
          if (effectiveSortOrder != null) {
            ch.applySortOrder(effectiveSortOrder);
            changed = true;
          }
          if (effectiveUseFilterSyntax != null) {
            ch.useFilterSyntax = effectiveUseFilterSyntax;
            changed = true;
          }
          if (effectiveOnlyCuratedQuality != null) {
            ch.onlyCuratedQuality = effectiveOnlyCuratedQuality;
            changed = true;
          }
          break;
        }
      }
      if (changed) {
        await saveChannels(channels);
      }
    }
    return (
      rules: effectiveRules,
      filter: effectiveFilter,
      sortOrder: effectiveSortOrder,
      channelType: parsed.channelType,
      useFilterSyntax: effectiveUseFilterSyntax,
      onlyCuratedQuality: effectiveOnlyCuratedQuality,
    );
  }

  /// 删除指定频道对应的规则与缓存数据
  static Future<void> deleteChannelData(String channelId) async {
    try {
      // 先同步挂起磁盘缓存删除屏障，避免在 await Hive delete 期间并发 load() 读到旧盘文件
      final deleteDiskFuture = BiliFeedCacheStore.instance.delete(channelId);
      await GStorage.setting.delete(_rulesKey(channelId));
      await GStorage.setting.delete(_lastDataKey(channelId));
      await GStorage.localCache.delete(_lastDataKey(channelId));
      await GStorage.localCache.delete(_lastDataFingerprintKey(channelId));
      await deleteDiskFuture;
    } catch (_) {}
  }

  /// 导出全频道打包配置（包含频道元数据及各自规则列表；保持数组格式以兼容既有消费者）
  static List<Map<String, dynamic>> exportAllChannelsData() {
    final channels = getChannels();
    return channels.map((c) {
      final rules = getRules(channelId: c.id);
      return {
        'channel': c.toJson(),
        'rules': rules.map((r) => r.toJson()).toList(),
      };
    }).toList();
  }

  /// 导出包含一级分组结构的全频道打包配置（`{version: 2, groups: [...], channels: [...]}`）
  static Map<String, dynamic> exportAllChannelsBundle() {
    final groups = getGroups();
    return {
      'version': 2,
      'groups': groups.map((g) => g.toJson()).toList(),
      'channels': exportAllChannelsData(),
    };
  }

  /// 读取当前已持久化在 Hive 中的频道 ID 集合（不触发默认频道兜底写入）
  static Set<String> _getStoredChannelIds() {
    try {
      final raw = GStorage.setting.get(SettingBoxKey.curatedFeedChannels);
      if (raw is List) {
        final ids = <String>{};
        for (final entry in raw) {
          if (entry is Map) {
            final id = BiliFeedRule._parseNonEmptyString(entry['id']);
            if (id != null) ids.add(id);
          }
        }
        return ids;
      }
    } catch (_) {}
    return <String>{};
  }

  /// 导入全频道打包配置，返回解析后的新频道列表
  static Future<List<BiliFeedChannel>> importAllChannelsData(
    dynamic json,
  ) async {
    final List list;
    final List<BiliFeedGroup> importedGroups = <BiliFeedGroup>[];
    final Map<String, String> groupIdRemap = <String, String>{};
    if (json is List) {
      list = json;
    } else if (json is Map && json['channels'] is List) {
      list = json['channels'] as List;
      if (json['groups'] is List) {
        final seenGroupIds = <String>{};
        for (final rawGroup in json['groups'] as List) {
          if (rawGroup is! Map) continue;
          var parsedGroup = BiliFeedGroup.fromJson(
            Map<String, dynamic>.from(rawGroup),
          );
          final origId = parsedGroup.id.trim();
          if (origId.isEmpty || !seenGroupIds.add(origId)) {
            String nextGid;
            do {
              nextGid = BiliFeedGroup.generateId();
            } while (!seenGroupIds.add(nextGid));
            if (origId.isNotEmpty) {
              groupIdRemap[origId] = nextGid;
            }
            parsedGroup = parsedGroup.copyWith(id: nextGid);
          } else {
            groupIdRemap[origId] = origId;
          }
          importedGroups.add(parsedGroup);
        }
      }
    } else {
      throw '数据格式错误，须为频道数组';
    }

    final prepared = <({BiliFeedChannel channel, List<BiliFeedRule> rules})>[];
    final seenChannelIds = <String>{};
    bool sawRuleOnlyEntry = false;

    for (int i = 0; i < list.length; i++) {
      final entry = list[i];
      if (entry is! Map) continue;

      final Map<String, dynamic> channelMap;
      if (entry['channel'] is Map) {
        channelMap = Map<String, dynamic>.from(entry['channel'] as Map);
      } else {
        // 拦截误导入的单频道规则数组（含 keyword 且无 channel/name/rules）或空/无效对象 {}
        final hasChannelFields =
            BiliFeedRule._parseNonEmptyString(entry['name']) != null ||
            entry['rules'] is List;
        if (!hasChannelFields) {
          if (entry.containsKey('keyword')) {
            sawRuleOnlyEntry = true;
          }
          continue;
        }
        channelMap = Map<String, dynamic>.from(entry);
      }
      BiliFeedChannel channel = BiliFeedChannel.fromJson(channelMap);

      final rawChId = channel.id.trim();
      if (rawChId.isEmpty || !seenChannelIds.add(rawChId)) {
        String nextId;
        do {
          nextId = BiliFeedChannel.generateFallbackId();
        } while (!seenChannelIds.add(nextId));
        channel = channel.copyWith(id: nextId);
      } else if (rawChId != channel.id) {
        channel = channel.copyWith(id: rawChId);
      }
      if (importedGroups.isEmpty) {
        channel
          ..groupId = null
          ..order = prepared.length;
      } else {
        final rawGid = channel.groupId?.trim();
        final mappedGid = (rawGid != null && rawGid.isNotEmpty)
            ? groupIdRemap[rawGid]
            : null;
        channel.groupId = mappedGid;
      }

      if (channel.isUpSpaceChannel) {
        channel
          ..zoneTypeName = null
          ..sortOrderName = null;
      }

      final rawRules = entry['rules'];
      List<BiliFeedRule> parsedRules = <BiliFeedRule>[];
      if (rawRules is List) {
        for (int j = 0; j < rawRules.length; j++) {
          final r = rawRules[j];
          if (r is Map) {
            final rule = BiliFeedRule.fromJson(Map<String, dynamic>.from(r))
              ..order = parsedRules.length;
            parsedRules.add(rule);
          } else if (r is String && r.trim().isNotEmpty) {
            parsedRules.add(
              BiliFeedRule(
                id: BiliFeedRule.generateFallbackId(),
                keyword: r.trim(),
                order: parsedRules.length,
              ),
            );
          }
        }
      }

      if (channel.isUpSpaceChannel) {
        final seenMids = <int>{};
        parsedRules = [
          for (final r in parsedRules)
            if (r.isUpRule && seenMids.add(r.upMid!)) r,
        ];
        for (int j = 0; j < parsedRules.length; j++) {
          final rule = parsedRules[j];
          if (rule.keyword.trim().isEmpty) {
            rule.keyword = 'UID:${rule.upMid}';
          }
          rule.order = j;
        }
      } else {
        for (int j = 0; j < parsedRules.length; j++) {
          parsedRules[j].order = j;
        }
      }

      parsedRules = _ensureUniqueRuleIds(parsedRules);
      prepared.add((channel: channel, rules: parsedRules));
    }

    if (prepared.isEmpty) {
      if (sawRuleOnlyEntry) {
        throw '检测到单频道规则配置，请使用「导入单个频道」或在规则页导入';
      }
      throw '未找到有效的选推频道配置';
    }

    final previousChannelIds = _getStoredChannelIds();

    // 全部频道与规则在内存中校验并规范化完成后再统一写入 Hive，避免中途异常导致部分脏写
    for (final item in prepared) {
      await saveRules(item.rules, channelId: item.channel.id);
    }
    final newChannels = prepared.map((e) => e.channel).toList();
    if (importedGroups.isNotEmpty) {
      final saved = await saveChannelsAndGroups(
        channels: newChannels,
        groups: importedGroups,
      );
      newChannels
        ..clear()
        ..addAll(saved.channels);
    } else {
      await saveGroups(const <BiliFeedGroup>[]);
      await saveChannels(newChannels);
    }

    // 清理被全量导入移除的旧频道规则、Hive 缓存及独立磁盘缓存文件，防止孤儿数据累积
    final importedIds = newChannels.map((c) => c.id).toSet();
    for (final oldId in previousChannelIds) {
      if (!importedIds.contains(oldId)) {
        await deleteChannelData(oldId);
      }
    }
    await BiliFeedCacheStore.instance.pruneExcept(importedIds);

    return newChannels;
  }

  /// 将单个频道配置导入并追加为新频道（不覆盖现有其他频道）
  ///
  /// 兼容：
  /// - 频道管理页「导出频道」格式：`{channel: {...}, rules: [...]}`
  /// - 规则管理页「导出规则/UP 主」格式：`{rules: [...], filter: {...}, sortOrderName?: '...', channelTypeName?: '...'}`
  /// - 历史格式：`{curatedFeedRules: [...]}`、纯规则数组 `[...]` 或仅含 1 个频道对象的单元素数组
  static Future<BiliFeedChannel> importSingleChannelAsNew(dynamic json) async {
    dynamic effectiveJson = json;
    if (effectiveJson is Map && effectiveJson['channels'] is List) {
      final chList = effectiveJson['channels'] as List;
      if (chList.length == 1 && chList.first is Map) {
        effectiveJson = chList.first;
      } else {
        throw '检测到多频道配置，请使用「导入全部频道」';
      }
    } else if (effectiveJson is List &&
        effectiveJson.isNotEmpty &&
        effectiveJson.every((e) => e is Map && e['channel'] is Map)) {
      if (effectiveJson.length == 1) {
        effectiveJson = effectiveJson.first;
      } else {
        throw '检测到多频道配置，请使用「导入全部频道」';
      }
    }

    final existingChannels = getChannels();
    final existingIds = existingChannels.map((c) => c.id).toSet();
    String nextChannelId;
    do {
      nextChannelId = BiliFeedChannel.generateFallbackId();
    } while (!existingIds.add(nextChannelId));

    BiliFeedChannel newChannel;
    List<BiliFeedRule> parsedRules;

    if (effectiveJson is Map && effectiveJson['channel'] is Map) {
      final rawChannel = BiliFeedChannel.fromJson(
        Map<String, dynamic>.from(effectiveJson['channel'] as Map),
      );
      newChannel = rawChannel.copyWith(
        id: nextChannelId,
        enabled: true,
        order: nextTopLevelOrder(existingChannels, getGroups()),
        groupId: null,
      );
      if (newChannel.isUpSpaceChannel) {
        newChannel
          ..zoneTypeName = null
          ..sortOrderName = null;
      }
      final rawRules = effectiveJson['rules'];
      parsedRules = <BiliFeedRule>[];
      if (rawRules is List) {
        for (final r in rawRules) {
          if (r is Map) {
            parsedRules.add(
              BiliFeedRule.fromJson(Map<String, dynamic>.from(r))
                ..order = parsedRules.length
                ..currentPage = 1,
            );
          } else if (r is String && r.trim().isNotEmpty) {
            parsedRules.add(
              BiliFeedRule(
                id: BiliFeedRule.generateFallbackId(),
                keyword: r.trim(),
                order: parsedRules.length,
              ),
            );
          }
        }
      }
    } else {
      final parsed = parseSingleChannelData(effectiveJson);
      final isUpSpace =
          parsed.channelType == BiliFeedChannelType.upSpace ||
          (parsed.channelType == null &&
              parsed.rules.isNotEmpty &&
              parsed.rules.every((r) => r.isUpRule));
      String? rawName;
      bool? useFilterSyntax;
      bool? onlyCuratedQuality;
      if (effectiveJson is Map) {
        rawName = BiliFeedRule._parseNonEmptyString(
          effectiveJson['channelName'] ?? effectiveJson['name'],
        );
        useFilterSyntax = BiliFeedRule._parseBool(
          effectiveJson['useFilterSyntax'],
        );
        onlyCuratedQuality = BiliFeedRule._parseBool(
          effectiveJson['onlyCuratedQuality'],
        );
      }
      newChannel = BiliFeedChannel(
        id: nextChannelId,
        name: BiliFeedChannel.normalizeName(
          rawName ?? (isUpSpace ? '导入UP' : '导入'),
        ),
        enabled: true,
        order: existingChannels.length,
        useFilterSyntax: isUpSpace ? null : useFilterSyntax,
        onlyCuratedQuality: onlyCuratedQuality,
        channelTypeName: isUpSpace ? BiliFeedChannelType.upSpace.name : null,
      );
      if (parsed.filter != null) {
        newChannel.applySearchFilter(parsed.filter!);
      }
      if (!isUpSpace && parsed.sortOrder != null) {
        newChannel.applySortOrder(parsed.sortOrder!);
      }
      parsedRules = [
        for (final r in parsed.rules)
          BiliFeedRule(
            id: r.id,
            keyword: r.keyword,
            enabled: r.enabled,
            order: r.order,
            currentPage: 1,
            upMid: r.upMid,
            upFace: r.upFace,
          ),
      ];
    }

    if (newChannel.isUpSpaceChannel) {
      final seenMids = <int>{};
      parsedRules = [
        for (final r in parsedRules)
          if (r.isUpRule && seenMids.add(r.upMid!)) r,
      ];
      for (int i = 0; i < parsedRules.length; i++) {
        final rule = parsedRules[i];
        if (rule.keyword.trim().isEmpty) {
          rule.keyword = 'UID:${rule.upMid}';
        }
        rule
          ..order = i
          ..currentPage = 1;
      }
    } else {
      for (int i = 0; i < parsedRules.length; i++) {
        parsedRules[i]
          ..order = i
          ..currentPage = 1;
      }
    }

    parsedRules = _ensureUniqueRuleIds(parsedRules);
    await saveRules(parsedRules, channelId: newChannel.id);
    final updatedChannels = [...existingChannels, newChannel];
    await saveChannels(updatedChannels);
    return newChannel;
  }

  /// 读取指定频道的选推规则，默认频道按需执行一次性历史版本词条迁移；仅在键缺失时生成默认规则
  static List<BiliFeedRule> getRules({String channelId = defaultChannelId}) {
    try {
      final raw = GStorage.setting.get(_rulesKey(channelId));
      if (raw is List) {
        if (raw.isEmpty) {
          return [];
        }
        final rules = raw.map((item) {
          if (item is Map) {
            return BiliFeedRule.fromJson(Map<String, dynamic>.from(item));
          } else if (item is String) {
            return BiliFeedRule(
              id: BiliFeedRule.generateFallbackId(),
              keyword: item,
            );
          }
          return BiliFeedRule(
            id: BiliFeedRule.generateFallbackId(),
            keyword: item.toString(),
          );
        }).toList()..sort((a, b) => a.order.compareTo(b.order));

        if (channelId == defaultChannelId) {
          final migratedVer = GStorage.setting.get(
            _defaultRulesMigrationVersionKey,
          );
          if (migratedVer is! int ||
              migratedVer < _currentDefaultRulesMigrationVersion) {
            // 仅执行一次历史版本旧默认词条迁移，避免覆盖用户后续手动添加的同名规则
            const oldDefaults = ['Flutter -测试', '#以撒', '@嘤武罗'];
            const previousDefaults = ['TED演讲', '#余华', '@影视飓风'];
            const v4Defaults = ['TED演讲', '余华 #余华', '@影视飓风'];
            final currentKeywords = rules.map((r) => r.keyword).toList();
            if (currentKeywords.length == 3 &&
                ((currentKeywords[0] == oldDefaults[0] &&
                        currentKeywords[1] == oldDefaults[1] &&
                        currentKeywords[2] == oldDefaults[2]) ||
                    (currentKeywords[0] == previousDefaults[0] &&
                        currentKeywords[1] == previousDefaults[1] &&
                        currentKeywords[2] == previousDefaults[2]) ||
                    (currentKeywords[0] == v4Defaults[0] &&
                        currentKeywords[1] == v4Defaults[1] &&
                        currentKeywords[2] == v4Defaults[2]))) {
              GStorage.setting.put(
                _defaultRulesMigrationVersionKey,
                _currentDefaultRulesMigrationVersion,
              );
              return _generateDefaultRules();
            }

            bool migrated = false;
            final initialLen = rules.length;
            rules.removeWhere(
              (rule) =>
                  rule.keyword == '八极拳' ||
                  rule.keyword == '#"八极拳" -#"ai" -#"二次元" -#业余',
            );
            if (rules.length != initialLen) {
              migrated = true;
              for (int i = 0; i < rules.length; i++) {
                rules[i].order = i;
              }
            }

            for (final rule in rules) {
              if (rule.keyword == '@渗透之c君') {
                rule.keyword = '@影视飓风';
                migrated = true;
              } else if (rule.keyword == 'TED演讲') {
                rule.keyword = 'TED';
                migrated = true;
              }
            }

            GStorage.setting.put(
              _defaultRulesMigrationVersionKey,
              _currentDefaultRulesMigrationVersion,
            );
            if (rules.isEmpty) {
              return _generateDefaultRules();
            }
            if (migrated) {
              saveRules(rules, channelId: channelId);
            }
          }
        }

        return rules;
      }
    } catch (_) {}

    if (channelId == defaultChannelId) {
      GStorage.setting.put(
        _defaultRulesMigrationVersionKey,
        _currentDefaultRulesMigrationVersion,
      );
      return _generateDefaultRules();
    }
    return [];
  }

  static List<BiliFeedRule> _generateDefaultRules({
    String channelId = defaultChannelId,
  }) {
    final defaults = defaultKeywords.asMap().entries.map((entry) {
      return BiliFeedRule(
        id: 'default_${channelId}_${entry.key}',
        keyword: entry.value,
        enabled: true,
        order: entry.key,
        currentPage: 1,
      );
    }).toList();
    saveRules(defaults, channelId: channelId);
    return defaults;
  }

  /// 生成一份默认词条列表供新建频道模板使用
  static List<BiliFeedRule> buildDefaultRulesForChannel(String channelId) {
    return defaultKeywords.asMap().entries.map((entry) {
      return BiliFeedRule(
        id: '${channelId}_default_${entry.key}',
        keyword: entry.value,
        enabled: true,
        order: entry.key,
        currentPage: 1,
      );
    }).toList();
  }

  /// 持久化保存指定频道的规则列表
  static Future<void> saveRules(
    List<BiliFeedRule> rules, {
    String channelId = defaultChannelId,
  }) async {
    final list = rules.map((r) => r.toJson()).toList();
    await GStorage.setting.put(_rulesKey(channelId), list);
    if (channelId == defaultChannelId) {
      await GStorage.setting.put(
        _defaultRulesMigrationVersionKey,
        _currentDefaultRulesMigrationVersion,
      );
    }
  }

  /// 更新单条规则的分页游标
  static Future<void> updateRulePage(
    String ruleId,
    int page, {
    String channelId = defaultChannelId,
  }) async {
    final rules = getRules(channelId: channelId);
    bool found = false;
    for (final rule in rules) {
      if (rule.id == ruleId) {
        rule.currentPage = page;
        found = true;
        break;
      }
    }
    if (found) {
      await saveRules(rules, channelId: channelId);
    }
  }

  /// 批量更新多词条游标，单次刷新仅触发 1 次持久化
  static Future<void> updateRulePages(
    Map<String, int> pageMap, {
    String channelId = defaultChannelId,
  }) async {
    if (pageMap.isEmpty) return;
    final rules = getRules(channelId: channelId);
    bool changed = false;
    for (final rule in rules) {
      if (pageMap.containsKey(rule.id) &&
          rule.currentPage != pageMap[rule.id]) {
        rule.currentPage = pageMap[rule.id]!;
        changed = true;
      }
    }
    if (changed) {
      await saveRules(rules, channelId: channelId);
    }
  }

  /// 将指定频道全部规则的分页游标重置为 1（供排序/筛选/语法等全量配置变更时使用，
  /// 避免未注册或被回收的频道控制器再次打开时沿用旧排序遗留页码跳过顶部内容）
  static Future<void> resetRulePages({
    String channelId = defaultChannelId,
  }) async {
    final rules = getRules(channelId: channelId);
    bool changed = false;
    for (final rule in rules) {
      if (rule.currentPage != 1) {
        rule.currentPage = 1;
        changed = true;
      }
    }
    if (changed) {
      await saveRules(rules, channelId: channelId);
    }
  }

  /// 缓存指定频道最近一批信息流视频（最多保留前 100 条），用于冷启动秒开展示
  static Future<void> saveLastFeedItems(
    List<BiliFeedVideoItemModel> items, {
    String channelId = defaultChannelId,
    String? configFingerprint,
  }) async {
    try {
      final key = _lastDataKey(channelId);
      final saveList = items.take(100).map((e) => e.toJson()).toList();
      await GStorage.localCache.put(key, saveList);
      final fp = configFingerprint ?? getChannel(channelId)?.configFingerprint;
      if (fp != null && fp.isNotEmpty) {
        await GStorage.localCache.put(_lastDataFingerprintKey(channelId), fp);
      }
      if (GStorage.setting.containsKey(key)) {
        await GStorage.setting.delete(key);
      }
    } catch (_) {}
  }

  /// 读取指定频道本地缓存的上次信息流列表
  static List<BiliFeedVideoItemModel> getLastFeedItems({
    String channelId = defaultChannelId,
    String? expectedConfigFingerprint,
  }) {
    try {
      if (expectedConfigFingerprint != null &&
          isLastFeedCacheStale(
            channelId: channelId,
            expectedConfigFingerprint: expectedConfigFingerprint,
          )) {
        return [];
      }
      final key = _lastDataKey(channelId);
      final cached = GStorage.localCache.get(key);
      final raw = (cached is List && cached.isNotEmpty)
          ? cached
          : GStorage.setting.get(key);
      if (raw is List && raw.isNotEmpty) {
        final items = <BiliFeedVideoItemModel>[];
        for (final entry in raw) {
          if (entry is Map) {
            try {
              items.add(
                BiliFeedVideoItemModel.fromJson(
                  Map<String, dynamic>.from(entry),
                ),
              );
            } catch (_) {}
          }
        }
        return items;
      }
    } catch (_) {}
    return [];
  }

  /// 清空指定频道本地信息流缓存（含 Hive 快照与独立完整/库存文件）
  static Future<void> clearLastFeedItems({
    String channelId = defaultChannelId,
  }) async {
    try {
      // 先同步挂起磁盘缓存删除屏障，避免在 await Hive delete 期间并发 load() 读到旧盘文件
      final deleteDiskFuture = BiliFeedCacheStore.instance.delete(channelId);
      final key = _lastDataKey(channelId);
      await GStorage.localCache.delete(key);
      await GStorage.localCache.delete(_lastDataFingerprintKey(channelId));
      if (GStorage.setting.containsKey(key)) {
        await GStorage.setting.delete(key);
      }
      await deleteDiskFuture;
    } catch (_) {}
  }

  /// 清空全部频道的本地信息流缓存（清理 Hive `localCache`/`setting` 中所有 `curatedFeedLastData*` 键与全部独立缓存文件）
  static Future<void> clearAllLastFeedItems() async {
    try {
      // 先同步挂起磁盘缓存全局清空屏障，避免在 await Hive deleteAll 期间并发 load() 读到旧盘文件
      final clearDiskFuture = BiliFeedCacheStore.instance.clearAll();
      const prefix = SettingBoxKey.curatedFeedLastData;
      final localKeys = GStorage.localCache.keys
          .where(
            (k) =>
                k is String && (k == prefix || k.startsWith('${prefix}_')),
          )
          .toList(growable: false);
      if (localKeys.isNotEmpty) {
        await GStorage.localCache.deleteAll(localKeys);
      }
      final settingKeys = GStorage.setting.keys
          .where(
            (k) =>
                k is String && (k == prefix || k.startsWith('${prefix}_')),
          )
          .toList(growable: false);
      if (settingKeys.isNotEmpty) {
        await GStorage.setting.deleteAll(settingKeys);
      }
      await clearDiskFuture;
    } catch (_) {}
  }
}

// 别名保证向后兼容
typedef CuratedFeedRule = BiliFeedRule;
typedef CuratedFeedStorage = BiliFeedStorage;
