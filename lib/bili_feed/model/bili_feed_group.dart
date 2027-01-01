import 'package:PiliPlus/bili_feed/model/bili_feed_channel.dart';
import 'package:characters/characters.dart';

/// 选推一级分组模型：可将多个 [BiliFeedChannel] 折叠进首页同一个一级 Tab，
/// 点进后在视频流上方以通栏半透明二级子 Tab 切换。
class BiliFeedGroup {
  static int _fallbackIdSeq = 0;

  static String generateId() =>
      'grp_${DateTime.now().millisecondsSinceEpoch}_${++_fallbackIdSeq}';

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

  /// 分组唯一标识
  final String id;

  /// 一级 Tab 显示的分组名称（与频道名共享 3 全角字符 / 6 半角单位宽度上限）
  String name;

  /// 分组总开关：独立控制该分组在首页的显隐，保留组内各子频道各自的启用状态
  bool enabled;

  /// 在首页顶层（与独立频道统一排布）的排序序号（越小越靠前）
  int order;

  BiliFeedGroup({
    required this.id,
    required this.name,
    this.enabled = true,
    this.order = 0,
  });

  BiliFeedGroup copyWith({
    String? id,
    String? name,
    bool? enabled,
    int? order,
  }) {
    return BiliFeedGroup(
      id: id ?? this.id,
      name: name ?? this.name,
      enabled: enabled ?? this.enabled,
      order: order ?? this.order,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': normalizeName(name),
    'enabled': enabled,
    'order': order,
  };

  factory BiliFeedGroup.fromJson(Map<String, dynamic> json) => BiliFeedGroup(
    id: _parseNonEmptyString(json['id']) ?? generateId(),
    name: normalizeName(_parseString(json['name'])),
    enabled: _parseBool(json['enabled']) ?? true,
    order: _parseInt(json['order']) ?? 0,
  );

  /// 规范化分组名称：去除首尾空白、空值回退为「分组」并截断至 3 全角字符以内
  static String normalizeName(String? raw) {
    final trimmed = raw?.trim() ?? '';
    if (trimmed.isEmpty) return '分组';
    final truncated = BiliFeedChannel.truncateName(trimmed).trim();
    return truncated.isEmpty ? '分组' : truncated;
  }

  /// 在 [BiliFeedChannel.maxNameUnits]（6 半角单位）限制内生成不重名的名称：
  /// 若 [baseName] 未被占用则原样返回，否则依次尝试 `基名2`、`基名3`...，
  /// 超宽时按字形簇安全截断基名后再拼数字后缀（例如 `知识` -> `知识2`、`大师课` -> `大师2`）。
  static String uniqueNameWithSuffix(
    String baseName,
    Iterable<String> existingNames,
  ) {
    final normalizedBase = BiliFeedChannel.truncateName(baseName.trim()).trim();
    final fallbackBase = normalizedBase.isEmpty ? '选推' : normalizedBase;
    final used = existingNames.map((e) => e.trim()).toSet();
    if (!used.contains(fallbackBase)) {
      return fallbackBase;
    }

    for (int suffixNum = 2; suffixNum < 1000; suffixNum++) {
      final suffix = '$suffixNum';
      final suffixUnits = BiliFeedChannel.nameWidthUnits(suffix);
      final maxBaseUnits = BiliFeedChannel.maxNameUnits - suffixUnits;
      if (maxBaseUnits <= 0) break;
      final prefix = _truncateToUnits(fallbackBase, maxBaseUnits).trim();
      final candidate = '$prefix$suffix';
      if (candidate.isNotEmpty && !used.contains(candidate)) {
        return candidate;
      }
    }
    return fallbackBase;
  }

  static String _truncateToUnits(String text, int maxUnits) {
    if (text.isEmpty || maxUnits <= 0) return '';
    final buffer = StringBuffer();
    var used = 0;
    for (final g in text.characters) {
      final w = BiliFeedChannel.nameWidthUnits(g);
      if (used + w > maxUnits) break;
      buffer.write(g);
      used += w;
    }
    return buffer.toString();
  }
}

/// 顶层选推列表条目（独立一级频道或一级分组文件夹），供首页顶栏与频道管理页统一排序渲染
sealed class BiliFeedTopLevelItem {
  int get order;
  String get stableKey;
  const BiliFeedTopLevelItem();
}

/// 独立一级频道条目
final class BiliFeedStandaloneItem extends BiliFeedTopLevelItem {
  final BiliFeedChannel channel;

