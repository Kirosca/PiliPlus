import 'package:PiliPlus/bili_feed/model/bili_feed_video_item.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';

/// 选推单条订阅规则模型（对应设置页中的一条关键词/语法规则）
class BiliFeedRule {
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

  BiliFeedRule({
    required this.id,
    required this.keyword,
    this.enabled = true,
    this.order = 0,
    this.currentPage = 1,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'keyword': keyword,
        'enabled': enabled,
        'order': order,
        'currentPage': currentPage,
      };

  factory BiliFeedRule.fromJson(Map<String, dynamic> json) => BiliFeedRule(
        id: json['id'] as String? ??
            DateTime.now().millisecondsSinceEpoch.toString(),
        keyword: json['keyword'] as String? ?? '',
        enabled: json['enabled'] as bool? ?? true,
        order: json['order'] as int? ?? 0,
        currentPage: json['currentPage'] as int? ?? 1,
      );
}

/// 选推规则与缓存的本地持久化管理（基于 Hive `GStorage.setting`）
class BiliFeedStorage {
  /// 首次使用或重置时的默认推荐词条
  static const List<String> defaultKeywords = [
    '@影视飓风',
    'TED',
    '斯坦福',
  ];

  /// 读取全部选推规则，并按需执行历史版本默认词条迁移；无有效数据时生成默认规则
  static List<BiliFeedRule> getRules() {
    try {
      final raw = GStorage.setting.get(SettingBoxKey.curatedFeedRules);
      if (raw is List && raw.isNotEmpty) {
        final rules = raw.map((item) {
          if (item is Map) {
            return BiliFeedRule.fromJson(Map<String, dynamic>.from(item));
          } else if (item is String) {
            return BiliFeedRule(
              id: DateTime.now().microsecondsSinceEpoch.toString(),
              keyword: item,
            );
          }
          return BiliFeedRule(
            id: DateTime.now().microsecondsSinceEpoch.toString(),
            keyword: item.toString(),
          );
        }).toList()
          ..sort((a, b) => a.order.compareTo(b.order));

        // 历史版本旧默认词条迁移：清理或替换为当前版本默认规则
        bool migrated = false;
        final initialLen = rules.length;
        rules.removeWhere((rule) =>
            rule.keyword == '八极拳' ||
            rule.keyword == '#"八极拳" -#"ai" -#"二次元" -#业余');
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

        if (rules.isEmpty) {
          return _generateDefaultRules();
        }

        const oldDefaults = ['Flutter -测试', '#以撒', '@嘤武罗'];
        const previousDefaults = ['TED演讲', '#余华', '@影视飓风'];
        const v4Defaults = ['TED演讲', '余华 #余华', '@影视飓风'];
        final currentKeywords = rules.map((r) => r.keyword).toList();
        if ((currentKeywords.length == 3 &&
            ((currentKeywords[0] == oldDefaults[0] &&
              currentKeywords[1] == oldDefaults[1] &&
              currentKeywords[2] == oldDefaults[2]) ||
             (currentKeywords[0] == previousDefaults[0] &&
              currentKeywords[1] == previousDefaults[1] &&
              currentKeywords[2] == previousDefaults[2]) ||
             (currentKeywords[0] == v4Defaults[0] &&
              currentKeywords[1] == v4Defaults[1] &&
              currentKeywords[2] == v4Defaults[2])))) {
          return _generateDefaultRules();
        }

        if (migrated) {
          saveRules(rules);
        }

        return rules;
      }
    } catch (_) {}

    return _generateDefaultRules();
  }

  static List<BiliFeedRule> _generateDefaultRules() {
    final defaults = defaultKeywords.asMap().entries.map((entry) {
      return BiliFeedRule(
        id: 'default_${entry.key}',
        keyword: entry.value,
        enabled: true,
        order: entry.key,
        currentPage: 1,
      );
    }).toList();
    saveRules(defaults);
    return defaults;
  }

  /// 持久化保存规则列表
  static Future<void> saveRules(List<BiliFeedRule> rules) async {
    final list = rules.map((r) => r.toJson()).toList();
    await GStorage.setting.put(SettingBoxKey.curatedFeedRules, list);
  }

  /// 更新单条规则的分页游标
  static Future<void> updateRulePage(String ruleId, int page) async {
    final rules = getRules();
    bool found = false;
    for (final rule in rules) {
      if (rule.id == ruleId) {
        rule.currentPage = page;
        found = true;
        break;
      }
    }
    if (found) {
      await saveRules(rules);
    }
  }

  /// 批量更新多词条游标，单次刷新仅触发 1 次持久化
  static Future<void> updateRulePages(Map<String, int> pageMap) async {
    if (pageMap.isEmpty) return;
    final rules = getRules();
    bool changed = false;
    for (final rule in rules) {
      if (pageMap.containsKey(rule.id) && rule.currentPage != pageMap[rule.id]) {
        rule.currentPage = pageMap[rule.id]!;
        changed = true;
      }
    }
    if (changed) {
      await saveRules(rules);
    }
  }

  /// 缓存最近一批信息流视频（最多保留前 100 条），用于冷启动秒开展示
  static Future<void> saveLastFeedItems(
      List<BiliFeedVideoItemModel> items) async {
    try {
      final saveList = items.take(100).map((e) => e.toJson()).toList();
      await GStorage.setting.put(SettingBoxKey.curatedFeedLastData, saveList);
    } catch (_) {}
  }

  /// 读取本地缓存的上次信息流列表
  static List<BiliFeedVideoItemModel> getLastFeedItems() {
    try {
      final raw = GStorage.setting.get(SettingBoxKey.curatedFeedLastData);
      if (raw is List && raw.isNotEmpty) {
        return raw
            .map((e) => BiliFeedVideoItemModel.fromJson(
                Map<String, dynamic>.from(e as Map)))
            .toList();
      }
    } catch (_) {}
    return [];
  }

  /// 清空本地信息流缓存（规则变更后调用，避免旧规则视频残留）
  static Future<void> clearLastFeedItems() async {
    try {
      await GStorage.setting.delete(SettingBoxKey.curatedFeedLastData);
    } catch (_) {}
  }
}

// 别名保证向后兼容
typedef CuratedFeedRule = BiliFeedRule;
typedef CuratedFeedStorage = BiliFeedStorage;
