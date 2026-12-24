import 'dart:async';
import 'dart:io';

import 'package:PiliPlus/http/browser_ua.dart';
import 'package:PiliPlus/http/constants.dart';
import 'package:PiliPlus/models/common/video/cdn_type.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:PiliPlus/utils/video_utils.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show kDebugMode, debugPrint, visibleForTesting;

/// 触发点播 CDN 自动恢复的原因。
enum CdnFailureReason {
  /// 播放器底层流打开/读取硬报错（如 Failed to open / ffurl_read）
  hardError,

  /// 起播期持续无真实缓冲推进（3s 静默后台探活）
  startupStall,

  /// 播放中途长时间缓冲停滞（12s 无增长兜底）
  midplayStall,
}

/// 单条探活结果。
enum CdnSingleProbeStatus {
  ok,
  authRejected,
  failed,
  cancelled,
}

/// 候选探活线路。
class CdnProbeCandidate {
  const CdnProbeCandidate({
    required this.url,
    required this.cdn,
    required this.label,
    this.isOriginalPlayUrl = false,
  });

  final String url;
  final CDNService cdn;
  final String label;
  final bool isOriginalPlayUrl;
}

/// 两阶段并发探活最终结果。
sealed class CdnProbeOutcome {
  const CdnProbeOutcome();
}

final class CdnProbeSuccess extends CdnProbeOutcome {
  const CdnProbeSuccess(
    this.candidate, {
    required this.fromStage2,
  });

  final CdnProbeCandidate candidate;
  final bool fromStage2;
}

final class CdnProbeAuthExpired extends CdnProbeOutcome {
  const CdnProbeAuthExpired();
}

final class CdnProbeOffline extends CdnProbeOutcome {
  const CdnProbeOffline();
}

final class CdnProbeCancelled extends CdnProbeOutcome {
  const CdnProbeCancelled();
}

final class CdnProbeAllFailed extends CdnProbeOutcome {
  const CdnProbeAllFailed({required this.sawAuthRejected});

  final bool sawAuthRejected;
}

/// 网络指纹与对应可用 CDN 的本地持久化条目。
class NetworkCdnEntry {
  const NetworkCdnEntry({
    required this.fingerprint,
    required this.cdn,
    required this.updatedAtMs,
  });

  final String fingerprint;
  final CDNService cdn;
  final int updatedAtMs;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'cdn': cdn.name,
        'ts': updatedAtMs,
      };
}

typedef CdnUrlProbeFn = Future<CdnSingleProbeStatus> Function(
  String url,
  Duration timeout,
  CancelToken cancelToken,
);

typedef NetworkSnapshotProvider = Future<({String? fingerprint, bool isOffline})>
    Function();

/// 点播 CDN 异常两阶段并发探活 + 按网络环境零权限持久化记忆服务。
class CdnFallbackService {
  CdnFallbackService._({
    this._probeFn,
    this._networkSnapshotProvider,
    this._autoSwitchEnabledProvider,
    this._globalCdnProvider,
    this._cacheReader,
    this._cacheWriter,
    this._nowMsProvider,
    this._stage1Timeout = const Duration(milliseconds: 2000),
    this._stage2Timeout = const Duration(milliseconds: 2500),
    this._stage2Concurrency = 5,
    this._maxCacheEntries = defaultMaxCacheEntries,
  });

  static final CdnFallbackService instance = CdnFallbackService._();

