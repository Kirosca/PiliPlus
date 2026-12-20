import 'package:PiliPlus/bili_feed/model/bili_feed_channel.dart';
import 'package:PiliPlus/bili_feed/model/bili_feed_video_item.dart';
import 'package:PiliPlus/bili_feed/page/bili_feed_controller.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('BiliFeedChannel 仅精选偏好字段', () {
    test('旧版 JSON 缺省时默认关闭仅精选', () {
      final ch = BiliFeedChannel.fromJson({
        'id': 'ch_legacy',
        'name': '科技',
        'enabled': true,
        'order': 1,
      });

      expect(ch.curatedOnlyEnabled, isFalse);
    });

    test('JSON 往返序列化保留 onlyCuratedQuality', () {
      final ch = BiliFeedChannel(
        id: 'ch_1',
        name: '精选',
        onlyCuratedQuality: true,
      );
      final restored = BiliFeedChannel.fromJson(ch.toJson());

      expect(restored.curatedOnlyEnabled, isTrue);
    });
  });

  group('BiliFeedController 精选判定', () {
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

    test('仅保留精选品级，排除常规、数据不足与预警低质视频', () {
      final curated = buildItem(
        bvid: 'BV_CURATED',
        title: '硬核深度科普',
        view: 200000,
        like: 26000,
        favorite: 18000,
        danmu: 1500,
        reply: 900,
      );
      final routine = buildItem(
        bvid: 'BV_ROUTINE',
        title: '普通日常记录',
        view: 50000,
        like: 1800,
        favorite: 600,
        danmu: 120,
        reply: 80,
      );
      final warning = buildItem(
        bvid: 'BV_WARNING',
        title: '低质标题党',
        view: 100000,
        like: 120,
        favorite: 30,
        danmu: 20,
        reply: 10,
      );
      final noData = BiliFeedVideoItemModel(
        bvid: 'BV_NODATA',
        title: '无统计数据',
        owner: BiliFeedOwner(mid: 2, name: 'UP2'),
      );

      expect(BiliFeedController.isCuratedItem(curated), isTrue);
      expect(BiliFeedController.isCuratedItem(routine), isFalse);
      expect(BiliFeedController.isCuratedItem(warning), isFalse);
      expect(BiliFeedController.isCuratedItem(noData), isFalse);
    });
  });
}
