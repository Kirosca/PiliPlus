/// 选推频道配置模型：首页每个独立的「选推」Tab 对应一个频道实例
class BiliFeedChannel {
  /// 频道唯一标识（默认频道为 `'default'`，新建频道使用时间戳生成）
  final String id;

  /// 首页 Tab 栏显示的频道名称（支持用户自定义修改）
  String name;

  /// 是否启用并在首页 Tab 栏展示
  bool enabled;

  /// 频道排序序号（越小越靠前）
  int order;

  BiliFeedChannel({
    required this.id,
    required this.name,
    this.enabled = true,
    this.order = 0,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'enabled': enabled,
        'order': order,
      };

  factory BiliFeedChannel.fromJson(Map<String, dynamic> json) =>
      BiliFeedChannel(
        id: json['id'] as String? ??
            DateTime.now().millisecondsSinceEpoch.toString(),
        name: (json['name'] as String?)?.trim().isNotEmpty == true
            ? (json['name'] as String).trim()
            : '选推',
        enabled: json['enabled'] as bool? ?? true,
        order: json['order'] as int? ?? 0,
      );
}