  @visibleForTesting
  factory CdnFallbackService.forTest({
    CdnUrlProbeFn? probeFn,
    NetworkSnapshotProvider? networkSnapshotProvider,
    bool Function()? autoSwitchEnabledProvider,
    CDNService Function()? globalCdnProvider,
    Map<dynamic, dynamic>? Function()? cacheReader,
    Future<void> Function(Map<String, dynamic>)? cacheWriter,
    int Function()? nowMsProvider,
    Duration stage1Timeout = const Duration(milliseconds: 2000),
    Duration stage2Timeout = const Duration(milliseconds: 2500),
    int stage2Concurrency = 5,
    int maxCacheEntries = defaultMaxCacheEntries,
  }) =>
      CdnFallbackService._(
        probeFn: probeFn,
        networkSnapshotProvider: networkSnapshotProvider,
        autoSwitchEnabledProvider: autoSwitchEnabledProvider,
        globalCdnProvider: globalCdnProvider,
        cacheReader: cacheReader,
        cacheWriter: cacheWriter,
        nowMsProvider: nowMsProvider,
        stage1Timeout: stage1Timeout,
        stage2Timeout: stage2Timeout,
        stage2Concurrency: stage2Concurrency,
        maxCacheEntries: maxCacheEntries,
      );

  static const int defaultMaxCacheEntries = 100;

  /// Stage 1 精选主流候选线路（含国内 4 条主力 + 1 条海外兜底）。
  static const List<CDNService> stage1Services = <CDNService>[
    CDNService.backupUrl,
    CDNService.ali,
    CDNService.cos,
    CDNService.hw,
    CDNService.cosov,
  ];

  static const List<String> _vpnInterfacePrefixes = <String>[
    'tun',
    'utun',
    'wg',
    'ppp',
    'tap',
    'tailscale',
    'clash',
    'sing',
    'mihomo',
    'feth',
  ];

  static const Map<ConnectivityResult, int> _connectivityOrder =
      <ConnectivityResult, int>{
    ConnectivityResult.wifi: 0,
    ConnectivityResult.ethernet: 1,
    ConnectivityResult.mobile: 2,
    ConnectivityResult.vpn: 3,
    ConnectivityResult.bluetooth: 4,
    ConnectivityResult.other: 5,
    ConnectivityResult.none: 99,
  };

  final CdnUrlProbeFn? _probeFn;
  final NetworkSnapshotProvider? _networkSnapshotProvider;
  final bool Function()? _autoSwitchEnabledProvider;
  final CDNService Function()? _globalCdnProvider;
  final Map<dynamic, dynamic>? Function()? _cacheReader;
  final Future<void> Function(Map<String, dynamic>)? _cacheWriter;
  final int Function()? _nowMsProvider;
  final Duration _stage1Timeout;
  final Duration _stage2Timeout;
  final int _stage2Concurrency;
  final int _maxCacheEntries;

  final Map<String, NetworkCdnEntry> _cache = <String, NetworkCdnEntry>{};
  bool _cacheLoaded = false;
  bool _initialized = false;
  String? _currentFingerprint;
  bool _isOffline = false;
  StreamSubscription<List<ConnectivityResult>>? _connectivitySub;
  Timer? _connectivityDebounce;
  Dio? _probeDio;

  bool get autoSwitchEnabled =>
      _autoSwitchEnabledProvider?.call() ?? Pref.autoSwitchCdn;

  CDNService get _globalCdn =>
      _globalCdnProvider?.call() ?? VideoUtils.cdnService;

  int get _nowMs =>
      _nowMsProvider?.call() ?? DateTime.now().millisecondsSinceEpoch;

  String? get currentFingerprint => _currentFingerprint;

  bool get isOffline => _isOffline;

  String get currentFingerprintLabel => _isOffline
      ? '无网络'
      : (_currentFingerprint == null
            ? '当前网络'
            : formatFingerprintLabel(_currentFingerprint!));

  int get cachedNetworkCount {
    _ensureCacheLoaded();
    return _cache.length;
  }

  /// 启动时初始化：加载本地缓存并监听网络切换（不发任何外网请求）。
  Future<void> init() async {
    _ensureCacheLoaded();
    if (_initialized) return;
    _initialized = true;
    await refreshNetworkFingerprint();
    if (_networkSnapshotProvider == null) {
      try {
        _connectivitySub = Connectivity().onConnectivityChanged.listen((_) {
          _connectivityDebounce?.cancel();
          _connectivityDebounce = Timer(
            const Duration(milliseconds: 400),
            () => unawaited(refreshNetworkFingerprint()),
          );
        });
      } catch (e) {
        if (kDebugMode) {
          debugPrint('CdnFallbackService connectivity listen error: $e');
        }
      }
    }
  }