  const BiliFeedStandaloneItem(this.channel);

  @override
  int get order => channel.order;

  @override
  String get stableKey => 'channel_${channel.id}';
}

/// 一级分组文件夹条目（含归属该分组的有序子频道列表）
final class BiliFeedGroupItem extends BiliFeedTopLevelItem {
  final BiliFeedGroup group;
  final List<BiliFeedChannel> channels;

  const BiliFeedGroupItem({
    required this.group,
    required this.channels,
  });

  @override
  int get order => group.order;

  @override
  String get stableKey => 'group_${group.id}';

  /// 组内已开启的子频道列表（保持组内顺序）
  List<BiliFeedChannel> get enabledChannels =>
      channels.where((c) => c.enabled).toList(growable: false);
}

/// 一级分组的纯内存变更操作集（供频道管理页与单元测试共用）
abstract final class BiliFeedGroupOps {
  /// 将两个独立频道合并为一个新建一级分组（新分组排在目标频道原顶层位置）
  static ({
    BiliFeedGroup group,
    List<BiliFeedTopLevelItem> topItems,
  })
  mergeTwoStandalone({
    required List<BiliFeedTopLevelItem> currentTopItems,
    required String draggedChannelId,
    required String targetChannelId,
    required String groupName,
  }) {
    BiliFeedChannel? dragged;
    BiliFeedChannel? target;
    int targetPos = -1;
    final nextTop = <BiliFeedTopLevelItem>[];

    for (final item in currentTopItems) {
      switch (item) {
        case BiliFeedStandaloneItem(:final channel):
          if (channel.id == draggedChannelId) {
            dragged = channel;
            continue;
          }
          if (channel.id == targetChannelId) {
            target = channel;
            targetPos = nextTop.length;
            continue;
          }
          nextTop.add(item);
        case BiliFeedGroupItem(:final group, :final channels):
          final idx = channels.indexWhere((c) => c.id == draggedChannelId);
          if (idx >= 0) {
            final remaining = List<BiliFeedChannel>.from(channels);
            dragged = remaining.removeAt(idx);
            if (remaining.isNotEmpty) {
              nextTop.add(BiliFeedGroupItem(group: group, channels: remaining));
            }
          } else {
            nextTop.add(item);
          }
      }
    }

    if (dragged == null || target == null || targetPos < 0) {
      throw StateError('仅支持将有效频道合并到目标独立频道');
    }

    final group = BiliFeedGroup(
      id: BiliFeedGroup.generateId(),
      name: BiliFeedGroup.normalizeName(groupName),
      enabled: true,
      order: targetPos,
    );
    target
      ..groupId = group.id
      ..order = 0;
    dragged
      ..groupId = group.id
      ..order = 1;

    nextTop.insert(
      targetPos,
      BiliFeedGroupItem(group: group, channels: [target, dragged]),
    );
    return (group: group, topItems: nextTop);
  }

