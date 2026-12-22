import 'dart:convert';

import 'package:PiliPlus/common/constants.dart';
import 'package:PiliPlus/common/widgets/pair.dart';
import 'package:PiliPlus/utils/device_utils.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:webdav_client/webdav_client.dart' as webdav;

typedef _WebDavConfig = ({
  String uri,
  String username,
  String password,
  String directory,
});

class WebDav {
  _WebDavConfig? _clientConfig;
  webdav.Client? _client;

  WebDav._internal();
  static final WebDav _instance = WebDav._internal();
  factory WebDav() => _instance;

  /// 跨端统一全量备份文件名（包含原版设置与全部定制配置）
  static const String unifiedFileName = 'piliplus_settings.json';

  /// 旧版按平台区分的备份文件名（恢复时自动向下兼容回退）
  static String legacyPlatformFileName() =>
      'piliplus_settings_${DeviceUtils.platformName}.json';

  _WebDavConfig _getConfig() {
    String directory = Pref.webdavDirectory;
    if (!directory.endsWith('/')) {
      directory += '/';
    }
    return (
      uri: Pref.webdavUri,
      username: Pref.webdavUsername,
      password: Pref.webdavPassword,
      directory: '$directory${Constants.appName}',
    );
  }

  Future<webdav.Client> _connect(
    _WebDavConfig config, {
    bool force = false,
  }) async {
    final cachedClient = _client;
    if (!force && cachedClient != null && _clientConfig == config) {
      return cachedClient;
    }

    final client =
        webdav.newClient(
            config.uri,
            user: config.username,
            password: config.password,
          )
          ..setHeaders({'accept-charset': 'utf-8'})
          ..setConnectTimeout(12000)
          ..setReceiveTimeout(12000)
          ..setSendTimeout(12000);

    await client.mkdirAll(config.directory);
    _clientConfig = config;
    _client = client;
    return client;
  }

  Future<Pair<bool, String?>> init() async {
    try {
      await _connect(_getConfig(), force: true);

      return Pair(first: true, second: null);
    } catch (e) {
      return Pair(first: false, second: e.toString());
    }
  }

  Future<void> backup() async {
    // Keep the payload bound to the same settings snapshot as the connection.
    final config = _getConfig();
    final data = GStorage.exportAllSettings();
    final webdav.Client client;
    try {
      client = await _connect(config);
    } catch (e) {
      SmartDialog.showToast('备份失败，请检查配置: $e');
      return;
    }
    try {
      final path = '${config.directory}/$unifiedFileName';
      final tmpPath = '$path.tmp';
      final payload = utf8.encode(data);
      // 先写临时文件再原子覆盖，避免「先删后写」在网络中断时清空云端唯一备份
      try {
        await client.write(tmpPath, payload);
        await client.rename(tmpPath, path, true);
      } catch (_) {
        // 部分 WebDAV 服务端不支持覆盖 rename，回退为直接 PUT 覆盖原文件（绝不先删原文件）
        try {
          await client.remove(tmpPath);
        } catch (_) {}
        await client.write(path, payload);
      }
      SmartDialog.showToast('备份成功');
    } catch (e) {
      SmartDialog.showToast('备份失败: $e');
    }
  }

  Future<void> restore() async {
    final config = _getConfig();
    final webdav.Client client;
    try {
      client = await _connect(config);
    } catch (e) {
      SmartDialog.showToast('恢复失败，请检查配置: $e');
      return;
    }
    try {
      final unifiedPath = '${config.directory}/$unifiedFileName';
      List<int> data;
      try {
        data = await client.read(unifiedPath);
      } catch (_) {
        // 向下兼容：若云端尚未生成统一跨端备份，则自动回退读取旧版平台备份文件
        final legacyPath = '${config.directory}/${legacyPlatformFileName()}';
        data = await client.read(legacyPath);
      }
      await GStorage.importAllSettings(utf8.decode(data));
      SmartDialog.showToast('恢复成功');
    } catch (e) {
      SmartDialog.showToast('恢复失败: $e');
    }
  }
}