  /// 刷新当前网络指纹（纯本地，零位置权限）。
  Future<String?> refreshNetworkFingerprint() async {
    if (_networkSnapshotProvider case final provider?) {
      final snap = await provider();
      _currentFingerprint = snap.fingerprint;
      _isOffline = snap.isOffline;
      return _currentFingerprint;
    }

    try {
      final results = await Connectivity().checkConnectivity();
      final active = results
          .where((e) => e != ConnectivityResult.none)
          .toList(growable: false);
      if (active.isEmpty) {
        _isOffline = true;
        _currentFingerprint = null;
        return null;
      }
      _isOffline = false;
      String? lanIpv4;
      if (active.contains(ConnectivityResult.wifi) ||
          active.contains(ConnectivityResult.ethernet)) {
        lanIpv4 = await _detectLanIpv4();
      }
      _currentFingerprint = buildNetworkFingerprint(active, lanIpv4: lanIpv4);
      return _currentFingerprint;
    } catch (e) {
      if (kDebugMode) {
        debugPrint('CdnFallbackService fingerprint error: $e');
      }
      return _currentFingerprint;
    }
  }

  /// 根据连接类型集合与可选局域网 IPv4 生成稳定的零权限网络指纹。
  static String? buildNetworkFingerprint(
    List<ConnectivityResult> results, {
    String? lanIpv4,
  }) {
    final active = results
        .where((e) => e != ConnectivityResult.none)
        .toSet()
        .toList();
    if (active.isEmpty) return null;

    active.sort(
      (a, b) => (_connectivityOrder[a] ?? 50).compareTo(
        _connectivityOrder[b] ?? 50,
      ),
    );
    final base = active.map((e) => e.name).join('+');

    final hasLan = active.contains(ConnectivityResult.wifi) ||
        active.contains(ConnectivityResult.ethernet);
    if (hasLan && lanIpv4 != null) {
      final prefix = extractIpv4Slash24(lanIpv4);
      if (prefix != null) {
        return '$base:$prefix';
      }
    }
    return base;
  }

  /// 提取合法非回环/非链路本地 IPv4 的 /24 网段（如 192.168.31.105 -> 192.168.31）。
  static String? extractIpv4Slash24(String ip) {
    final parts = ip.trim().split('.');
    if (parts.length != 4) return null;
    final octets = <int>[];
    for (final p in parts) {
      final v = int.tryParse(p);
      if (v == null || v < 0 || v > 255) return null;
      octets.add(v);
    }
    if (octets[0] == 0 || octets[0] == 127) return null;
    if (octets[0] == 169 && octets[1] == 254) return null;
    return '${octets[0]}.${octets[1]}.${octets[2]}';
  }

  /// 将网络指纹格式化为人类可读标签。
  static String formatFingerprintLabel(String fingerprint) {
    final sepIndex = fingerprint.indexOf(':');
    final typePart = sepIndex == -1
        ? fingerprint
        : fingerprint.substring(0, sepIndex);
    final subnetPart = sepIndex == -1
        ? null
        : fingerprint.substring(sepIndex + 1);

    final labels = typePart.split('+').map((part) {
      return switch (part) {
        'wifi' => 'Wi-Fi',
        'mobile' => '移动网络',
        'ethernet' => '有线网络',
        'vpn' => 'VPN',
        'bluetooth' => '蓝牙网络',
        _ => part,
      };
    }).join(' + ');

    if (subnetPart != null && subnetPart.isNotEmpty) {
      return '$labels ($subnetPart)';
    }
    return labels;
  }

  static bool _isPrivateLanIpv4(String ip) {
    final parts = ip.split('.');
    if (parts.length != 4) return false;
    final a = int.tryParse(parts[0]);
    final b = int.tryParse(parts[1]);
    if (a == null || b == null) return false;
    if (a == 192 && b == 168) return true;
    if (a == 10) return true;
    if (a == 172 && b >= 16 && b <= 31) return true;
    return false;
  }

