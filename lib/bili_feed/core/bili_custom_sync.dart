import 'package:PiliPlus/bili_feed/core/bili_history_progress_service.dart';
import 'package:PiliPlus/bili_feed/core/bili_video_blacklist_service.dart';
import 'package:PiliPlus/bili_feed/page/bili_quality_setting_view.dart';
import 'package:PiliPlus/utils/storage_pref.dart';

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
  }
}
