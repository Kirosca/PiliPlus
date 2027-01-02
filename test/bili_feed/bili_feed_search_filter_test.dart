import 'dart:io';

import 'package:PiliPlus/bili_feed/model/bili_feed_channel.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_rule.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_video_item.dart';
import 'package:PiliPlus/bili_feed/page/bili_feed_controller.dart';
import 'package:PiliPlus/bili_feed/page/bili_feed_view.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/models/common/search/search_type.dart';
import 'package:PiliPlus/models/common/search/video_search_type.dart';
import 'package:PiliPlus/models/search/result.dart';
import 'package:PiliPlus/pages/search_panel/video/controller.dart';
import 'package:PiliPlus/pages/search_panel/video/widgets/video_search_filter_sheet.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  group('VideoSearchFilterHelper.computePubTimeRange', () {
    test('all 返回空区间', () {
      final range = VideoSearchFilterHelper.computePubTimeRange(
        pubTimeType: VideoPubTimeType.all,
        now: DateTime(2026, 5, 10, 14, 30),
      );
      expect(range.pubBegin, isNull);
      expect(range.pubEnd, isNull);
    });

    test('day / week / halfYear 按当前日期精确对齐 00:00:00 ~ 23:59:59', () {
      final now = DateTime(2026, 5, 10, 14, 30);
      final expectedEnd =
          DateTime(2026, 5, 10, 23, 59, 59).millisecondsSinceEpoch ~/ 1000;

      final dayRange = VideoSearchFilterHelper.computePubTimeRange(
        pubTimeType: VideoPubTimeType.day,
        now: now,
      );
      expect(
        dayRange.pubBegin,
        DateTime(2026, 5, 10, 0, 0, 0).millisecondsSinceEpoch ~/ 1000,
      );
      expect(dayRange.pubEnd, expectedEnd);

      final weekRange = VideoSearchFilterHelper.computePubTimeRange(
        pubTimeType: VideoPubTimeType.week,
        now: now,
      );
      expect(
        weekRange.pubBegin,
        DateTime(2026, 5, 4, 0, 0, 0).millisecondsSinceEpoch ~/ 1000,
      );
      expect(weekRange.pubEnd, expectedEnd);

      final halfYearRange = VideoSearchFilterHelper.computePubTimeRange(
        pubTimeType: VideoPubTimeType.halfYear,
        now: now,
      );
      expect(
        halfYearRange.pubBegin,
        DateTime(2026, 5, 10 - 179, 0, 0, 0).millisecondsSinceEpoch ~/ 1000,
      );
      expect(halfYearRange.pubEnd, expectedEnd);
    });

    test('预设相对时间支持跨天动态计算', () {
      final day1 = VideoSearchFilterHelper.computePubTimeRange(
        pubTimeType: VideoPubTimeType.week,
        now: DateTime(2026, 5, 10, 8, 0),
      );
      final day2 = VideoSearchFilterHelper.computePubTimeRange(
        pubTimeType: VideoPubTimeType.week,
        now: DateTime(2026, 5, 12, 8, 0),
      );
      expect(day2.pubBegin! - day1.pubBegin!, 2 * 86400);
      expect(day2.pubEnd! - day1.pubEnd!, 2 * 86400);
    });

    test('自定义日期：完整起止、单边开放、倒挂自动修正及空值', () {
      final both = VideoSearchFilterHelper.computePubTimeRange(
        pubTimeType: null,
        customBegin: DateTime(2026, 1, 1, 15, 20),
        customEnd: DateTime(2026, 2, 1, 9, 10),
      );
      expect(
        both.pubBegin,
        DateTime(2026, 1, 1, 0, 0, 0).millisecondsSinceEpoch ~/ 1000,
      );
      expect(
        both.pubEnd,
        DateTime(2026, 2, 1, 23, 59, 59).millisecondsSinceEpoch ~/ 1000,
      );

      final onlyBegin = VideoSearchFilterHelper.computePubTimeRange(
        pubTimeType: null,
        customBegin: DateTime(2026, 3, 15),
      );
      expect(
        onlyBegin.pubBegin,
        DateTime(2026, 3, 15, 0, 0, 0).millisecondsSinceEpoch ~/ 1000,
      );
      expect(onlyBegin.pubEnd, isNull);

      final onlyEnd = VideoSearchFilterHelper.computePubTimeRange(
        pubTimeType: null,
        customEnd: DateTime(2026, 3, 20),
      );
      expect(onlyEnd.pubBegin, isNull);
      expect(
        onlyEnd.pubEnd,
        DateTime(2026, 3, 20, 23, 59, 59).millisecondsSinceEpoch ~/ 1000,
      );

      // 起止倒挂时自动交换并正确对齐 00:00:00 / 23:59:59
      final swapped = VideoSearchFilterHelper.computePubTimeRange(
        pubTimeType: null,
        customBegin: DateTime(2026, 4, 10),
        customEnd: DateTime(2026, 4, 1),
      );
      expect(
        swapped.pubBegin,
        DateTime(2026, 4, 1, 0, 0, 0).millisecondsSinceEpoch ~/ 1000,
      );
      expect(
        swapped.pubEnd,
        DateTime(2026, 4, 10, 23, 59, 59).millisecondsSinceEpoch ~/ 1000,
      );

      final none = VideoSearchFilterHelper.computePubTimeRange(
        pubTimeType: null,
      );
      expect(none.pubBegin, isNull);
      expect(none.pubEnd, isNull);
    });
  });

  group('VideoSearchFilterHelper.matchesDurationFilter', () {
    test('all 或 null 始终放行（含直播间）', () {
      expect(
        VideoSearchFilterHelper.matchesDurationFilter(
          durationSeconds: 0,
          isLive: true,
          durationType: VideoDurationType.all,
        ),
        isTrue,
      );
      expect(
        VideoSearchFilterHelper.matchesDurationFilter(
          durationSeconds: -1,
          isLive: true,
          durationType: null,
        ),
        isTrue,
      );
    });

    test('指定时长档位时排除直播间，并精确校验各边界值', () {
      expect(
        VideoSearchFilterHelper.matchesDurationFilter(
          durationSeconds: 300,
          isLive: true,
          durationType: VideoDurationType.tenMins,
        ),
        isFalse,
      );

      // 0-10 分钟: [0, 600]
      expect(
        VideoSearchFilterHelper.matchesDurationFilter(
          durationSeconds: -1,
          isLive: false,
          durationType: VideoDurationType.tenMins,
        ),
        isFalse,
      );
      expect(
        VideoSearchFilterHelper.matchesDurationFilter(
          durationSeconds: 0,
          isLive: false,
          durationType: VideoDurationType.tenMins,
        ),
        isTrue,
      );
      expect(
        VideoSearchFilterHelper.matchesDurationFilter(
          durationSeconds: 600,
          isLive: false,
          durationType: VideoDurationType.tenMins,
        ),
        isTrue,
      );
      expect(
        VideoSearchFilterHelper.matchesDurationFilter(
          durationSeconds: 601,
          isLive: false,
          durationType: VideoDurationType.tenMins,
        ),
        isFalse,
      );

      // 10-30 分钟: [600, 1800]
      expect(
        VideoSearchFilterHelper.matchesDurationFilter(
          durationSeconds: 599,
          isLive: false,
          durationType: VideoDurationType.halfHour,
        ),
        isFalse,
      );
      expect(
        VideoSearchFilterHelper.matchesDurationFilter(
          durationSeconds: 600,
          isLive: false,
          durationType: VideoDurationType.halfHour,
        ),
        isTrue,
      );
      expect(
        VideoSearchFilterHelper.matchesDurationFilter(
          durationSeconds: 1800,
          isLive: false,
          durationType: VideoDurationType.halfHour,
        ),
        isTrue,
      );
      expect(
        VideoSearchFilterHelper.matchesDurationFilter(
          durationSeconds: 1801,
          isLive: false,
          durationType: VideoDurationType.halfHour,
        ),
        isFalse,
      );

      // 30-60 分钟: [1800, 3600]
      expect(
        VideoSearchFilterHelper.matchesDurationFilter(
          durationSeconds: 1799,
          isLive: false,
          durationType: VideoDurationType.hour,
        ),
        isFalse,
      );
      expect(
        VideoSearchFilterHelper.matchesDurationFilter(
          durationSeconds: 1800,
          isLive: false,
          durationType: VideoDurationType.hour,
        ),
        isTrue,
      );
      expect(
        VideoSearchFilterHelper.matchesDurationFilter(
          durationSeconds: 3600,
          isLive: false,
          durationType: VideoDurationType.hour,
        ),
        isTrue,
      );
      expect(
        VideoSearchFilterHelper.matchesDurationFilter(
          durationSeconds: 3601,
          isLive: false,
          durationType: VideoDurationType.hour,
        ),
        isFalse,
      );

      // 60 分钟+: >= 3600
      expect(
        VideoSearchFilterHelper.matchesDurationFilter(
          durationSeconds: 3599,
          isLive: false,
          durationType: VideoDurationType.hourPlus,
        ),
        isFalse,
      );
      expect(
        VideoSearchFilterHelper.matchesDurationFilter(
          durationSeconds: 3600,
          isLive: false,
          durationType: VideoDurationType.hourPlus,
        ),
        isTrue,
      );
      expect(
        VideoSearchFilterHelper.matchesDurationFilter(
          durationSeconds: 7200,
          isLive: false,
          durationType: VideoDurationType.hourPlus,
        ),
        isTrue,
      );
    });
  });

  group('VideoSearchFilterHelper.matchesPubTimeFilter', () {
    test('无起止限制或缺失/无效 pubdate 时放行', () {
      expect(
        VideoSearchFilterHelper.matchesPubTimeFilter(pubdate: 1700000000),
        isTrue,
      );
      expect(
        VideoSearchFilterHelper.matchesPubTimeFilter(
          pubdate: null,
          pubBegin: 1700000000,
          pubEnd: 1700086400,
        ),
        isTrue,
      );
      expect(
        VideoSearchFilterHelper.matchesPubTimeFilter(
          pubdate: 0,
          pubBegin: 1700000000,
          pubEnd: 1700086400,
        ),
        isTrue,
      );
      expect(
        VideoSearchFilterHelper.matchesPubTimeFilter(
          pubdate: -10,
          pubBegin: 1700000000,
        ),
        isTrue,
      );
    });

    test('有效 pubdate 按闭区间精确校验', () {
      expect(
        VideoSearchFilterHelper.matchesPubTimeFilter(
          pubdate: 1000,
          pubBegin: 1000,
          pubEnd: 2000,
        ),
        isTrue,
      );
      expect(
        VideoSearchFilterHelper.matchesPubTimeFilter(
          pubdate: 2000,
          pubBegin: 1000,
          pubEnd: 2000,
        ),
        isTrue,
      );
      expect(
        VideoSearchFilterHelper.matchesPubTimeFilter(
          pubdate: 999,
          pubBegin: 1000,
          pubEnd: 2000,
        ),
        isFalse,
      );
      expect(
        VideoSearchFilterHelper.matchesPubTimeFilter(
          pubdate: 2001,
          pubBegin: 1000,
          pubEnd: 2000,
        ),
        isFalse,
      );
      expect(
        VideoSearchFilterHelper.matchesPubTimeFilter(
          pubdate: 1500,
          pubBegin: 1000,
        ),
        isTrue,
      );
      expect(
        VideoSearchFilterHelper.matchesPubTimeFilter(
          pubdate: 1500,
          pubEnd: 1400,
        ),
        isFalse,
      );
    });
  });

  group('VideoSearchFilterHelper 去算法推荐全时段补齐', () {
    final fixedNow = DateTime.utc(2026, 12, 28, 12, 0, 0);
    final fixedNowSec = fixedNow.millisecondsSinceEpoch ~/ 1000;

    test('双边为空（全部时间）时自动补齐 2009-06-26 00:00:00(UTC+8) 至当前时间戳', () {
      expect(
        VideoSearchFilterHelper.bilibiliLaunchPubBeginSec,
        DateTime.utc(2009, 6, 25, 16, 0, 0).millisecondsSinceEpoch ~/ 1000,
      );
      final range = VideoSearchFilterHelper.applyNoAlgoRcmdPubTimeFallback(
        pubBegin: null,
        pubEnd: null,
        now: fixedNow,
      );
      expect(range.pubBegin, VideoSearchFilterHelper.bilibiliLaunchPubBeginSec);
      expect(range.pubEnd, fixedNowSec);
    });

    test('单边自定义起始日期时补齐截止为当前时间戳', () {
      const customBegin = 1735660800; // 2025-01-01 00:00:00 UTC+8
      final range = VideoSearchFilterHelper.applyNoAlgoRcmdPubTimeFallback(
        pubBegin: customBegin,
        pubEnd: null,
        now: fixedNow,
      );
      expect(range.pubBegin, customBegin);
      expect(range.pubEnd, fixedNowSec);
    });

    test('单边自定义截止日期时补齐起始为 2009-06-26', () {
      const customEnd = 1735660799;
      final range = VideoSearchFilterHelper.applyNoAlgoRcmdPubTimeFallback(
        pubBegin: null,
        pubEnd: customEnd,
        now: fixedNow,
      );
      expect(range.pubBegin, VideoSearchFilterHelper.bilibiliLaunchPubBeginSec);
      expect(range.pubEnd, customEnd);
    });

    test('双边已有值时原样保留不篡改', () {
      const begin = 1700000000;
      const end = 1710000000;
      final range = VideoSearchFilterHelper.applyNoAlgoRcmdPubTimeFallback(
        pubBegin: begin,
        pubEnd: end,
        now: fixedNow,
      );
      expect(range.pubBegin, begin);
      expect(range.pubEnd, end);
    });

    test('极端边界（未来起始日 / 早于建站日截止日）保证 pubBegin <= pubEnd', () {
      final futureBegin = fixedNowSec + 86400 * 30;
      final futureRange =
          VideoSearchFilterHelper.applyNoAlgoRcmdPubTimeFallback(
            pubBegin: futureBegin,
            pubEnd: null,
            now: fixedNow,
          );
      expect(futureRange.pubBegin, futureBegin);
      expect(futureRange.pubEnd, futureBegin);

      const earlyEnd = 1200000000;
      final earlyRange = VideoSearchFilterHelper.applyNoAlgoRcmdPubTimeFallback(
        pubBegin: null,
        pubEnd: earlyEnd,
        now: fixedNow,
      );
      expect(earlyRange.pubBegin, earlyEnd);
      expect(earlyRange.pubEnd, earlyEnd);
    });
  });

  group('VideoSearchFilterHelper 标签与摘要', () {
    test('全默认项返回空标签列表与默认摘要', () {
      expect(
        VideoSearchFilterHelper.buildActiveFilterTags(
          pubTimeType: VideoPubTimeType.all,
          durationType: VideoDurationType.all,
          zoneType: VideoZoneType.all,
        ),
        isEmpty,
      );
      expect(
        VideoSearchFilterHelper.buildFilterSummary(
          pubTimeType: VideoPubTimeType.all,
          durationType: VideoDurationType.all,
          zoneType: VideoZoneType.all,
        ),
        '不限 · 全部时长 · 全部',
      );
    });

    test('预设与自定义日期组合生成正确标签与摘要', () {
      expect(
        VideoSearchFilterHelper.buildActiveFilterTags(
          pubTimeType: VideoPubTimeType.week,
          durationType: VideoDurationType.halfHour,
          zoneType: VideoZoneType.tech,
        ),
        ['最近一周', '10-30分钟', '科技'],
      );
      expect(
        VideoSearchFilterHelper.buildFilterSummary(
          pubTimeType: VideoPubTimeType.week,
          durationType: VideoDurationType.halfHour,
          zoneType: VideoZoneType.tech,
        ),
        '最近一周 · 10-30分钟 · 科技',
      );

      expect(
        VideoSearchFilterHelper.buildActiveFilterTags(
          pubTimeType: null,
          customBegin: DateTime(2026, 1, 1),
          customEnd: DateTime(2026, 2, 1),
          durationType: VideoDurationType.all,
          zoneType: VideoZoneType.knowledge,
        ),
        ['2026-01-01~2026-02-01', '知识'],
      );

      expect(
        VideoSearchFilterHelper.buildActiveFilterTags(
          pubTimeType: null,
          customBegin: DateTime(2026, 1, 1),
        ),
        ['2026-01-01起'],
      );

      expect(
        VideoSearchFilterHelper.buildActiveFilterTags(
          pubTimeType: null,
          customEnd: DateTime(2026, 2, 1),
        ),
        ['至2026-02-01'],
      );
    });
  });

  group('BiliFeedChannel 筛选字段序列化与兼容性', () {
    test('旧版 JSON 缺省筛选字段时全部回退默认值', () {
      final ch = BiliFeedChannel.fromJson({
        'id': 'legacy',
        'name': '科技',
        'enabled': true,
        'order': 0,
      });
      expect(ch.resolvedPubTimeType, VideoPubTimeType.all);
      expect(ch.hasCustomPubTime, isFalse);
      expect(ch.customPubBeginDate, isNull);
      expect(ch.customPubEndDate, isNull);
      expect(ch.resolvedDurationType, VideoDurationType.all);
      expect(ch.resolvedZoneType, VideoZoneType.all);
      expect(ch.hasActiveSearchFilter, isFalse);
      expect(ch.activeFilterTags, isEmpty);
      expect(ch.searchFilterSummary, '不限 · 全部时长 · 全部');
    });

    test('预设筛选字段 JSON 往返序列化', () {
      final ch = BiliFeedChannel(
        id: 'ch_preset',
        name: '数码',
        pubTimeTypeName: VideoPubTimeType.week.name,
        durationTypeName: VideoDurationType.hour.name,
        zoneTypeName: VideoZoneType.tech.name,
      );
      final restored = BiliFeedChannel.fromJson(ch.toJson());
      expect(restored.resolvedPubTimeType, VideoPubTimeType.week);
      expect(restored.hasCustomPubTime, isFalse);
      expect(restored.resolvedDurationType, VideoDurationType.hour);
      expect(restored.resolvedZoneType, VideoZoneType.tech);
      expect(restored.hasActiveSearchFilter, isTrue);
      expect(restored.activeFilterTags, ['最近一周', '30-60分钟', '科技']);
      expect(restored.searchFilterFingerprint, ch.searchFilterFingerprint);
    });

    test('自定义起止日期 JSON 往返序列化', () {
      final beginMs = DateTime(2026, 1, 1).millisecondsSinceEpoch;
      final endMs = DateTime(2026, 2, 1).millisecondsSinceEpoch;
      final ch = BiliFeedChannel(
        id: 'ch_custom',
        name: '纪录',
        customPubBeginMs: beginMs,
        customPubEndMs: endMs,
        durationTypeName: VideoDurationType.hourPlus.name,
        zoneTypeName: VideoZoneType.documentary.name,
      );
      final restored = BiliFeedChannel.fromJson(ch.toJson());
      expect(restored.resolvedPubTimeType, isNull);
      expect(restored.hasCustomPubTime, isTrue);
      expect(restored.customPubBeginDate, DateTime(2026, 1, 1));
      expect(restored.customPubEndDate, DateTime(2026, 2, 1));
      expect(restored.resolvedDurationType, VideoDurationType.hourPlus);
      expect(restored.resolvedZoneType, VideoZoneType.documentary);
      expect(
        restored.activeFilterTags,
        ['2026-01-01~2026-02-01', '60分钟+', '记录'],
      );
    });

    test('非法枚举名兜底回退默认且不抛异常', () {
      final ch = BiliFeedChannel.fromJson({
        'id': 'ch_invalid',
        'name': '异常',
        'pubTimeTypeName': 'non_existent_time',
        'customPubBeginMs': DateTime(2026, 1, 1).millisecondsSinceEpoch,
        'durationTypeName': 'bad_duration',
        'zoneTypeName': 'unknown_zone',
      });
      expect(ch.resolvedPubTimeType, VideoPubTimeType.all);
      expect(ch.hasCustomPubTime, isFalse);
      expect(ch.customPubBeginDate, isNull);
      expect(ch.resolvedDurationType, VideoDurationType.all);
      expect(ch.resolvedZoneType, VideoZoneType.all);
      expect(ch.hasActiveSearchFilter, isFalse);

      final customNoDates = BiliFeedChannel.fromJson({
        'id': 'ch_custom_empty',
        'name': '空日期',
        'pubTimeTypeName': 'custom',
      });
      expect(customNoDates.resolvedPubTimeType, VideoPubTimeType.all);
      expect(customNoDates.hasCustomPubTime, isFalse);
    });

    test('copyWith 支持保留、修改与 clearSearchFilter 清空', () {
      final ch = BiliFeedChannel(
        id: 'ch_copy',
        name: '测试',
        pubTimeTypeName: VideoPubTimeType.day.name,
        durationTypeName: VideoDurationType.tenMins.name,
        zoneTypeName: VideoZoneType.game.name,
      );
      final renamed = ch.copyWith(name: '游戏');
      expect(renamed.name, '游戏');
      expect(renamed.resolvedPubTimeType, VideoPubTimeType.day);
      expect(renamed.resolvedZoneType, VideoZoneType.game);

      final cleared = ch.copyWith(clearSearchFilter: true);
      expect(cleared.hasActiveSearchFilter, isFalse);
      expect(cleared.pubTimeTypeName, isNull);
      expect(cleared.durationTypeName, isNull);
      expect(cleared.zoneTypeName, isNull);
      expect(cleared.searchFilterFingerprint, isNot(ch.searchFilterFingerprint));
    });

    test('applySearchFilter 对倒挂自定义起止日期自动规范化，且单边截止日期回显不被占位起始篡改', () {
      final chInverted = BiliFeedChannel(id: 'ch_inv', name: '倒挂')
        ..applySearchFilter(
          VideoSearchFilterSelection(
            pubTimeType: null,
            customBegin: DateTime(2026, 4, 20, 18, 0),
            customEnd: DateTime(2026, 4, 1, 9, 0),
          ),
        );
      final chOrdered = BiliFeedChannel(id: 'ch_ord', name: '正序')
        ..applySearchFilter(
          VideoSearchFilterSelection(
            pubTimeType: null,
            customBegin: DateTime(2026, 4, 1),
            customEnd: DateTime(2026, 4, 20),
          ),
        );
      expect(chInverted.customPubBeginDate, DateTime(2026, 4, 1));
      expect(chInverted.customPubEndDate, DateTime(2026, 4, 20));
      expect(
        chInverted.searchFilterFingerprint,
        chOrdered.searchFilterFingerprint,
      );
      expect(chInverted.searchFilterToJson(), chOrdered.searchFilterToJson());

      // 单边截止日期早于默认本月 1 日占位时，草稿初始化只能对齐未启用端，不能覆盖已启用截止日期
      final draftEndOnly = VideoSearchFilterHelper.initCustomDateDraft(
        customPubBeginDate: false,
        customPubEndDate: true,
        customBegin: null,
        customEnd: DateTime(2025, 6, 1),
        defaultBegin: DateTime(2026, 5, 1),
        defaultEnd: DateTime(2026, 5, 20),
      );
      expect(draftEndOnly.pubEndDate, DateTime(2025, 6, 1));
      expect(draftEndOnly.pubBeginDate, DateTime(2025, 6, 1));

      // 单边起始日期晚于默认占位截止日时，草稿初始化只能对齐未启用端，不能覆盖已启用起始日期
      final draftBeginOnly = VideoSearchFilterHelper.initCustomDateDraft(
        customPubBeginDate: true,
        customPubEndDate: false,
        customBegin: DateTime(2026, 6, 15),
        customEnd: null,
        defaultBegin: DateTime(2026, 5, 1),
        defaultEnd: DateTime(2026, 5, 20),
      );
      expect(draftBeginOnly.pubBeginDate, DateTime(2026, 6, 15));
      expect(draftBeginOnly.pubEndDate, DateTime(2026, 6, 15));
    });
  });

  group('BiliFeedStorage 频道筛选持久化与单频道导入导出', () {
    late Directory tempDir;

    setUpAll(() async {
      tempDir = await Directory.systemTemp.createTemp('piliplus-feed-filter-');
      Hive.init(tempDir.path);
      GStorage.regAdapter();
      GStorage.setting = await Hive.openBox('setting');
      GStorage.localCache = await Hive.openBox('localCache');
    });

    setUp(() async {
      await GStorage.setting.clear();
      await GStorage.localCache.clear();
    });

    tearDownAll(() async {
      try {
        await Hive.close().timeout(const Duration(seconds: 2));
      } catch (_) {}
      try {
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      } catch (_) {}
    });

    test('updateChannelSearchFilter 与 resetChannelSearchFilter 正常持久化', () async {
      final channels = BiliFeedStorage.getChannels();
      final channelId = channels.first.id;

      final updated = await BiliFeedStorage.updateChannelSearchFilter(
        channelId,
        const VideoSearchFilterSelection(
          pubTimeType: VideoPubTimeType.week,
          durationType: VideoDurationType.halfHour,
          zoneType: VideoZoneType.tech,
        ),
      );
      expect(updated, isNotNull);
      expect(updated!.activeFilterTags, ['最近一周', '10-30分钟', '科技']);

      final reloaded = BiliFeedStorage.getChannel(channelId);
      expect(reloaded!.resolvedPubTimeType, VideoPubTimeType.week);
      expect(reloaded.resolvedDurationType, VideoDurationType.halfHour);
      expect(reloaded.resolvedZoneType, VideoZoneType.tech);

      await BiliFeedStorage.resetChannelSearchFilter(channelId);
      final afterReset = BiliFeedStorage.getChannel(channelId);
      expect(afterReset!.hasActiveSearchFilter, isFalse);
    });

    test('单频道导出/导入支持 {rules, filter} 并兼容历史纯数组格式', () async {
      final channelId = BiliFeedStorage.getChannels().first.id;
      await BiliFeedStorage.saveRules(
        [BiliFeedRule(id: 'r1', keyword: 'Flutter', order: 0)],
        channelId: channelId,
      );
      await BiliFeedStorage.updateChannelSearchFilter(
        channelId,
        VideoSearchFilterSelection(
          pubTimeType: null,
          customBegin: DateTime(2026, 1, 1),
          customEnd: DateTime(2026, 3, 1),
          durationType: VideoDurationType.hour,
          zoneType: VideoZoneType.knowledge,
        ),
      );

      final exported = BiliFeedStorage.exportSingleChannelData(
        channelId: channelId,
      );
      expect(exported['rules'], isA<List>());
      expect(exported['filter'], isA<Map>());

      // 清空后导入新格式：规则与筛选一并恢复
      await BiliFeedStorage.resetChannelSearchFilter(channelId);
      final imported = await BiliFeedStorage.importSingleChannelData(
        exported,
        channelId: channelId,
      );
      expect(imported.rules.single.keyword, 'Flutter');
      expect(imported.filter, isNotNull);
      final chAfterNewImport = BiliFeedStorage.getChannel(channelId)!;
      expect(chAfterNewImport.hasCustomPubTime, isTrue);
      expect(chAfterNewImport.customPubBeginDate, DateTime(2026, 1, 1));
      expect(chAfterNewImport.customPubEndDate, DateTime(2026, 3, 1));
      expect(chAfterNewImport.resolvedDurationType, VideoDurationType.hour);
      expect(chAfterNewImport.resolvedZoneType, VideoZoneType.knowledge);

      // 导入历史纯数组格式：更新规则，且不误清现有频道筛选
      final legacyImported = await BiliFeedStorage.importSingleChannelData(
        [
          {'id': 'legacy_1', 'keyword': '@影视飓风', 'enabled': true, 'order': 0},
        ],
        channelId: channelId,
      );
      expect(legacyImported.rules.single.keyword, '@影视飓风');
      expect(legacyImported.filter, isNull);
      final chAfterLegacy = BiliFeedStorage.getChannel(channelId)!;
      expect(chAfterLegacy.resolvedZoneType, VideoZoneType.knowledge);
      expect(chAfterLegacy.resolvedDurationType, VideoDurationType.hour);
    });

    test('默认策略：搜索页默认关闭筛选语法，同时开启视频品质与去算法推荐；选推频道独立默认开启筛选语法', () {
      expect(Pref.searchFilterSyntax, isFalse);
      expect(Pref.searchRemoveAlgoRcmd, isTrue);
      expect(Pref.qualityBadgeEnabled, isTrue);
      expect(Pref.qualityBadgeSearch, isTrue);
      expect(Pref.qualityBadgeCurated, isTrue);

      final defaultChannel = BiliFeedChannel(id: 'ch_def', name: '选推');
      expect(defaultChannel.filterSyntaxEnabled, isTrue);
    });

    test('虚化显示模式：未命中标题、-排除、#标签、@UP主的视频均保留候选并标为虚化', () {
      SearchVideoItemModel makeVideo({
        required String bvid,
        required String title,
        String author = '普通UP',
        String tag = '科技',
      }) => SearchVideoItemModel.fromJson({
        'bvid': bvid,
        'title': title,
        'author': author,
        'mid': 1001,
        'tag': tag,
        'duration': '05:00',
        'play': 1000,
      });

      final items = [
        makeVideo(
          bvid: 'BV1hit',
          title: 'Gemini 实战教程',
          author: '张三',
          tag: 'AI,教程',
        ),
        makeVideo(
          bvid: 'BV1fuzzy',
          title: '大模型对比评测',
          author: '张三',
          tag: 'AI,教程',
        ),
        makeVideo(
          bvid: 'BV1excluded',
          title: 'Gemini 广告推广',
          author: '张三',
          tag: 'AI,教程',
        ),
        makeVideo(
          bvid: 'BV1wrongTag',
          title: 'Gemini 实战教程',
          author: '张三',
          tag: '游戏',
        ),
        makeVideo(
          bvid: 'BV1wrongUp',
          title: 'Gemini 实战教程',
          author: '李四',
          tag: 'AI,教程',
        ),
      ];

      final res = SearchVideoController.partitionDimmedResults(
        items,
        keyword: 'Gemini -广告 #教程 @张三',
        seenVideoIds: <String>{},
      );

      expect(res.candidates.map((e) => e.bvid).toList(), [
        'BV1hit',
        'BV1fuzzy',
        'BV1excluded',
        'BV1wrongTag',
        'BV1wrongUp',
      ]);
      expect(res.dimmedKeys, {
        'BV1fuzzy',
        'BV1excluded',
        'BV1wrongTag',
        'BV1wrongUp',
      });
    });

    test('本地即时重算：切换虚化开关与移除条目均 0 网络请求生效且不复活已移除项', () {
      SearchVideoItemModel makeVideo({
        required String bvid,
        required String title,
      }) => SearchVideoItemModel.fromJson({
        'bvid': bvid,
        'title': title,
        'author': '测试UP',
        'mid': 1001,
        'tag': 'AI',
        'duration': '05:00',
        'play': 1000,
      });

      final hit = makeVideo(bvid: 'BV1hitA', title: 'Gemini 教程');
      final fuzzy = makeVideo(bvid: 'BV1fuzzyA', title: '无关视频推荐');
      final ctr = SearchVideoController(
        keyword: 'Gemini',
        searchType: SearchType.video,
        tag: 'test_local_reapply',
      );
      ctr.titleMatchOnly.value = true;
      ctr.dimmedMode.value = false;
      ctr.debugSeedRawItems([hit, fuzzy]);

      // 关闭虚化：仅保留命中项
      expect(ctr.reapplyLocalFilter(autoLoadMoreIfEmpty: false), isTrue);
      expect(
        ctr.loadingState.value.data?.map((e) => e.bvid).toList(),
        ['BV1hitA'],
      );
      expect(ctr.isVideoDimmed(fuzzy), isFalse);

      // 打开虚化：0 网络请求立即恢复候选并标为虚化
      ctr.dimmedMode.value = true;
      expect(ctr.reapplyLocalFilter(autoLoadMoreIfEmpty: false), isTrue);
      expect(
        ctr.loadingState.value.data?.map((e) => e.bvid).toList(),
        ['BV1hitA', 'BV1fuzzyA'],
      );
      expect(ctr.isVideoDimmed(hit), isFalse);
      expect(ctr.isVideoDimmed(fuzzy), isTrue);

      // 手动移除虚化项后，再次开关虚化不会复活该条目
      ctr.removeVideoItem(fuzzy);
      expect(
        ctr.loadingState.value.data?.map((e) => e.bvid).toList(),
        ['BV1hitA'],
      );
      ctr.dimmedMode.value = false;
      ctr.reapplyLocalFilter(autoLoadMoreIfEmpty: false);
      ctr.dimmedMode.value = true;
      ctr.reapplyLocalFilter(autoLoadMoreIfEmpty: false);
      expect(
        ctr.loadingState.value.data?.map((e) => e.bvid).toList(),
        ['BV1hitA'],
      );

      ctr.onClose();
    });

    test('选推本地最低时长固定 0~60 刻度、各档位区间锁定、合并文案与持久化导入导出往返一致', () async {
      // 1. 固定 0~60 总刻度表：16 档（15 格）
      expect(
        VideoSearchFilterHelper.customMinDurationStops,
        [0, 2, 3, 5, 8, 10, 15, 20, 25, 30, 35, 40, 45, 50, 55, 60],
      );
      expect(VideoSearchFilterHelper.normalizeMinDurationMinutes(null), isNull);
      expect(VideoSearchFilterHelper.normalizeMinDurationMinutes(0), isNull);
      expect(VideoSearchFilterHelper.normalizeMinDurationMinutes(-5), isNull);
      expect(VideoSearchFilterHelper.normalizeMinDurationMinutes(2), 2);
      expect(VideoSearchFilterHelper.normalizeMinDurationMinutes(3), 3);
      expect(VideoSearchFilterHelper.normalizeMinDurationMinutes(90), 60);
      expect(VideoSearchFilterHelper.minDurationStopIndex(null), 0);
      expect(VideoSearchFilterHelper.minDurationStopIndex(2), 1);
      expect(VideoSearchFilterHelper.minDurationStopIndex(3), 2);
      expect(VideoSearchFilterHelper.minDurationStopIndex(8), 4);
      expect(VideoSearchFilterHelper.minDurationStopIndex(10), 5);
      expect(VideoSearchFilterHelper.minDurationStopIndex(30), 9);
      expect(VideoSearchFilterHelper.minDurationStopIndex(60), 15);

      // 各原生档位允许拖动的区间边界
      expect(
        VideoSearchFilterHelper.minDurationStopBounds(
          durationType: VideoDurationType.all,
        ),
        (minIndex: 0, maxIndex: 7),
      );
      expect(
        VideoSearchFilterHelper.minDurationStopBounds(
          durationType: VideoDurationType.tenMins,
        ),
        (minIndex: 0, maxIndex: 4),
      );
      expect(
        VideoSearchFilterHelper.minDurationStopBounds(
          durationType: VideoDurationType.halfHour,
        ),
        (minIndex: 5, maxIndex: 8),
      );
      expect(
        VideoSearchFilterHelper.minDurationStopBounds(
          durationType: VideoDurationType.hour,
        ),
        (minIndex: 9, maxIndex: 14),
      );
      expect(
        VideoSearchFilterHelper.minDurationStopBounds(
          durationType: VideoDurationType.hourPlus,
        ),
        (minIndex: 15, maxIndex: 15),
      );
      expect(
        VideoSearchFilterHelper.minDurationStopBounds(
          durationType: VideoDurationType.all,
          upSpaceFreeRange: true,
        ),
        (minIndex: 0, maxIndex: 15),
      );

      // 2. matchesDurationFilter：支持原生档位叠加本地最低时长
      expect(
        VideoSearchFilterHelper.matchesDurationFilter(
          durationSeconds: 179,
          isLive: false,
          minDurationMinutes: 3,
        ),
        isFalse,
      );
      expect(
        VideoSearchFilterHelper.matchesDurationFilter(
          durationSeconds: 180,
          isLive: false,
          minDurationMinutes: 3,
        ),
        isTrue,
      );
      expect(
        VideoSearchFilterHelper.matchesDurationFilter(
          durationSeconds: 1199,
          isLive: false,
          durationType: VideoDurationType.halfHour,
          minDurationMinutes: 20,
        ),
        isFalse,
      );
      expect(
        VideoSearchFilterHelper.matchesDurationFilter(
          durationSeconds: 1500,
          isLive: false,
          durationType: VideoDurationType.halfHour,
          minDurationMinutes: 20,
        ),
        isTrue,
      );
      expect(
        VideoSearchFilterHelper.matchesDurationFilter(
          durationSeconds: 2000,
          isLive: false,
          durationType: VideoDurationType.halfHour,
          minDurationMinutes: 20,
        ),
        isFalse,
      );
      expect(
        VideoSearchFilterHelper.matchesDurationFilter(
          durationSeconds: 9999,
          isLive: true,
          minDurationMinutes: 3,
        ),
        isFalse,
      );

      // 3. 合并展示真实区间文案
      expect(
        VideoSearchFilterHelper.formatDurationTag(
          durationType: VideoDurationType.all,
          minDurationMinutes: 5,
        ),
        '≥5分钟',
      );
      expect(
        VideoSearchFilterHelper.formatDurationTag(
          durationType: VideoDurationType.tenMins,
          minDurationMinutes: 2,
        ),
        '2-10分钟',
      );
      expect(
        VideoSearchFilterHelper.formatDurationTag(
          durationType: VideoDurationType.tenMins,
          minDurationMinutes: 3,
        ),
        '3-10分钟',
      );
      expect(
        VideoSearchFilterHelper.formatDurationTag(
          durationType: VideoDurationType.tenMins,
          minDurationMinutes: 8,
        ),
        '8-10分钟',
      );
      expect(
        VideoSearchFilterHelper.formatDurationTag(
          durationType: VideoDurationType.halfHour,
          minDurationMinutes: 20,
        ),
        '20-30分钟',
      );
      expect(
        VideoSearchFilterHelper.formatDurationTag(
          durationType: VideoDurationType.hour,
          minDurationMinutes: 45,
        ),
        '45-60分钟',
      );
      expect(
        VideoSearchFilterHelper.formatDurationTag(
          durationType: VideoDurationType.hourPlus,
          minDurationMinutes: 60,
        ),
        '60分钟+',
      );
      expect(
        VideoSearchFilterHelper.formatDurationTag(
          durationType: VideoDurationType.all,
          minDurationMinutes: 45,
          upSpaceFreeRange: true,
        ),
        '≥45分钟',
      );

      // 4. BiliFeedChannel 持久化、请求级指纹（同档位调滑块不变，切档位才变）与导出/导入往返
      const chId = 'ch_min_dur_test';
      final ch = BiliFeedChannel(id: chId, name: '健身');
      final fpDefault = ch.searchFilterFingerprint;
      expect(fpDefault, 'all|||all|all');

      // 全部时长内拖动 3~20 分钟：请求级指纹不变（0 网络请求）
      ch.applySearchFilter(
        const VideoSearchFilterSelection(minDurationMinutes: 3),
      );
      expect(ch.resolvedMinDurationMinutes, 3);
      expect(ch.resolvedDurationType, VideoDurationType.all);
      expect(ch.searchFilterFingerprint, fpDefault);

      ch.applySearchFilter(
        const VideoSearchFilterSelection(minDurationMinutes: 20),
      );
      expect(ch.resolvedMinDurationMinutes, 20);
      expect(ch.searchFilterFingerprint, fpDefault);

      // 切到原生 10-30分钟 + 20分钟：请求级指纹切到 halfHour，再在 10-30 内调 15/20/25 指纹不变
      const sel20to30 = VideoSearchFilterSelection(
        durationType: VideoDurationType.halfHour,
        minDurationMinutes: 20,
        zoneType: VideoZoneType.sports,
      );
      ch.applySearchFilter(sel20to30);
      expect(ch.resolvedDurationType, VideoDurationType.halfHour);
      expect(ch.resolvedMinDurationMinutes, 20);
      expect(ch.searchFilterFingerprint, 'all|||halfHour|sports');
      expect(ch.searchFilterSummary, '20-30分钟 · 运动');

      ch.applySearchFilter(
        const VideoSearchFilterSelection(
          durationType: VideoDurationType.halfHour,
          minDurationMinutes: 25,
          zoneType: VideoZoneType.sports,
        ),
      );
      expect(ch.searchFilterFingerprint, 'all|||halfHour|sports');
      expect(ch.searchFilterSummary, '25-30分钟 · 运动');

      // 恢复 20-30分钟 校验持久化与导入导出
      ch.applySearchFilter(sel20to30);
      await BiliFeedStorage.saveChannels([ch]);
      await BiliFeedStorage.saveRules([
        BiliFeedRule(id: 'r1', keyword: '力量训练', order: 0),
      ], channelId: chId);

      final loaded = BiliFeedStorage.getChannel(chId)!;
      expect(loaded.resolvedDurationType, VideoDurationType.halfHour);
      expect(loaded.resolvedMinDurationMinutes, 20);
      expect(loaded.searchFilterSummary, '20-30分钟 · 运动');

      // 单频道导出并追加导入为新频道同时保留 10-30 档位与本地最低 20 分钟
      final exported = BiliFeedStorage.exportSingleChannelData(channelId: chId);
      final importedCh = await BiliFeedStorage.importSingleChannelAsNew(
        exported,
      );
      expect(importedCh.resolvedDurationType, VideoDurationType.halfHour);
      expect(importedCh.resolvedMinDurationMinutes, 20);
      expect(importedCh.resolvedZoneType, VideoZoneType.sports);

      // UP 主频道在 0~60 任意拖动（含 60）请求级指纹始终不变（0 网络请求）
      final upCh = BiliFeedChannel(
        id: 'up_free_dur',
        name: '追更',
        channelTypeName: BiliFeedChannelType.upSpace.name,
      );
      final upFp0 = upCh.searchFilterFingerprint;
      upCh.applySearchFilter(
        const VideoSearchFilterSelection(minDurationMinutes: 60),
      );
      expect(upCh.resolvedDurationType, VideoDurationType.all);
      expect(upCh.resolvedMinDurationMinutes, 60);
      expect(upCh.searchFilterSummary, '≥60分钟');
      expect(upCh.searchFilterFingerprint, upFp0);

      // 重置筛选清空
      ch.resetSearchFilter();
      expect(ch.resolvedDurationType, VideoDurationType.all);
      expect(ch.resolvedMinDurationMinutes, isNull);
      expect(ch.searchFilterFingerprint, fpDefault);
    });

    testWidgets('关键词选推弹窗按档位锁定固定 0~60 刻度尺，UP 主弹窗隐藏 5 档保留 0~60 自由滑块，搜索页不展示滑块', (
      tester,
    ) async {
      // 1. 搜索页默认 VideoSearchFilterSections 不展示本地最低时长滑块
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: VideoSearchFilterSections(
                pubTimeType: VideoPubTimeType.all,
                pubBeginDate: DateTime(2026, 5, 1),
                pubEndDate: DateTime(2026, 5, 10),
                customPubBeginDate: false,
                customPubEndDate: false,
                durationType: VideoDurationType.all,
                zoneType: VideoZoneType.all,
                onPubTimeSelected: (_) {},
                onCustomBeginDateSelected: (_) {},
                onCustomEndDateSelected: (_) {},
                onDurationSelected: (_) {},
                onZoneSelected: (_) {},
              ),
            ),
          ),
        ),
      );
      expect(find.text('最低时长（本地筛选）'), findsNothing);
      expect(find.byType(Slider), findsNothing);

      // 2. 关键词选推弹窗：固定 13 格 0~60 滑块，按档位锁定可拖区间
      VideoSearchFilterSelection? kwResult;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () async {
                  kwResult = await showBiliFeedSearchFilterSheet(
                    context,
                    initialSelection: const VideoSearchFilterSelection(
                      minDurationMinutes: 3,
                    ),
                  );
                },
                child: const Text('打开关键词筛选'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('打开关键词筛选'));
      await tester.pumpAndSettle();

      expect(find.text('最低时长（本地筛选）'), findsOneWidget);
      expect(find.text('≥3分钟'), findsOneWidget);
      final slider0 = tester.widget<Slider>(find.byType(Slider));
      expect(slider0.divisions, 15);
      expect(slider0.value, 2.0);

      // 点 10-30分钟：滑块自动跳到下限 10（index=5）
      await tester.tap(find.text('10-30分钟'));
      await tester.pumpAndSettle();
      expect(tester.widget<Slider>(find.byType(Slider)).value, 5.0);

      // 在 10-30分钟 下点滑块最右端，应被钳制到本档允许上限 25（index=8，显示 25-30分钟）
      final sliderRect = tester.getRect(find.byType(Slider));
      await tester.tapAt(Offset(sliderRect.right - 2, sliderRect.center.dy));
      await tester.pumpAndSettle();
      expect(tester.widget<Slider>(find.byType(Slider)).value, 8.0);
      expect(find.text('25-30分钟'), findsOneWidget);

      // 点 60分钟+：滑块锁死在 60（index=15，onChanged == null）
      await tester.tap(find.text('60分钟+'));
      await tester.pumpAndSettle();
      final lockedSlider = tester.widget<Slider>(find.byType(Slider));
      expect(lockedSlider.value, 15.0);
      expect(lockedSlider.onChanged, isNull);
      expect(find.text('60分钟+（已锁定）'), findsOneWidget);

      // 切回 30-60分钟 并点最右端钳制到 55（index=14，返回 55-60分钟）
      await tester.tap(find.text('30-60分钟'));
      await tester.pumpAndSettle();
      expect(tester.widget<Slider>(find.byType(Slider)).value, 9.0);
      await tester.tapAt(Offset(sliderRect.right - 2, sliderRect.center.dy));
      await tester.pumpAndSettle();
      expect(tester.widget<Slider>(find.byType(Slider)).value, 14.0);
      expect(find.text('55-60分钟'), findsOneWidget);

      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
      expect(kwResult, isNotNull);
      expect(kwResult!.durationType, VideoDurationType.hour);
      expect(kwResult!.normalizedMinDurationMinutes, 55);

      // 3. UP 主选推弹窗（showDurationPresets: false）：隐藏原生 5 档，滑块 0~60 自由拖动
      VideoSearchFilterSelection? upResult;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () async {
                  upResult = await showBiliFeedSearchFilterSheet(
                    context,
                    initialSelection: VideoSearchFilterSelection.empty,
                    showZoneFilter: false,
                    showDurationPresets: false,
                  );
                },
                child: const Text('打开UP筛选'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('打开UP筛选'));
      await tester.pumpAndSettle();
      expect(find.text('0-10分钟'), findsNothing);
      expect(find.text('10-30分钟'), findsNothing);
      expect(find.text('最低时长（本地筛选）'), findsOneWidget);
      final upSliderRect = tester.getRect(find.byType(Slider));
      await tester.tapAt(Offset(upSliderRect.right - 2, upSliderRect.center.dy));
      await tester.pumpAndSettle();
      expect(tester.widget<Slider>(find.byType(Slider)).value, 15.0);
      expect(find.text('≥60分钟'), findsOneWidget);

      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
      expect(upResult, isNotNull);
      expect(upResult!.durationType, VideoDurationType.all);
      expect(upResult!.normalizedMinDurationMinutes, 60);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    });

    testWidgets('调整选推本地最低时长仅对存量列表即时显示/隐藏，空态点取消仅退回本档全量且 0 网络请求', (
      tester,
    ) async {
      const chId = 'ch_local_min_dur_ui';
      Get.reset();
      await tester.runAsync(() async {
        await BiliFeedStorage.saveChannels([
          BiliFeedChannel(
            id: chId,
            name: '测试',
            enabled: true,
            order: 0,
            durationTypeName: VideoDurationType.halfHour.name,
          ),
        ]);
        await BiliFeedStorage.saveRules([
          BiliFeedRule(id: 'r1', keyword: '科普', enabled: true, order: 0),
        ], channelId: chId);
      });

      var fetchCount = 0;
      final ctr =
          BiliFeedController(
              channelId: chId,
              deferInitialLoadUntilActive: true,
            )
            ..debugFetchBatch =
                ({
                  required requestType,
                  required epoch,
                  required isCancelled,
                }) async {
                  fetchCount++;
                  return const [];
                };
      Get.put<BiliFeedController>(ctr, tag: 'curated_$chId');

      final vid12 = BiliFeedVideoItemModel(
        title: '十二分钟视频',
        bvid: 'BV1MIN12001',
        duration: 720,
      );
      final vid22 = BiliFeedVideoItemModel(
        title: '二十二分钟视频',
        bvid: 'BV1MIN22002',
        duration: 1320,
      );
      ctr.items.assignAll([vid12, vid22]);
      ctr.loadingState.value = Success([vid12, vid22]);
      ctr.hasEnabledRules.value = true;
      ctr.hasMore.value = false;

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: BiliFeedPage(channelId: chId),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 400));

      // 10-30分钟 本档全量时两条都在
      expect(find.text('十二分钟视频'), findsOneWidget);
      expect(find.text('二十二分钟视频'), findsOneWidget);

      // 调至 20-30分钟：仅隐藏 12 分钟视频，0 网络请求
      ctr.minDurationMinutes.value = 20;
      await tester.pump();
      expect(find.text('十二分钟视频'), findsNothing);
      expect(find.text('二十二分钟视频'), findsOneWidget);
      expect(fetchCount, 0);

      // 调至 25-30分钟：两条全隐藏，展示合并区间提示「25-30分钟」与「取消最低时长」按钮
      ctr.minDurationMinutes.value = 25;
      await tester.pump();
      expect(find.text('十二分钟视频'), findsNothing);
      expect(find.text('二十二分钟视频'), findsNothing);
      expect(find.text('当前已加载内容中暂无 25-30分钟 的视频'), findsOneWidget);
      expect(find.text('取消最低时长'), findsOneWidget);
      expect(fetchCount, 0);

      // 点「取消最低时长」：仅退回本档全量 10-30分钟，存量两条立即恢复且 0 网络请求
      await tester.tap(find.text('取消最低时长'));
      for (int i = 0; i < 4; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('十二分钟视频'), findsOneWidget);
      expect(find.text('二十二分钟视频'), findsOneWidget);
      expect(
        BiliFeedStorage.getChannel(chId)!.resolvedDurationType,
        VideoDurationType.halfHour,
      );
      expect(BiliFeedStorage.getChannel(chId)!.resolvedMinDurationMinutes, isNull);
      expect(fetchCount, 0);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 2));
      for (int i = 0; i < 4; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }
      await tester.runAsync(() async {
        await GStorage.setting.flush();
        await GStorage.localCache.flush();
      });
      Get.reset();
    });

    test('VideoSearchFilterSelection.fromJson 兼容字符串数字与异常类型，activeTagsFor 支持 UP 主自由区间', () {
      final parsed = VideoSearchFilterSelection.fromJson({
        'pubTimeTypeName': 123,
        'customPubBeginMs': '1704067200000',
        'customPubEndMs': '1706745600000',
        'durationTypeName': ['bad'],
        'minDurationMinutes': '45',
        'zoneTypeName': 'tech',
      });
      expect(parsed.isCustomPubTime, isTrue);
      expect(parsed.durationType, VideoDurationType.all);
      expect(parsed.normalizedMinDurationMinutes, 45);
      expect(parsed.zoneType, VideoZoneType.tech);

      // 关键词默认模式将全部时长下 45 分钟钳位至 20；UP 主自由区间保留 ≥45分钟
      expect(parsed.activeTags, contains('≥20分钟'));
      expect(
        parsed.activeTagsFor(upSpaceFreeRange: true),
        contains('≥45分钟'),
      );
    });
  });
}