  /// 将任意频道（通常为组内子频道）移出原分组并精确插入到顶层 [insertIndex] 位置成为独立一级 Tab；
  /// 若原分组剩余 0 个频道则自动解散，并相应修正插入下标。
  static ({List<BiliFeedTopLevelItem> topItems, String? dissolvedGroupName})
  extractChannelToTopLevelAt({
    required List<BiliFeedTopLevelItem> currentTopItems,
    required String channelId,
    required int insertIndex,
  }) {
    BiliFeedChannel? extracted;
    String? dissolvedGroupName;
    int adjustedInsert = insertIndex;
    final nextTop = <BiliFeedTopLevelItem>[];

    for (int i = 0; i < currentTopItems.length; i++) {
      final item = currentTopItems[i];
      switch (item) {
        case BiliFeedStandaloneItem(:final channel):
          if (channel.id == channelId) {
            extracted = channel;
            if (i < insertIndex) {
              adjustedInsert -= 1;
            }
          } else {
            nextTop.add(item);
          }
        case BiliFeedGroupItem(:final group, :final channels):
          final idx = channels.indexWhere((c) => c.id == channelId);
          if (idx >= 0) {
            final remaining = List<BiliFeedChannel>.from(channels);
            extracted = remaining.removeAt(idx);
            if (remaining.isNotEmpty) {
              nextTop.add(BiliFeedGroupItem(group: group, channels: remaining));
            } else {
              dissolvedGroupName = group.name;
              if (i < insertIndex) {
                adjustedInsert -= 1;
              }
            }
          } else {
            nextTop.add(item);
          }
      }
    }

    if (extracted == null) {
      return (topItems: currentTopItems, dissolvedGroupName: null);
    }

    extracted.groupId = null;
    final clampedInsert = adjustedInsert.clamp(0, nextTop.length);
    nextTop.insert(clampedInsert, BiliFeedStandaloneItem(extracted));
    return (topItems: nextTop, dissolvedGroupName: dissolvedGroupName);
  }

  /// 将任意频道（独立频道或另一分组子频道）移入 [targetGroupId] 指定子位置（[insertSubIndex] 为 null 时追加至末尾）；
  /// 若原本就在 [targetGroupId] 内则执行组内重排；若原所属分组被掏空则自动解散。
  static ({List<BiliFeedTopLevelItem> topItems, String? dissolvedGroupName})
  moveChannelIntoGroupAt({
    required List<BiliFeedTopLevelItem> currentTopItems,
    required String channelId,
    required String targetGroupId,
    int? insertSubIndex,
  }) {
    BiliFeedChannel? moved;
    String? dissolvedGroupName;
    int? sameGroupOldIdx;
    final nextTop = <BiliFeedTopLevelItem>[];

    for (final item in currentTopItems) {
      switch (item) {
        case BiliFeedStandaloneItem(:final channel):
          if (channel.id == channelId) {
            moved = channel;
          } else {
            nextTop.add(item);
          }
        case BiliFeedGroupItem(:final group, :final channels):
          final idx = channels.indexWhere((c) => c.id == channelId);
          if (idx >= 0) {
            final remaining = List<BiliFeedChannel>.from(channels);
            moved = remaining.removeAt(idx);
            if (group.id == targetGroupId) {
              sameGroupOldIdx = idx;
              nextTop.add(BiliFeedGroupItem(group: group, channels: remaining));
            } else if (remaining.isNotEmpty) {
              nextTop.add(BiliFeedGroupItem(group: group, channels: remaining));
            } else {
              dissolvedGroupName = group.name;
            }
          } else {
            nextTop.add(item);
          }
      }
    }

    if (moved == null) {
      return (topItems: currentTopItems, dissolvedGroupName: null);
    }

    for (int i = 0; i < nextTop.length; i++) {
      final item = nextTop[i];
      if (item is BiliFeedGroupItem && item.group.id == targetGroupId) {
        final members = List<BiliFeedChannel>.from(item.channels);
        int targetIdx = insertSubIndex ?? members.length;
        if (sameGroupOldIdx != null && sameGroupOldIdx < targetIdx) {
          targetIdx -= 1;
        }
        targetIdx = targetIdx.clamp(0, members.length);
        moved.groupId = item.group.id;
        members.insert(targetIdx, moved);
        for (int j = 0; j < members.length; j++) {
          members[j].order = j;
        }
        nextTop[i] = BiliFeedGroupItem(group: item.group, channels: members);
        return (topItems: nextTop, dissolvedGroupName: dissolvedGroupName);
      }
    }

    return (topItems: currentTopItems, dissolvedGroupName: null);
  }

