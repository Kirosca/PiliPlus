import 'dart:math' as math;

import 'package:PiliPlus/bili_feed/model/bili_feed_channel.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_video_item.dart';
import 'package:PiliPlus/bili_feed/page/bili_feed_controller.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('BiliFeedChannel 品质偏好字段', () {
    test('旧版 JSON 缺省时默认开启品质排序且关闭仅精选', () {
      final ch = BiliFeedChannel.fromJson({
        'id': 'ch_legacy',
        'name': '科技',
        'enabled': true,
        'order': 1,
      });

      expect(ch.qualitySortEnabled, isTrue);
      expect(ch.curatedOnlyEnabled, isFalse);
    });

    test('JSON 往返序列化保留 sortByQuality 与 onlyCuratedQuality', () {
      final ch = BiliFeedChannel(
        id: 'ch_1',
        name: '精选',
        sortByQuality: false,
        onlyCuratedQuality: true,
      );
      final restored = BiliFeedChannel.fromJson(ch.toJson());

      expect(restored.qualitySortEnabled, isFalse);
      expect(restored.curatedOnlyEnabled, isTrue);
    });
  });

  group('BiliFeedController 品质加权排序与精选判断', () {
    BiliFeedVideoItemModel buildItem({
      required String bvid,
      required String title,
      required int view,
      required int like,
      required int favorite,
      required int danmu,
      required int reply,
      int duration = 600,
    }) {
      return BiliFeedVideoItemModel(
        bvid: bvid,
        title: title,
        duration: duration,
        pubdate: 1700000000,
        owner: BiliFeedOwner(mid: 1, name: 'UP'),
        stat: BiliFeedStat(
          view: view,
          like: like,
          favorite: favorite,
          danmu: danmu,
          reply: reply,
        ),
      );
    }

    test('精选视频排在常规与数据不足之前，预警低质视频沉底', () {
      // 高赞高收藏精选视频
      final curated = buildItem(
        bvid: 'BV_CURATED',
        title: '硬核深度科普',
        view: 200000,
        like: 26000,
        favorite: 18000,
        danmu: 1500,
        reply: 900,
      );
      // 普通常规视频
      final routine = buildItem(
        bvid: 'BV_ROUTINE',
        title: '普通日常记录',
        view: 50000,
        like: 1800,
        favorite: 600,
        danmu: 120,
        reply: 80,
      );
      // 极低点赞率预警视频
      final warning = buildItem(
        bvid: 'BV_WARNING',
        title: '低质标题党',
        view: 100000,
        like: 120,
        favorite: 30,
        danmu: 20,
        reply: 10,
      );
      // 数据不足（无播放量）
      final noData = BiliFeedVideoItemModel(
        bvid: 'BV_NODATA',
        title: '无统计数据',
        owner: BiliFeedOwner(mid: 2, name: 'UP2'),
      );

      final batch = [warning, noData, routine, curated];
      BiliFeedController.sortBatchByQuality(batch, random: math.Random(42));

      expect(BiliFeedController.isCuratedItem(curated), isTrue);
      expect(BiliFeedController.isCuratedItem(warning), isFalse);
      expect(batch.first.bvid, 'BV_CURATED');
      expect(batch.last.bvid, 'BV_WARNING');
      expect(
        batch.indexWhere((e) => e.bvid == 'BV_ROUTINE'),
        lessThan(batch.indexWhere((e) => e.bvid == 'BV_NODATA')),
      );
    });
  });
}
