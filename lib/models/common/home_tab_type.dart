import 'package:PiliPlus/models/common/enum_with_label.dart';
import 'package:PiliPlus/pages/common/common_controller.dart';
import 'package:PiliPlus/bili_feed/bili_feed_hook.dart';
import 'package:PiliPlus/pages/hot/controller.dart';
import 'package:PiliPlus/pages/hot/view.dart';
import 'package:PiliPlus/pages/live/controller.dart';
import 'package:PiliPlus/pages/live/view.dart';
import 'package:PiliPlus/pages/pgc/controller.dart';
import 'package:PiliPlus/pages/pgc/view.dart';
import 'package:PiliPlus/pages/rank/controller.dart';
import 'package:PiliPlus/pages/rank/view.dart';
import 'package:PiliPlus/pages/rcmd/controller.dart';
import 'package:PiliPlus/pages/rcmd/view.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

import 'package:PiliPlus/utils/extension/get_ext.dart';

enum HomeTabType implements EnumWithLabel {
  curated('选推'),
  live('直播'),
  rcmd('推荐'),
  hot('热门'),
  rank('分区'),
  bangumi('番剧'),
  cinema('影视'),
  ;

  @override
  final String label;
  const HomeTabType(this.label);

  ScrollOrRefreshMixin Function() get ctr => switch (this) {
    HomeTabType.curated => () => Get.putOrFind<BiliFeedController>(
      CuratedFeedController.new,
      tag: 'curated_${BiliFeedStorage.defaultChannelId}',
    ),
    HomeTabType.live => Get.find<LiveController>,
    HomeTabType.rcmd => Get.find<RcmdController>,
    HomeTabType.hot => Get.find<HotController>,
    HomeTabType.rank => Get.find<RankController>,
    HomeTabType.bangumi ||
    HomeTabType.cinema => () => Get.find<PgcController>(tag: name),
  };

  Widget get page => switch (this) {
    HomeTabType.curated => const CuratedFeedPage(),
    HomeTabType.live => const LivePage(),
    HomeTabType.rcmd => const RcmdPage(),
    HomeTabType.hot => const HotPage(),
    HomeTabType.rank => const RankPage(),
    HomeTabType.bangumi => const PgcPage(tabType: HomeTabType.bangumi),
    HomeTabType.cinema => const PgcPage(tabType: HomeTabType.cinema),
  };
}

/// 首页顶部 Tab 栏的运行时条目（支持将 `HomeTabType.curated` 展开为独立频道或一级分组）
class HomeTabEntry {
  final HomeTabType type;
  final String label;
  final String? channelId;
  final String? groupId;
  final List<String> subChannelIds;
  final ScrollOrRefreshMixin Function() ctr;
  final Widget Function() pageBuilder;

  bool get isCuratedGroup => groupId != null;

  bool containsChannel(String id) =>
      channelId == id || subChannelIds.contains(id);

  String get entryKey => groupId != null
      ? 'curated_group_$groupId'
      : channelId != null
      ? 'curated_$channelId'
      : type.name;

  const HomeTabEntry({
    required this.type,
    required this.label,
    this.channelId,
    this.groupId,
    this.subChannelIds = const <String>[],
    required this.ctr,
    required this.pageBuilder,
  });
}