  /// 将一个独立频道追加进已有分组末尾
  static List<BiliFeedTopLevelItem> addStandaloneToGroup({
    required List<BiliFeedTopLevelItem> currentTopItems,
    required String draggedChannelId,
    required String targetGroupId,
  }) {
    BiliFeedChannel? dragged;
    final nextTop = <BiliFeedTopLevelItem>[];

    for (final item in currentTopItems) {
      if (item is BiliFeedStandaloneItem &&
          item.channel.id == draggedChannelId) {
        dragged = item.channel;
        continue;
      }
      nextTop.add(item);
    }
    if (dragged == null) return currentTopItems;

    for (int i = 0; i < nextTop.length; i++) {
      final item = nextTop[i];
      if (item is BiliFeedGroupItem && item.group.id == targetGroupId) {
        dragged
          ..groupId = item.group.id
          ..order = item.channels.length;
        nextTop[i] = BiliFeedGroupItem(
          group: item.group,
          channels: [...item.channels, dragged],
        );
        return nextTop;
      }
    }
    return currentTopItems;
  }

  /// 将组内某个子频道移出分组，放在原分组紧邻下方成为独立频道；
  /// 若原分组剩余 ≥1 个频道则保留分组，仅当剩 0 个频道时自动解散。
  static List<BiliFeedTopLevelItem> removeChannelFromGroup({
    required List<BiliFeedTopLevelItem> currentTopItems,
    required String channelId,
  }) {
    final nextTop = <BiliFeedTopLevelItem>[];
    for (final item in currentTopItems) {
      if (item is BiliFeedGroupItem) {
        final idx = item.channels.indexWhere((c) => c.id == channelId);
        if (idx >= 0) {
          final remaining = List<BiliFeedChannel>.from(item.channels);
          final removed = remaining.removeAt(idx)..groupId = null;
          if (remaining.isNotEmpty) {
            nextTop.add(
              BiliFeedGroupItem(group: item.group, channels: remaining),
            );
          }
          nextTop.add(BiliFeedStandaloneItem(removed));
          continue;
        }
      }
      nextTop.add(item);
    }
    return nextTop;
  }

  /// 解散指定分组：所有子频道原地展开为独立一级频道
  static List<BiliFeedTopLevelItem> dissolveGroup({
    required List<BiliFeedTopLevelItem> currentTopItems,
    required String groupId,
  }) {
    final nextTop = <BiliFeedTopLevelItem>[];
    for (final item in currentTopItems) {
      if (item is BiliFeedGroupItem && item.group.id == groupId) {
        for (final ch in item.channels) {
          ch.groupId = null;
          nextTop.add(BiliFeedStandaloneItem(ch));
        }
      } else {
        nextTop.add(item);
      }
    }
    return nextTop;
  }

