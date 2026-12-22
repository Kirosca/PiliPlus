import 'dart:io';

import 'package:PiliPlus/bili_feed/core/bili_history_progress_service.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/models_new/history/data.dart';
import 'package:PiliPlus/models_new/history/history.dart';
import 'package:PiliPlus/models_new/history/list.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

HistoryItemModel _buildHistoryItem({
  required String bvid,
  required int oid,
  required int progress,
  required int duration,
  required int viewAt,
}) {
  return HistoryItemModel(
    history: History(bvid: bvid, oid: oid, business: 'archive'),
    progress: progress,
    duration: duration,
    viewAt: viewAt,
  );
}

void main() {
  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('pili_history_progress_');
    Hive.init(tempDir.path);
    GStorage.localCache = await Hive.openBox('localCache');
    GStorage.setting = await Hive.openBox('setting');
  });

  tearDownAll(() async {
    await Hive.close();
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  setUp(() async {
    await GStorage.localCache.clear();
    BiliHistoryProgressService.instance
      ..resetForTest()
      ..debugEnabledOverride = true
      ..debugPageDelay = Duration.zero
      ..debugMidProvider = () => 123456;
  });

  group('BiliHistoryProgressService 进度归一化', () {
    test('-1 与 >=95% 归一化为 1.0；极小正进度保底 0.02；0 或无效返回 null', () {
      expect(
        BiliHistoryProgressService.computeProgressRatio(
          progress: -1,
          duration: 300,
        ),
        1.0,
      );
      expect(
        BiliHistoryProgressService.computeProgressRatio(
          progress: 286,
          duration: 300,
        ),
        1.0,
      );
      expect(
        BiliHistoryProgressService.computeProgressRatio(
          progress: 1,
          duration: 1000,
        ),
        0.02,
      );
      expect(
        BiliHistoryProgressService.computeProgressRatio(
          progress: 150,
          duration: 300,
        ),
        closeTo(0.5, 0.0001),
      );
      expect(
        BiliHistoryProgressService.computeProgressRatio(
          progress: 0,
          duration: 300,
        ),
        isNull,
      );
      expect(
        BiliHistoryProgressService.computeProgressRatio(
          progress: 10,
          duration: 0,
        ),
        isNull,
      );
    });
  });

  group('BiliHistoryProgressService 增量同步、熔断、账号隔离与心跳写入', () {
    test('增量同步命中本地 latestViewAt 即提前停止，不再继续翻页', () async {
      final service = BiliHistoryProgressService.instance;
      int fetchCount = 0;

      // 首次同步：返回 30 条（满页）+ 第 2 页返回 2 条
      service.debugFetchPage = ({max, viewAt, ps = 30}) async {
        fetchCount++;
        if (fetchCount == 1) {
          final items = List.generate(
            30,
            (i) => _buildHistoryItem(
              bvid: 'BV1PAGE1_$i',
              oid: 1000 + i,
              progress: 120,
              duration: 240,
              viewAt: 2000 - i,
            ),
          );
          return Success(HistoryData(list: items));
        }
        return Success(
          HistoryData(
            list: [
              _buildHistoryItem(
                bvid: 'BV1PAGE2_0',
                oid: 2000,
                progress: -1,
                duration: 100,
                viewAt: 1900,
              ),
            ],
          ),
        );
      };

      await service.initAndSync();
      expect(fetchCount, 2);
      expect(service.cachedCount, 31);
      expect(service.latestViewAt, 2000);
      expect(service.progressRatioFor('bv1page1_0'), closeTo(0.5, 0.0001));
      expect(service.progressRatioFor('BV1PAGE2_0'), 1.0);

      // 二次增量同步：第 1 页第 2 条已命中 watermark (2000)，应只请求 1 次即停
      int incrementalFetches = 0;
      service.debugFetchPage = ({max, viewAt, ps = 30}) async {
        incrementalFetches++;
        final items = [
          _buildHistoryItem(
            bvid: 'BV1NEW_1',
            oid: 3001,
            progress: 60,
            duration: 120,
            viewAt: 2100,
          ),
          ...List.generate(
            29,
            (i) => _buildHistoryItem(
              bvid: 'BV1PAGE1_$i',
              oid: 1000 + i,
              progress: 120,
              duration: 240,
              viewAt: 2000 - i,
            ),
          ),
        ];
        return Success(HistoryData(list: items));
      };

      await service.initAndSync();
      expect(incrementalFetches, 1);
      expect(service.latestViewAt, 2100);
      expect(service.progressRatioFor('BV1NEW_1'), closeTo(0.5, 0.0001));
    });

    test('遇到 412 / 接口报错立即熔断停止翻页', () async {
      final service = BiliHistoryProgressService.instance;
      int calls = 0;
      service.debugFetchPage = ({max, viewAt, ps = 30}) async {
        calls++;
        return const Error('412 Too Many Requests');
      };

      await service.initAndSync();
      expect(calls, 1);
      expect(service.cachedCount, 0);
    });

    test('recordLocalProgress 即时生效，且不同账号 mid 互相隔离，关闭开关即返回 null', () {
      final service = BiliHistoryProgressService.instance
        ..recordLocalProgress(
          bvid: 'BV1LOCAL',
          progress: 90,
          duration: 180,
        );
      expect(service.progressRatioFor('bv1local'), closeTo(0.5, 0.0001));

      // 切换账号后不可见
      service.debugMidProvider = () => 999999;
      expect(service.progressRatioFor('bv1local'), isNull);

      // 切回原账号仍从本地缓存恢复
      service.debugMidProvider = () => 123456;
      expect(service.progressRatioFor('bv1local'), closeTo(0.5, 0.0001));

      // 关闭开关后隐藏
      service.debugEnabledOverride = false;
      expect(service.progressRatioFor('bv1local'), isNull);
    });

    test('recordLocalProgress 不推进 latestViewAt，冷同步失败后下次仍能完整回溯', () async {
      final service = BiliHistoryProgressService.instance
        // 首次冷同步前先有本地播放写入
        ..recordLocalProgress(
          bvid: 'BV1LOCAL_ONLY',
          progress: 50,
          duration: 100,
        );
      expect(service.latestViewAt, 0);

      // 首次冷同步网络报错熔断
      service.debugFetchPage = ({max, viewAt, ps = 30}) async {
        return const Error('network error');
      };
      await service.initAndSync();
      expect(service.latestViewAt, 0);

      // 再次同步时 latestViewAt 仍为 0，应完整拉取服务端历史记录（含早于本地写入时间的旧记录）
      int fetchCount = 0;
      service.debugFetchPage = ({max, viewAt, ps = 30}) async {
        fetchCount++;
        return Success(
          HistoryData(
            list: [
              _buildHistoryItem(
                bvid: 'BV1OLD_SERVER',
                oid: 5001,
                progress: 120,
                duration: 240,
                viewAt: 1000,
              ),
            ],
          ),
        );
      };
      await service.initAndSync();
      expect(fetchCount, 1);
      expect(service.latestViewAt, 1000);
      expect(service.progressRatioFor('BV1OLD_SERVER'), closeTo(0.5, 0.0001));
      expect(service.progressRatioFor('BV1LOCAL_ONLY'), closeTo(0.5, 0.0001));

      // 服务端同步之后再本地写入，也不得污染 latestViewAt
      service.recordLocalProgress(
        bvid: 'BV1LOCAL_AFTER',
        progress: 30,
        duration: 100,
      );
      expect(service.latestViewAt, 1000);
    });

    test('onAccountChanged 账号切换自动切换缓存并触发新账号同步，退出登录清空内存并刷新版本', () async {
      final service = BiliHistoryProgressService.instance
        ..recordLocalProgress(
          bvid: 'BV1ACC1',
          progress: 60,
          duration: 120,
        );
      expect(service.cachedCount, 1);

      // 切换到账号 2：自动切换并异步同步账号 2 的历史记录
      int acc2SyncCount = 0;
      service
        ..debugFetchPage = ({max, viewAt, ps = 30}) async {
          acc2SyncCount++;
          return Success(
            HistoryData(
              list: [
                _buildHistoryItem(
                  bvid: 'BV1ACC2',
                  oid: 8001,
                  progress: 150,
                  duration: 300,
                  viewAt: 3000,
                ),
              ],
            ),
          );
        }
        ..debugMidProvider = () => 999999;

      final versionBeforeSwitch = BiliHistoryProgressService.version.value;
      service.onAccountChanged();
      expect(
        BiliHistoryProgressService.version.value,
        greaterThan(versionBeforeSwitch),
      );
      expect(service.progressRatioFor('BV1ACC1'), isNull);

      // 等待异步 initAndSync 完成
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(acc2SyncCount, 1);
      expect(service.progressRatioFor('BV1ACC2'), closeTo(0.5, 0.0001));
      expect(service.latestViewAt, 3000);

      // 退出登录 (mid == null)：清空内存并广播 version，不触发网络同步
      final versionBeforeLogout = BiliHistoryProgressService.version.value;
      service
        ..debugMidProvider = (() => null)
        ..onAccountChanged();
      expect(
        BiliHistoryProgressService.version.value,
        greaterThan(versionBeforeLogout),
      );
      expect(service.cachedCount, 0);
      expect(service.latestViewAt, 0);
      expect(service.progressRatioFor('BV1ACC2'), isNull);
    });

    test('按 bvid 细粒度订阅隔离：更新 A 不触发 B 回调且不递增全局 version，release 归零自动清理', () {
      final service = BiliHistoryProgressService.instance;
      final notifierA = service.acquireBvidNotifier('BV1CARD_A')!;
      final notifierA2 = service.acquireBvidNotifier('bv1card_a')!;
      final notifierB = service.acquireBvidNotifier('BV1CARD_B')!;
      expect(identical(notifierA, notifierA2), isTrue);
      expect(service.activeBvidNotifierCount, 2);

      int callsA = 0;
      int callsB = 0;
      void listenerA() => callsA++;
      void listenerB() => callsB++;
      notifierA.addListener(listenerA);
      notifierB.addListener(listenerB);

      final globalVersionBefore = BiliHistoryProgressService.version.value;
      service.recordLocalProgress(
        bvid: 'BV1CARD_A',
        progress: 45,
        duration: 100,
      );

      expect(callsA, 1);
      expect(callsB, 0);
      expect(BiliHistoryProgressService.version.value, globalVersionBefore);

      notifierA.removeListener(listenerA);
      notifierB.removeListener(listenerB);
      service.releaseBvidNotifier('BV1CARD_A');
      expect(service.activeBvidNotifierCount, 2);
      service.releaseBvidNotifier('BV1CARD_A');
      expect(service.activeBvidNotifierCount, 1);
      service.releaseBvidNotifier('BV1CARD_B');
      expect(service.activeBvidNotifierCount, 0);
    });

    test('写盘节流在窗口内延迟落盘，flushImmediately / progress==-1 / flushCache 立即落盘', () async {
      final service = BiliHistoryProgressService.instance
        ..debugSaveThrottle = const Duration(milliseconds: 60)
        ..recordLocalProgress(
          bvid: 'BV1THROTTLE',
          progress: 20,
          duration: 100,
          flushImmediately: false,
        );

      // 节流窗口内尚未写盘
      expect(GStorage.localCache.get('bili_history_progress_123456'), isNull);

      // 等待节流 Timer 到期后自动落盘
      await Future<void>.delayed(const Duration(milliseconds: 90));
      final saved1 =
          GStorage.localCache.get('bili_history_progress_123456') as String?;
      expect(saved1, isNotNull);
      expect(saved1, contains('bv1throttle'));

      // 再次节流写入后调用 flushCache 立即落盘
      service.recordLocalProgress(
        bvid: 'BV1FLUSH',
        progress: 30,
        duration: 100,
        flushImmediately: false,
      );
      final beforeFlush =
          GStorage.localCache.get('bili_history_progress_123456') as String;
      expect(beforeFlush, isNot(contains('bv1flush')));

      service.flushCache();
      final afterFlush =
          GStorage.localCache.get('bili_history_progress_123456') as String;
      expect(afterFlush, contains('bv1flush'));

      // flushImmediately: true 立即落盘
      service.recordLocalProgress(
        bvid: 'BV1IMMEDIATE',
        progress: 40,
        duration: 100,
        flushImmediately: true,
      );
      final afterImmediate =
          GStorage.localCache.get('bili_history_progress_123456') as String;
      expect(afterImmediate, contains('bv1immediate'));

      // progress == -1 自动立即落盘
      service.recordLocalProgress(
        bvid: 'BV1DONE',
        progress: -1,
        duration: 100,
        flushImmediately: false,
      );
      final afterDone =
          GStorage.localCache.get('bili_history_progress_123456') as String;
      expect(afterDone, contains('bv1done'));
    });

    test('首次冷同步第 1 页遇 412 熔断时保留第 0 页条目但不推进水位', () async {
      final service = BiliHistoryProgressService.instance;
      int callCount = 0;
      service.debugFetchPage = ({max, viewAt, ps = 30}) async {
        callCount++;
        if (callCount == 1) {
          // 满页 30 条，触发继续翻下一页
          return Success(
            HistoryData(
              list: List.generate(
                30,
                (i) => _buildHistoryItem(
                  bvid: 'BV1COLD_$i',
                  oid: 5000 + i,
                  progress: 50,
                  duration: 100,
                  viewAt: 9000 - i,
                ),
              ),
            ),
          );
        }
        return const Error('412风控');
      };

      await service.initAndSync();
      expect(callCount, 2);
      expect(service.cachedCount, 30);
      expect(service.progressRatioFor('BV1COLD_0'), closeTo(0.5, 0.0001));
      // 水位未推进，下次启动可继续冷同步回填
      expect(service.latestViewAt, 0);
    });
  });
}