  static bool _isVpnInterfaceName(String name) {
    final lower = name.toLowerCase();
    return _vpnInterfacePrefixes.any(lower.startsWith);
  }

  Future<String?> _detectLanIpv4() async {
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      String? fallbackIp;
      for (final iface in interfaces) {
        final isVpnIface = _isVpnInterfaceName(iface.name);
        for (final addr in iface.addresses) {
          final ip = addr.address;
          if (extractIpv4Slash24(ip) == null) continue;
          if (!isVpnIface && _isPrivateLanIpv4(ip)) {
            return ip;
          }
          if (!isVpnIface) {
            fallbackIp ??= ip;
          }
        }
      }
      return fallbackIp;
    } catch (_) {
      return null;
    }
  }

  void _ensureCacheLoaded() {
    if (_cacheLoaded) return;
    _cacheLoaded = true;
    try {
      final raw = _cacheReader != null
          ? _cacheReader()
          : GStorage.localCache.get(LocalCacheKey.networkCdnCache)
              as Map<dynamic, dynamic>?;
      if (raw == null) return;
      for (final entry in raw.entries) {
        final fp = entry.key;
        final val = entry.value;
        if (fp is! String || fp.isEmpty || val is! Map) continue;
        final cdnName = val['cdn'];
        final ts = val['ts'];
        if (cdnName is! String) continue;
        final cdn = _tryParseCdn(cdnName);
        if (cdn == null) continue;
        _cache[fp] = NetworkCdnEntry(
          fingerprint: fp,
          cdn: cdn,
          updatedAtMs: ts is int ? ts : 0,
        );
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('CdnFallbackService load cache error: $e');
      }
    }
  }

  static CDNService? _tryParseCdn(String name) {
    for (final value in CDNService.values) {
      if (value.name == name) return value;
    }
    return null;
  }

  Future<void> _persistCache() async {
    final serialized = <String, dynamic>{
      for (final e in _cache.entries) e.key: e.value.toJson(),
    };
    try {
      if (_cacheWriter != null) {
        await _cacheWriter(serialized);
      } else {
        await GStorage.localCache.put(
          LocalCacheKey.networkCdnCache,
          serialized,
        );
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('CdnFallbackService persist cache error: $e');
      }
    }
  }

  /// 获取当前网络指纹命中的记忆 CDN（关闭开关或未命中返回 null）。
  CDNService? getPreferredCdnForCurrentNetwork() {
    if (!autoSwitchEnabled) return null;
    _ensureCacheLoaded();
    final fp = _currentFingerprint;
    if (fp == null) return null;
    final entry = _cache[fp];
    if (entry == null) return null;
    // 命中时刷新内存中的最近使用时间（不触发磁盘写）
    _cache[fp] = NetworkCdnEntry(
      fingerprint: fp,
      cdn: entry.cdn,
      updatedAtMs: _nowMs,
    );
    return entry.cdn;
  }

  /// 解析本次点播实际应使用的 CDN（开关开启时优先当前网络缓存，否则回退全局设置）。
  CDNService resolveEffectiveCdn() =>
      getPreferredCdnForCurrentNetwork() ?? _globalCdn;

  /// 记录当前网络环境的可用 CDN。
  /// - [overwrite] 为 false 时（正常起播）：仅在当前网络尚无记忆时写入；
  /// - [overwrite] 为 true 时（自动换线成功 / 用户手动切 CDN）：强制覆写。
  Future<void> recordSuccessForCurrentNetwork(
    CDNService cdn, {
    bool overwrite = false,
  }) async {
    _ensureCacheLoaded();
    var fp = _currentFingerprint;
    if (fp == null && !_isOffline) {
      fp = await refreshNetworkFingerprint();
    }
    if (fp == null) return;

    final existing = _cache[fp];
    if (!overwrite && existing != null) {
      return;
    }
    if (existing != null && existing.cdn == cdn && !overwrite) {
      return;
    }

    _cache[fp] = NetworkCdnEntry(
      fingerprint: fp,
      cdn: cdn,
      updatedAtMs: _nowMs,
    );

    if (_cache.length > _maxCacheEntries) {
      final sortedKeys = _cache.values.toList()
        ..sort((a, b) => a.updatedAtMs.compareTo(b.updatedAtMs));
      final overflow = _cache.length - _maxCacheEntries;
      for (int i = 0; i < overflow; i++) {
        _cache.remove(sortedKeys[i].fingerprint);
      }
    }

    await _persistCache();
  }

  /// 按时间倒序返回全部已记忆的网络 CDN 条目（供设置页展示与管理）。
  List<NetworkCdnEntry> getAllCachedEntries() {
    _ensureCacheLoaded();
    final list = _cache.values.toList()
      ..sort((a, b) => b.updatedAtMs.compareTo(a.updatedAtMs));
    return list;
  }

  /// 删除单条网络 CDN 记忆。
  Future<void> removeCacheEntry(String fingerprint) async {
    _ensureCacheLoaded();
    if (_cache.remove(fingerprint) != null) {
      await _persistCache();
    }
  }

  /// 清空全部网络 CDN 记忆。
  Future<void> clearAllCache() async {
    _ensureCacheLoaded();
    _cache.clear();
    await _persistCache();
  }

  /// 判断某 URL 是否属于合法 HTTP(S) 地址。
  static bool _isHttpUrl(String url) =>
      url.startsWith('https://') || url.startsWith('http://');

  static String? _extractHost(String url) =>
      Uri.tryParse(url)?.host.toLowerCase();

  static bool _hasAkamaiUrl(Iterable<String> playUrls) {
    final akamaiHost = CDNService.akamai.host?.toLowerCase();
    if (akamaiHost == null) return false;
    return playUrls.any((u) => _extractHost(u) == akamaiHost);
  }

  static CDNService _inferCdnFromUrl(String url, {required bool isFirst}) {
    final host = _extractHost(url);
    if (host != null) {
      for (final service in CDNService.values) {
        if (service.host != null && service.host!.toLowerCase() == host) {
          return service;
        }
      }
    }
    return isFirst ? CDNService.baseUrl : CDNService.backupUrl;
  }

  /// 构建 Stage 1（精选快探）候选列表：
  /// 优先本次 [playUrls] 里的其他原始 URL，再拼接精选 5 条主流线（跳过已失败与重复 host）。
  List<CdnProbeCandidate> buildStage1Candidates({
    required Iterable<String> playUrls,
    required CDNService failedCdn,
    Set<String> failedUrls = const <String>{},
    Set<String> failedHosts = const <String>{},
    bool respectDisableAudioCdn = false,
  }) {
    final urlList = playUrls.where(_isHttpUrl).toList(growable: false);
    if (urlList.isEmpty) return const <CdnProbeCandidate>[];

    final seenUrls = <String>{...failedUrls};
    final seenHosts = <String>{
      ...failedHosts.map((e) => e.toLowerCase()),
      if (failedCdn.host != null) failedCdn.host!.toLowerCase(),
    };

    final candidates = <CdnProbeCandidate>[];

    // 1. 优先加入 playUrls 中其他未失败的原始 URL（保留原始签名，避免跨节点 403）
    for (int i = 0; i < urlList.length; i++) {
      final rawUrl = urlList[i];
      final host = _extractHost(rawUrl);
      if (seenUrls.contains(rawUrl)) continue;
      if (host != null && seenHosts.contains(host)) continue;
      seenUrls.add(rawUrl);
      if (host != null) seenHosts.add(host);
      final inferred = _inferCdnFromUrl(rawUrl, isFirst: i == 0);
      candidates.add(
        CdnProbeCandidate(
          url: rawUrl,
          cdn: inferred,
          label: inferred.desc,
          isOriginalPlayUrl: true,
        ),
      );
    }

    // 2. 拼接 Stage 1 精选主流 CDN（排除刚失败的 CDN 与已覆盖 host）
    for (final service in stage1Services) {
      if (service == failedCdn) continue;
      final rewritten = VideoUtils.getCdnUrl(
        urlList,
        defaultCDNService: service,
        isAudio: respectDisableAudioCdn,
      );
      if (!_isHttpUrl(rewritten)) continue;
      final host = _extractHost(rewritten);
      if (seenUrls.contains(rewritten)) continue;
      if (host != null && seenHosts.contains(host)) continue;
      seenUrls.add(rewritten);
      if (host != null) seenHosts.add(host);
      candidates.add(
        CdnProbeCandidate(
          url: rewritten,
          cdn: service,
          label: service.desc,
        ),
      );
    }

    return candidates;
  }

  /// 构建 Stage 2（剩余全表兜底）候选列表：
  /// 遍历 [CDNService.values] 中未测过的剩余线路，排除失败项、已测项及无原始域名的 akamai。
  List<CdnProbeCandidate> buildStage2Candidates({
    required Iterable<String> playUrls,
    required CDNService failedCdn,
    required Set<CDNService> testedServices,
    required Set<String> testedUrls,
    required Set<String> testedHosts,
    bool respectDisableAudioCdn = false,
  }) {
    final urlList = playUrls.where(_isHttpUrl).toList(growable: false);
    if (urlList.isEmpty) return const <CdnProbeCandidate>[];

    final hasAkamai = _hasAkamaiUrl(urlList);
    final seenUrls = <String>{...testedUrls};
    final seenHosts = <String>{
      ...testedHosts.map((e) => e.toLowerCase()),
      if (failedCdn.host != null) failedCdn.host!.toLowerCase(),
    };

    final candidates = <CdnProbeCandidate>[];
    for (final service in CDNService.values) {
      if (service == failedCdn || testedServices.contains(service)) continue;
      if (service == CDNService.akamai && !hasAkamai) continue;
      final rewritten = VideoUtils.getCdnUrl(
        urlList,
        defaultCDNService: service,
        isAudio: respectDisableAudioCdn,
      );
      if (!_isHttpUrl(rewritten)) continue;
      final host = _extractHost(rewritten);
      if (seenUrls.contains(rewritten)) continue;
      if (host != null && seenHosts.contains(host)) continue;
      seenUrls.add(rewritten);
      if (host != null) seenHosts.add(host);
      candidates.add(
        CdnProbeCandidate(
          url: rewritten,
          cdn: service,
          label: service.desc,
        ),
      );
    }

    return candidates;
  }

  /// 执行两阶段并发 1KB 探活，优先返回最先跑通的可用线路。
  Future<CdnProbeOutcome> probeAvailableLine({
    required Iterable<String> playUrls,
    required CDNService failedCdn,
    Set<String> failedUrls = const <String>{},
    Set<String> failedHosts = const <String>{},
    bool respectDisableAudioCdn = false,
    CancelToken? cancelToken,
    void Function()? onStage2Start,
  }) async {
    if (cancelToken?.isCancelled == true) {
      return const CdnProbeCancelled();
    }

    await refreshNetworkFingerprint();
    if (cancelToken?.isCancelled == true) {
      return const CdnProbeCancelled();
    }
    if (_isOffline) {
      return const CdnProbeOffline();
    }

    final stage1 = buildStage1Candidates(
      playUrls: playUrls,
      failedCdn: failedCdn,
      failedUrls: failedUrls,
      failedHosts: failedHosts,
      respectDisableAudioCdn: respectDisableAudioCdn,
    );

    final testedServices = <CDNService>{failedCdn};
    final testedUrls = <String>{...failedUrls};
    final testedHosts = <String>{
      ...failedHosts.map((e) => e.toLowerCase()),
      if (failedCdn.host != null) failedCdn.host!.toLowerCase(),
    };

    bool sawAuthRejected = false;

    if (stage1.isNotEmpty) {
      final res1 = await _raceBatch(
        stage1,
        timeout: _stage1Timeout,
        externalCancel: cancelToken,
      );
      if (res1.cancelled) return const CdnProbeCancelled();
      if (res1.winner case final winner?) {
        return CdnProbeSuccess(winner, fromStage2: false);
      }
      if (res1.allAuthRejected) {
        return const CdnProbeAuthExpired();
      }
      sawAuthRejected |= res1.anyAuthRejected;

      for (final c in stage1) {
        testedServices.add(c.cdn);
        testedUrls.add(c.url);
        final h = _extractHost(c.url);
        if (h != null) testedHosts.add(h);
      }
    }

    if (cancelToken?.isCancelled == true) {
      return const CdnProbeCancelled();
    }

    final stage2 = buildStage2Candidates(
      playUrls: playUrls,
      failedCdn: failedCdn,
      testedServices: testedServices,
      testedUrls: testedUrls,
      testedHosts: testedHosts,
      respectDisableAudioCdn: respectDisableAudioCdn,
    );

    if (stage2.isEmpty) {
      return CdnProbeAllFailed(sawAuthRejected: sawAuthRejected);
    }

    onStage2Start?.call();

    for (int i = 0; i < stage2.length; i += _stage2Concurrency) {
      if (cancelToken?.isCancelled == true) {
        return const CdnProbeCancelled();
      }
      final end = (i + _stage2Concurrency).clamp(0, stage2.length);
      final batch = stage2.sublist(i, end);
      final res = await _raceBatch(
        batch,
        timeout: _stage2Timeout,
        externalCancel: cancelToken,
      );
      if (res.cancelled) return const CdnProbeCancelled();
      if (res.winner case final winner?) {
        return CdnProbeSuccess(winner, fromStage2: true);
      }
      sawAuthRejected |= res.anyAuthRejected;
    }

    return CdnProbeAllFailed(sawAuthRejected: sawAuthRejected);
  }

  Future<
      ({
        CdnProbeCandidate? winner,
        bool allAuthRejected,
        bool anyAuthRejected,
        bool cancelled,
      })> _raceBatch(
    List<CdnProbeCandidate> batch, {
    required Duration timeout,
    CancelToken? externalCancel,
  }) async {
    if (batch.isEmpty) {
      return (
        winner: null,
        allAuthRejected: false,
        anyAuthRejected: false,
        cancelled: false,
      );
    }

    final completer = Completer<CdnProbeCandidate?>();
    final tokens = List<CancelToken>.generate(batch.length, (_) => CancelToken());
    int completed = 0;
    int authRejectedCount = 0;
    bool cancelledByExternal = false;

    void cancelAllSiblings([int? skipIndex]) {
      for (int i = 0; i < tokens.length; i++) {
        if (i == skipIndex) continue;
        if (!tokens[i].isCancelled) {
          tokens[i].cancel('sibling_won_or_cancelled');
        }
      }
    }

    externalCancel?.whenCancel.then((_) {
      cancelledByExternal = true;
      cancelAllSiblings();
      if (!completer.isCompleted) {
        completer.complete(null);
      }
    });

    final probe = _probeFn ?? _defaultProbeUrl;

    for (int i = 0; i < batch.length; i++) {
      final candidate = batch[i];
      final token = tokens[i];
      unawaited(
        probe(candidate.url, timeout, token).then((status) {
          if (status == CdnSingleProbeStatus.ok) {
            if (!completer.isCompleted) {
              cancelAllSiblings(i);
              completer.complete(candidate);
            }
            return;
          }
          if (status == CdnSingleProbeStatus.authRejected) {
            authRejectedCount++;
          }
          completed++;
          if (completed == batch.length && !completer.isCompleted) {
            completer.complete(null);
          }
        }).catchError((_) {
          completed++;
          if (completed == batch.length && !completer.isCompleted) {
            completer.complete(null);
          }
        }),
      );
    }

    final winner = await completer.future;
    final cancelled = cancelledByExternal || externalCancel?.isCancelled == true;
    return (
      winner: cancelled ? null : winner,
      allAuthRejected: !cancelled &&
          winner == null &&
          authRejectedCount == batch.length,
      anyAuthRejected: authRejectedCount > 0,
      cancelled: cancelled,
    );
  }

  Dio _ensureProbeDio() {
    return _probeDio ??= Dio(
      BaseOptions(
        headers: const <String, String>{
          'user-agent': BrowserUa.pc,
          'referer': HttpString.baseUrl,
        },
        followRedirects: true,
        maxRedirects: 5,
        validateStatus: (_) => true,
      ),
    );
  }

  Future<CdnSingleProbeStatus> _defaultProbeUrl(
    String url,
    Duration timeout,
    CancelToken cancelToken,
  ) async {
    final dio = _ensureProbeDio();
    StreamSubscription<List<int>>? sub;
    try {
      final response = await dio
          .get<ResponseBody>(
            url,
            cancelToken: cancelToken,
            options: Options(
              responseType: ResponseType.stream,
              connectTimeout: timeout,
              receiveTimeout: timeout,
              sendTimeout: timeout,
              headers: const <String, String>{
                'range': 'bytes=0-1023',
              },
            ),
          )
          .timeout(timeout);

      final code = response.statusCode ?? 0;
      final stream = response.data?.stream;

      if (code == 200 || code == 206) {
        if (stream == null) {
          return CdnSingleProbeStatus.ok;
        }
        // 确认至少读到首个有效数据包即刻取消流，防止服务端忽略 Range 返回大文件
        final gotBytes = Completer<bool>();
        sub = stream.listen(
          (chunk) {
            if (chunk.isNotEmpty && !gotBytes.isCompleted) {
              gotBytes.complete(true);
            }
          },
          onError: (_) {
            if (!gotBytes.isCompleted) gotBytes.complete(false);
          },
          onDone: () {
            if (!gotBytes.isCompleted) gotBytes.complete(true);
          },
          cancelOnError: true,
        );
        final ok = await gotBytes.future.timeout(
          timeout,
          onTimeout: () => false,
        );
        unawaited(sub.cancel());
        return ok ? CdnSingleProbeStatus.ok : CdnSingleProbeStatus.failed;
      }

      if (stream != null) {
        unawaited(stream.listen((_) {}).cancel());
      }
      if (code == 403 || code == 404) {
        return CdnSingleProbeStatus.authRejected;
      }
      return CdnSingleProbeStatus.failed;
    } on DioException catch (e) {
      unawaited(sub?.cancel());
      if (CancelToken.isCancel(e) || cancelToken.isCancelled) {
        return CdnSingleProbeStatus.cancelled;
      }
      final code = e.response?.statusCode;
      if (code == 403 || code == 404) {
        return CdnSingleProbeStatus.authRejected;
      }
      return CdnSingleProbeStatus.failed;
    } on TimeoutException {
      unawaited(sub?.cancel());
      return CdnSingleProbeStatus.failed;
    } catch (_) {
      unawaited(sub?.cancel());
      return CdnSingleProbeStatus.failed;
    }
  }

  /// 从 libmpv 错误文本中提取打开失败的 https/http URL（若存在）。
  static String? extractFailedUrlFromError(String errorEvent) {
    final match = RegExp(r'https?://\S+').firstMatch(errorEvent);
    if (match == null) return null;
    var url = match.group(0)!;
    while (url.isNotEmpty &&
        (url.endsWith('.') ||
            url.endsWith(',') ||
            url.endsWith(')') ||
            url.endsWith('"') ||
            url.endsWith("'"))) {
      url = url.substring(0, url.length - 1);
    }
    return url.isEmpty ? null : url;
  }

  @visibleForTesting
  void disposeForTest() {
    _connectivityDebounce?.cancel();
    _connectivitySub?.cancel();
    _probeDio?.close(force: true);
    _probeDio = null;
  }
}
