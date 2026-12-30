import 'dart:async';

import 'package:PiliPlus/bili_feed/core/bili_feed_request_scheduler.dart';
import 'package:PiliPlus/bili_feed/core/bili_history_progress_service.dart';
import 'package:PiliPlus/bili_feed/core/bili_video_blacklist_service.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_rule.dart';
import 'package:PiliPlus/bili_feed/page/bili_feed_controller.dart';
import 'package:PiliPlus/bili_feed/page/bili_quality_setting_view.dart';
import 'package:PiliPlus/pages/home/controller.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:get/get.dart';

/// 备份恢复后的定制模块运行时状态重载器
///
/// 全部定制配置（选推频道与规则、单视频黑名单、品质评分与净化开关）均持久化于
/// `GStorage.setting`，随原版 WebDAV / 本地 JSON 全量备份自动同步；
/// 恢复写入后调用 [reloadRuntimeState] 让内存缓存与 UI 状态无需重启即刻生效。
abstract final class BiliCustomSync {
  static void reloadRuntimeState() {
    try {
      BiliVideoBlacklistService.reload();
    } catch (_) {}
    try {
      BiliQualityPrefs.notifyChanged();
    } catch (_) {}
    try {
      BiliHistoryProgressService.instance.onToggleChanged(
        Pref.showHistoryProgress,
      );
    } catch (_) {}
    try {
      BiliFeedRequestScheduler.instance.cancelAll();
    } catch (_) {}
    try {
      for (final ch in BiliFeedStorage.getChannels()) {
        if (BiliFeedStorage.isLastFeedCacheStale(
          channelId: ch.id,
          expectedConfigFingerprint: ch.configFingerprint,
        )) {
          unawaited(BiliFeedStorage.clearLastFeedItems(channelId: ch.id));
          unawaited(BiliFeedStorage.resetRulePages(channelId: ch.id));
        }
        final tag = 'curated_${ch.id}';
        if (Get.isRegistered<BiliFeedController>(tag: tag)) {
          final ctr = Get.find<BiliFeedController>(tag: tag);
          ctr.onlyCuratedQuality.value = ch.curatedOnlyEnabled;
          ctr.minDurationMinutes.value = ch.resolvedMinDurationMinutes;
          ctr.markNeedReload();
        }
      }
    } catch (_) {}
    try {
      if (Get.isRegistered<HomeController>()) {
        Get.find<HomeController>().reloadTabs();
      }
    } catch (_) {}
  }
}
