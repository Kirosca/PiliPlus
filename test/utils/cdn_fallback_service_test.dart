import 'dart:async';

import 'package:PiliPlus/models/common/video/cdn_type.dart';
import 'package:PiliPlus/utils/cdn_fallback_service.dart';
import 'package:PiliPlus/utils/video_utils.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const sampleBase =
      'https://upos-sz-mirrorali.bilivideo.com/upgcxcode/01/video.m4s?os=upos&upsig=sig1';
  const sampleBackup =
      'https://upos-sz-mirrorcos.bilivideo.com/upgcxcode/01/video.m4s?os=upos&upsig=sig2';
  const sampleAkamai =
      'https://upos-hz-mirrorakam.akamaized.net/upgcxcode/01/video.m4s?os=akam&hdnts=abc';

  setUp(() {
    VideoUtils.cdnService = CDNService.backupUrl;
    VideoUtils.disableAudioCDN = false;
  });

  group('网络指纹生成与格式化', () {
    test('同 Wi-Fi /24 网段不同 DHCP 尾号生成相同指纹', () {
      final fp1 = CdnFallbackService.buildNetworkFingerprint(
        [ConnectivityResult.wifi],
        lanIpv4: '192.168.31.105',
      );
      final fp2 = CdnFallbackService.buildNetworkFingerprint(
        [ConnectivityResult.wifi],
        lanIpv4: '192.168.31.218',
      );
      expect(fp1, 'wifi:192.168.31');
      expect(fp1, fp2);
    });

    test('Wi-Fi + VPN 与纯 Wi-Fi 独立区分且连接顺序无关', () {
      final fpA = CdnFallbackService.buildNetworkFingerprint(
        [ConnectivityResult.vpn, ConnectivityResult.wifi],
        lanIpv4: '10.20.8.9',
      );
      final fpB = CdnFallbackService.buildNetworkFingerprint(
        [ConnectivityResult.wifi, ConnectivityResult.vpn],
        lanIpv4: '10.20.8.42',
      );
      expect(fpA, 'wifi+vpn:10.20.8');
      expect(fpA, fpB);
    });

    test('纯移动蜂窝网络不绑定基站 IP', () {
      final fp = CdnFallbackService.buildNetworkFingerprint(
        [ConnectivityResult.mobile],
        lanIpv4: '100.64.12.34',
      );
      final fpVpn = CdnFallbackService.buildNetworkFingerprint(
        [ConnectivityResult.mobile, ConnectivityResult.vpn],
        lanIpv4: '100.64.88.99',
      );
      expect(fp, 'mobile');
      expect(fpVpn, 'mobile+vpn');
    });

    test('回环与链路本地 IP 被忽略，离线返回 null', () {
      expect(
        CdnFallbackService.buildNetworkFingerprint(
          [ConnectivityResult.wifi],
          lanIpv4: '127.0.0.1',
        ),
        'wifi',
      );
      expect(
        CdnFallbackService.buildNetworkFingerprint(
          [ConnectivityResult.wifi],
          lanIpv4: '169.254.12.34',
        ),
        'wifi',
      );
      expect(
        CdnFallbackService.buildNetworkFingerprint([ConnectivityResult.none]),
        isNull,
      );
      expect(CdnFallbackService.buildNetworkFingerprint([]), isNull);
    });

    test('指纹格式化展示清晰可读', () {
      expect(
        CdnFallbackService.formatFingerprintLabel('wifi:192.168.31'),
        'Wi-Fi (192.168.31)',
      );
      expect(
        CdnFallbackService.formatFingerprintLabel('wifi+vpn:10.0.1'),
        'Wi-Fi + VPN (10.0.1)',
      );
      expect(CdnFallbackService.formatFingerprintLabel('mobile'), '移动网络');
    });
  });

  group('持久化缓存与 LRU 容量（无过期）', () {
    test('按网络独立记忆、开关关闭回退全局、老时间戳永不过期', () async {
      Map<String, dynamic> persisted = {
        // 模拟很久以前的记录（2020 年），不应因时间过期失效
        'wifi:192.168.1': {'cdn': 'hw', 'ts': 1577836800000},
        'bad_entry': {'cdn': 'not_exist_cdn', 'ts': 1},
      };
      String? curFp = 'wifi:192.168.1';
      bool enabled = true;
      int nowMs = 1735059200000;

      final svc = CdnFallbackService.forTest(
        networkSnapshotProvider: () async =>
            (fingerprint: curFp, isOffline: false),
        autoSwitchEnabledProvider: () => enabled,
        globalCdnProvider: () => CDNService.backupUrl,
        cacheReader: () => persisted,
        cacheWriter: (m) async => persisted = Map<String, dynamic>.of(m),
        nowMsProvider: () => nowMs,
      );

      await svc.refreshNetworkFingerprint();
      expect(svc.resolveEffectiveCdn(), CDNService.hw);

      // 正常起播（overwrite: false）不覆盖已有记忆
      await svc.recordSuccessForCurrentNetwork(
        CDNService.ali,
        overwrite: false,
      );
      expect(svc.resolveEffectiveCdn(), CDNService.hw);

      // 自动换线或手动切线（overwrite: true）覆写记忆
      nowMs += 1000;
      await svc.recordSuccessForCurrentNetwork(
        CDNService.cos,
        overwrite: true,
      );
      expect(svc.resolveEffectiveCdn(), CDNService.cos);

      // 切换到移动网络，互不干扰
      curFp = 'mobile';
      await svc.refreshNetworkFingerprint();
      expect(svc.resolveEffectiveCdn(), CDNService.backupUrl);
      await svc.recordSuccessForCurrentNetwork(
        CDNService.ali,
        overwrite: false,
      );
      expect(svc.resolveEffectiveCdn(), CDNService.ali);

      // 关闭自动切换开关后立刻回归全局默认
      enabled = false;
      expect(svc.resolveEffectiveCdn(), CDNService.backupUrl);

      // 重新打开，记忆仍在
      enabled = true;
      expect(svc.resolveEffectiveCdn(), CDNService.ali);

      // 删除单条与清空全部
      await svc.removeCacheEntry('mobile');
      expect(svc.resolveEffectiveCdn(), CDNService.backupUrl);
      await svc.clearAllCache();
      expect(svc.cachedNetworkCount, 0);
      svc.disposeForTest();
    });

    test('超过 maxCacheEntries 时按最久未用淘汰 LRU', () async {
      Map<String, dynamic> persisted = {};
      String curFp = 'wifi:10.0.0';
      int nowMs = 1000;

      final svc = CdnFallbackService.forTest(
        networkSnapshotProvider: () async =>
            (fingerprint: curFp, isOffline: false),
        autoSwitchEnabledProvider: () => true,
        globalCdnProvider: () => CDNService.backupUrl,
        cacheReader: () => persisted,
        cacheWriter: (m) async => persisted = Map<String, dynamic>.of(m),
        nowMsProvider: () => nowMs,
        maxCacheEntries: 3,
      );

      for (int i = 1; i <= 4; i++) {
        curFp = 'wifi:10.0.$i';
        nowMs += 100;
        await svc.refreshNetworkFingerprint();
        await svc.recordSuccessForCurrentNetwork(
          CDNService.ali,
          overwrite: true,
        );
      }

      final fps = svc.getAllCachedEntries().map((e) => e.fingerprint).toList();
      expect(fps.length, 3);
      expect(fps, isNot(contains('wifi:10.0.1')));
      expect(fps, containsAll(['wifi:10.0.2', 'wifi:10.0.3', 'wifi:10.0.4']));
      svc.disposeForTest();
    });
  });

  group('候选构建与两阶段并发探活', () {
    test('跳过刚失败的线路，但不漏掉排在前面的可用线路且去重', () {
      final svc = CdnFallbackService.forTest();
      final stage1 = svc.buildStage1Candidates(
        playUrls: [sampleBase, sampleBackup],
        failedCdn: CDNService.ali,
        failedUrls: {sampleBase},
        failedHosts: {'upos-sz-mirrorali.bilivideo.com'},
      );

      final hosts = stage1
          .map((c) => Uri.parse(c.url).host.toLowerCase())
          .toList();
      // 不含刚失败的 ali
      expect(hosts, isNot(contains('upos-sz-mirrorali.bilivideo.com')));
      // 包含原始备用 cos 及主流 hw / cosov，且无重复 host
      expect(hosts.toSet().length, hosts.length);
      expect(hosts, contains('upos-sz-mirrorcos.bilivideo.com'));
      expect(hosts, contains(CDNService.hw.host));
      expect(hosts, contains(CDNService.cosov.host));

      // 无 akamai 原始 URL 时，Stage 2 不包含 akamai 且不重复 Stage 1
      final stage2 = svc.buildStage2Candidates(
        playUrls: [sampleBase, sampleBackup],
        failedCdn: CDNService.ali,
        testedServices: {CDNService.ali, ...stage1.map((e) => e.cdn)},
        testedUrls: {sampleBase, ...stage1.map((e) => e.url)},
        testedHosts: {'upos-sz-mirrorali.bilivideo.com', ...hosts},
      );
      expect(stage2.any((c) => c.cdn == CDNService.akamai), isFalse);
      expect(stage2.any((c) => c.cdn == CDNService.ali), isFalse);

      // 若 playUrls 含 akamai 原始 URL，则允许包含 akamai
      final stage2WithAkamai = svc.buildStage2Candidates(
        playUrls: [sampleBase, sampleAkamai],
        failedCdn: CDNService.ali,
        testedServices: {CDNService.ali},
        testedUrls: {sampleBase},
        testedHosts: {'upos-sz-mirrorali.bilivideo.com'},
      );
      expect(
        stage2WithAkamai.any((c) => c.cdn == CDNService.akamai),
        isTrue,
      );
      svc.disposeForTest();
    });

    test('Stage 1 竞速命中最快线路并立刻取消同批其余探针，不触发 Stage 2', () async {
      bool stage2Called = false;
      int cancelledSiblings = 0;

      final svc = CdnFallbackService.forTest(
        networkSnapshotProvider: () async =>
            (fingerprint: 'wifi:192.168.1', isOffline: false),
        probeFn: (url, timeout, token) async {
          if (url.contains(CDNService.hw.host!)) {
            await Future<void>.delayed(const Duration(milliseconds: 20));
            return CdnSingleProbeStatus.ok;
          }
          final c = Completer<CdnSingleProbeStatus>();
          token.whenCancel.then((_) {
            cancelledSiblings++;
            if (!c.isCompleted) c.complete(CdnSingleProbeStatus.cancelled);
          });
          return c.future;
        },
      );

      final outcome = await svc.probeAvailableLine(
        playUrls: [sampleBase],
        failedCdn: CDNService.ali,
        failedUrls: {sampleBase},
        onStage2Start: () => stage2Called = true,
      );

      expect(stage2Called, isFalse);
      expect(outcome, isA<CdnProbeSuccess>());
      final success = outcome as CdnProbeSuccess;
      expect(success.fromStage2, isFalse);
      expect(success.candidate.cdn, CDNService.hw);
      expect(cancelledSiblings, greaterThan(0));
      svc.disposeForTest();
    });

    test('Stage 1 全返回 403/404 时直接返回签名过期 CdnProbeAuthExpired', () async {
      bool stage2Called = false;
      final svc = CdnFallbackService.forTest(
        networkSnapshotProvider: () async =>
            (fingerprint: 'wifi:192.168.1', isOffline: false),
        probeFn: (url, timeout, token) async =>
            CdnSingleProbeStatus.authRejected,
      );

      final outcome = await svc.probeAvailableLine(
        playUrls: [sampleBase],
        failedCdn: CDNService.ali,
        failedUrls: {sampleBase},
        onStage2Start: () => stage2Called = true,
      );

      expect(outcome, isA<CdnProbeAuthExpired>());
      expect(stage2Called, isFalse);
      svc.disposeForTest();
    });

    test('Stage 1 全挂后回调 onStage2Start 并进入 Stage 2 命中剩余线路', () async {
      bool stage2Called = false;
      final svc = CdnFallbackService.forTest(
        networkSnapshotProvider: () async =>
            (fingerprint: 'wifi:192.168.1', isOffline: false),
        probeFn: (url, timeout, token) async {
          if (url.contains(CDNService.tf_tx.host!)) {
            return CdnSingleProbeStatus.ok;
          }
          return CdnSingleProbeStatus.failed;
        },
      );

      final outcome = await svc.probeAvailableLine(
        playUrls: [sampleBase],
        failedCdn: CDNService.ali,
        failedUrls: {sampleBase},
        onStage2Start: () => stage2Called = true,
      );

      expect(stage2Called, isTrue);
      expect(outcome, isA<CdnProbeSuccess>());
      final success = outcome as CdnProbeSuccess;
      expect(success.fromStage2, isTrue);
      expect(success.candidate.cdn, CDNService.tf_tx);
      svc.disposeForTest();
    });

    test('两阶段全挂返回 CdnProbeAllFailed 且准确传递 sawAuthRejected', () async {
      final svc = CdnFallbackService.forTest(
        networkSnapshotProvider: () async =>
            (fingerprint: 'wifi:192.168.1', isOffline: false),
        probeFn: (url, timeout, token) async {
          if (url.contains(CDNService.cos.host!)) {
            return CdnSingleProbeStatus.authRejected;
          }
          return CdnSingleProbeStatus.failed;
        },
      );

      final outcome = await svc.probeAvailableLine(
        playUrls: [sampleBase],
        failedCdn: CDNService.ali,
        failedUrls: {sampleBase},
      );

      expect(outcome, isA<CdnProbeAllFailed>());
      expect((outcome as CdnProbeAllFailed).sawAuthRejected, isTrue);
      svc.disposeForTest();
    });

    test('离线状态直接返回 CdnProbeOffline 且零探活请求', () async {
      int probeCalls = 0;
      final svc = CdnFallbackService.forTest(
        networkSnapshotProvider: () async =>
            (fingerprint: null, isOffline: true),
        probeFn: (url, timeout, token) async {
          probeCalls++;
          return CdnSingleProbeStatus.ok;
        },
      );

      final outcome = await svc.probeAvailableLine(
        playUrls: [sampleBase],
        failedCdn: CDNService.ali,
      );

      expect(outcome, isA<CdnProbeOffline>());
      expect(probeCalls, 0);
      svc.disposeForTest();
    });

    test('外部取消令牌立即中止在途探活（模拟原线自行出缓冲）', () async {
      final cancelToken = CancelToken();
      final svc = CdnFallbackService.forTest(
        networkSnapshotProvider: () async =>
            (fingerprint: 'wifi:192.168.1', isOffline: false),
        probeFn: (url, timeout, token) {
          final c = Completer<CdnSingleProbeStatus>();
          token.whenCancel.then((_) {
            if (!c.isCompleted) c.complete(CdnSingleProbeStatus.cancelled);
          });
          return c.future;
        },
      );

      final future = svc.probeAvailableLine(
        playUrls: [sampleBase],
        failedCdn: CDNService.ali,
        cancelToken: cancelToken,
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      cancelToken.cancel('playback_established');

      final outcome = await future;
      expect(outcome, isA<CdnProbeCancelled>());
      svc.disposeForTest();
    });
  });

  group('错误日志 URL 提取', () {
    test('从 libmpv 错误文本中准确提取失败 URL', () {
      expect(
        CdnFallbackService.extractFailedUrlFromError(
          'Failed to open https://upos-sz-mirrorali.bilivideo.com/upgcxcode/a.m4s?x=1.',
        ),
        'https://upos-sz-mirrorali.bilivideo.com/upgcxcode/a.m4s?x=1',
      );
      expect(
        CdnFallbackService.extractFailedUrlFromError(
          'Can not open external file https://example.com/audio.m4s',
        ),
        'https://example.com/audio.m4s',
      );
      expect(
        CdnFallbackService.extractFailedUrlFromError(
          "EDL: Could not open source file 'https://upos-sz-mirrorali.bilivideo.com:4483/upgcxcode/a.m4s?orderid=1,3'.",
        ),
        'https://upos-sz-mirrorali.bilivideo.com:4483/upgcxcode/a.m4s?orderid=1,3',
      );
      expect(
        CdnFallbackService.extractFailedUrlFromError(
          'tcp: ffurl_read returned 0xdfb9b0bb',
        ),
        isNull,
      );
    });
  });
}
