/// 选推频道配置模型：首页每个独立的「选推」Tab 对应一个频道实例
class BiliFeedChannel {
  /// 频道名称最大字数（含默认频道）
  static const int maxNameLength = 5;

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

  /// 是否按视频品质分加权优先排序（默认开启，关闭则恢复批次随机打散）
  bool? sortByQuality;

  bool get qualitySortEnabled => sortByQuality ?? true;

  /// 是否仅展示精选品级视频（默认关闭，开启后在流内即时过滤）
  bool? onlyCuratedQuality;

  bool get curatedOnlyEnabled => onlyCuratedQuality ?? false;

  BiliFeedChannel({
    required this.id,
    required this.name,
    this.enabled = true,
    this.order = 0,
    this.useFilterSyntax,
    this.sortByQuality,
    this.onlyCuratedQuality,
  });

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'enabled': enabled,
    'order': order,
    'useFilterSyntax': filterSyntaxEnabled,
    'sortByQuality': qualitySortEnabled,
    'onlyCuratedQuality': curatedOnlyEnabled,
  };

  factory BiliFeedChannel.fromJson(Map<String, dynamic> json) =>
      BiliFeedChannel(
        id:
            json['id'] as String? ??
            DateTime.now().millisecondsSinceEpoch.toString(),
        name: normalizeName(json['name'] as String?),
        enabled: json['enabled'] as bool? ?? true,
        order: json['order'] as int? ?? 0,
        useFilterSyntax: json['useFilterSyntax'] as bool?,
        sortByQuality: json['sortByQuality'] as bool?,
        onlyCuratedQuality: json['onlyCuratedQuality'] as bool?,
      );

  /// 规范化频道名称：去除首尾空白、空值回退为「选推」并截断至 [maxNameLength]
  static String normalizeName(String? raw) {
    final name = raw?.trim() ?? '';
    if (name.isEmpty) return '选推';
    return name.length > maxNameLength
        ? name.substring(0, maxNameLength)
        : name;
  }
}