  /// 一屏多选合并结果应用：
  /// - [targetGroupId] 为 `null` 时新建名为 [newGroupName] 的一级分组并放入 [selectedChannelIds]；
  /// - [targetGroupId] 非空时，将 [selectedChannelIds] 归入该分组（允许从其他分组直接迁入），
  ///   原在该分组内但未被勾选的频道自动移出为独立频道；
  /// - 任意因迁出而变空的分组自动解散。
  static ({
    BiliFeedGroup? targetGroup,
    List<BiliFeedTopLevelItem> topItems,
  })
  applyMultiSelectMerge({
    required List<BiliFeedTopLevelItem> currentTopItems,
    required Set<String> selectedChannelIds,
    String? targetGroupId,
    String? newGroupName,
  }) {
    // 收集所有频道的当前引用与出现顺序
    final allChannelsInOrder = <BiliFeedChannel>[];
    for (final item in currentTopItems) {
      switch (item) {
        case BiliFeedStandaloneItem(:final channel):
          allChannelsInOrder.add(channel);
        case BiliFeedGroupItem(:final channels):
          allChannelsInOrder.addAll(channels);
      }
    }

    final selectedChannels = [
      for (final ch in allChannelsInOrder)
        if (selectedChannelIds.contains(ch.id)) ch,
    ];

    BiliFeedGroup? resolvedGroup;
    if (targetGroupId == null) {
      if (selectedChannels.isEmpty) {
        return (targetGroup: null, topItems: currentTopItems);
      }
      resolvedGroup = BiliFeedGroup(
        id: BiliFeedGroup.generateId(),
        name: BiliFeedGroup.normalizeName(newGroupName),
        enabled: true,
      );
    } else {
      for (final item in currentTopItems) {
        if (item is BiliFeedGroupItem && item.group.id == targetGroupId) {
          resolvedGroup = item.group;
          break;
        }
      }
      if (resolvedGroup == null) {
        return (targetGroup: null, topItems: currentTopItems);
      }
    }

    final targetGid = resolvedGroup.id;
    final nextTop = <BiliFeedTopLevelItem>[];
    bool insertedGroup = false;

    for (final item in currentTopItems) {
      switch (item) {
        case BiliFeedStandaloneItem(:final channel):
          if (selectedChannelIds.contains(channel.id)) {
            if (targetGroupId == null && !insertedGroup) {
              insertedGroup = true;
              for (int i = 0; i < selectedChannels.length; i++) {
                selectedChannels[i]
                  ..groupId = targetGid
                  ..order = i;
              }
              nextTop.add(
                BiliFeedGroupItem(
                  group: resolvedGroup,
                  channels: selectedChannels,
                ),
              );
            }
          } else {
            nextTop.add(item);
          }
        case BiliFeedGroupItem(:final group, :final channels):
          if (group.id == targetGid) {
            insertedGroup = true;
            // 原在目标分组但被取消勾选的频道移出为独立频道
            final movedOut = <BiliFeedChannel>[];
            for (final ch in channels) {
              if (!selectedChannelIds.contains(ch.id)) {
                ch.groupId = null;
                movedOut.add(ch);
              }
            }
            if (selectedChannels.isNotEmpty) {
              // 保留原本已在目标组内成员的相对顺序，新迁入的追加在后
              final keptInTarget = [
                for (final ch in channels)
                  if (selectedChannelIds.contains(ch.id)) ch,
              ];
              final keptIds = keptInTarget.map((c) => c.id).toSet();
              final newlyAdded = [
                for (final ch in selectedChannels)
                  if (!keptIds.contains(ch.id)) ch,
              ];
              final mergedMembers = [...keptInTarget, ...newlyAdded];
              for (int i = 0; i < mergedMembers.length; i++) {
                mergedMembers[i]
                  ..groupId = targetGid
                  ..order = i;
              }
              nextTop.add(
                BiliFeedGroupItem(group: group, channels: mergedMembers),
              );
            }
            for (final ch in movedOut) {
              nextTop.add(BiliFeedStandaloneItem(ch));
            }
          } else {
            // 其他分组：踢除被迁入目标分组的频道；若被掏空则自动解散
            final remaining = <BiliFeedChannel>[];
            bool hadSelected = false;
            for (final ch in channels) {
              if (selectedChannelIds.contains(ch.id)) {
                hadSelected = true;
              } else {
                remaining.add(ch);
              }
            }
            if (remaining.isNotEmpty) {
              nextTop.add(BiliFeedGroupItem(group: group, channels: remaining));
            }
            if (targetGroupId == null && hadSelected && !insertedGroup) {
              insertedGroup = true;
              for (int i = 0; i < selectedChannels.length; i++) {
                selectedChannels[i]
                  ..groupId = targetGid
                  ..order = i;
              }
              nextTop.add(
                BiliFeedGroupItem(
                  group: resolvedGroup,
                  channels: selectedChannels,
                ),
              );
            }
          }
      }
    }

    if (!insertedGroup && selectedChannels.isNotEmpty) {
      for (int i = 0; i < selectedChannels.length; i++) {
        selectedChannels[i]
          ..groupId = targetGid
          ..order = i;
      }
      nextTop.add(
        BiliFeedGroupItem(group: resolvedGroup, channels: selectedChannels),
      );
    }

    final survivingGroup = nextTop.any(
      (e) => e is BiliFeedGroupItem && e.group.id == targetGid,
    )
        ? resolvedGroup
        : null;

    return (targetGroup: survivingGroup, topItems: nextTop);
  }

  /// 批量移除指定频道 ID 集合：
  /// - 独立频道命中即移除；
  /// - 分组内被清空的空分组自动移除，并在 [removedGroupNames] 中返回；
  /// - 返回剩余顶层条目与实际移除的频道 ID 列表。
  static ({
    List<BiliFeedTopLevelItem> topItems,
    List<String> removedChannelIds,
    List<String> removedGroupNames,
  })
  removeChannels({
    required List<BiliFeedTopLevelItem> currentTopItems,
    required Set<String> channelIdsToRemove,
  }) {
    if (channelIdsToRemove.isEmpty) {
      return (
        topItems: currentTopItems,
        removedChannelIds: const <String>[],
        removedGroupNames: const <String>[],
      );
    }

    final nextTop = <BiliFeedTopLevelItem>[];
    final removedChannelIds = <String>[];
    final removedGroupNames = <String>[];

    for (final item in currentTopItems) {
      switch (item) {
        case BiliFeedStandaloneItem(:final channel):
          if (channelIdsToRemove.contains(channel.id)) {
            removedChannelIds.add(channel.id);
          } else {
            nextTop.add(item);
          }
        case BiliFeedGroupItem(:final group, :final channels):
          final remaining = <BiliFeedChannel>[];
          for (final ch in channels) {
            if (channelIdsToRemove.contains(ch.id)) {
              removedChannelIds.add(ch.id);
            } else {
              remaining.add(ch);
            }
          }
          if (remaining.isNotEmpty) {
            nextTop.add(BiliFeedGroupItem(group: group, channels: remaining));
          } else if (channels.isNotEmpty) {
            removedGroupNames.add(group.name);
          }
      }
    }

    return (
      topItems: nextTop,
      removedChannelIds: removedChannelIds,
      removedGroupNames: removedGroupNames,
    );
  }

  /// 批量启用或关闭指定频道 ID 集合，返回实际发生状态变更的频道数：
  /// - 批量启用时，若选中子频道所属分组当前关闭，同步开启该分组以保证首页立即可见；
  /// - 批量关闭时，若某分组下全部子频道均被选中关闭，同步关闭该分组总开关。
  static int setChannelsEnabled({
    required List<BiliFeedTopLevelItem> currentTopItems,
    required Set<String> selectedChannelIds,
    required bool enabled,
  }) {
    if (selectedChannelIds.isEmpty) return 0;
    int changedChannels = 0;

    for (final item in currentTopItems) {
      switch (item) {
        case BiliFeedStandaloneItem(:final channel):
          if (selectedChannelIds.contains(channel.id) &&
              channel.enabled != enabled) {
            channel.enabled = enabled;
            changedChannels++;
          }
        case BiliFeedGroupItem(:final group, :final channels):
          bool anySelected = false;
          bool allSelected = channels.isNotEmpty;
          for (final ch in channels) {
            if (selectedChannelIds.contains(ch.id)) {
              anySelected = true;
              if (ch.enabled != enabled) {
                ch.enabled = enabled;
                changedChannels++;
              }
            } else {
              allSelected = false;
            }
          }
          if (enabled && anySelected && !group.enabled) {
            group.enabled = true;
          } else if (!enabled && allSelected && group.enabled) {
            group.enabled = false;
          }
      }
    }

    return changedChannels;
  }
}
