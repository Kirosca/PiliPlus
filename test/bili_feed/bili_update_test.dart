import 'package:PiliPlus/bili_feed/core/bili_update.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('BiliUpdate.compareVersionTags', () {
    test('compares core semver and custom -vN revisions numerically', () {
      expect(BiliUpdate.compareVersionTags('v2.2.2-v5', 'v2.2.2-v5'), 0);
      expect(BiliUpdate.compareVersionTags('V2.2.2-V5', 'v2.2.2-v5'), 0);
      expect(BiliUpdate.compareVersionTags('v2.2.2-v6', 'v2.2.2-v5'), greaterThan(0));
      expect(BiliUpdate.compareVersionTags('v2.2.2-v10', 'v2.2.2-v9'), greaterThan(0));
      expect(BiliUpdate.compareVersionTags('v2.2.2-v5.1', 'v2.2.2-v5'), greaterThan(0));
      expect(BiliUpdate.compareVersionTags('v2.2.3', 'v2.2.2-v99'), greaterThan(0));
      expect(BiliUpdate.compareVersionTags('v2.1.2-v4', 'v2.2.2-v5'), lessThan(0));
      expect(BiliUpdate.compareVersionTags('v2.2.2-v5', 'v2.2.2'), greaterThan(0));
    });

    test('handles prerelease vs stable and ignores android git hash suffix', () {
      expect(
        BiliUpdate.compareVersionTags('v2.2.2-v5', 'v2.2.2-v5-beta.2'),
        greaterThan(0),
      );
      expect(
        BiliUpdate.compareVersionTags('v2.2.2-v5-beta.10', 'v2.2.2-v5-beta.2'),
        greaterThan(0),
      );
      expect(
        BiliUpdate.compareVersionTags('2.2.2-a1b2c3d4e', '2.2.2'),
        0,
      );
      expect(BiliUpdate.compareVersionTags('SNAPSHOT', 'v2.2.2-v5'), isNull);
    });
  });

  group('BiliUpdate.hasNewerRelease', () {
    const baseTime = 1800000000;
    String isoAt(int unixSeconds) =>
        DateTime.fromMillisecondsSinceEpoch(unixSeconds * 1000, isUtc: true)
            .toIso8601String();

    test('Layer 1: same releaseTag never loops even if Release created hours later', () {
      final release = {
        'tag_name': 'v2.2.2-v5',
        'created_at': isoAt(baseTime + 3 * 3600),
      };
      expect(
        BiliUpdate.hasNewerRelease(
          release,
          currentReleaseTag: 'v2.2.2-v5',
          currentVersionName: '2.2.2-a1b2c3d4e',
          currentBuildTime: baseTime,
        ),
        isFalse,
      );
    });

    test('Layer 1: newer or older releaseTag decided strictly by version order', () {
      expect(
        BiliUpdate.hasNewerRelease(
          {'tag_name': 'v2.2.2-v6', 'created_at': isoAt(baseTime - 600)},
          currentReleaseTag: 'v2.2.2-v5',
          currentVersionName: '2.2.2',
          currentBuildTime: baseTime,
        ),
        isTrue,
      );
      expect(
        BiliUpdate.hasNewerRelease(
          {'tag_name': 'v2.2.2-v5', 'created_at': isoAt(baseTime + 86400)},
          currentReleaseTag: 'v2.2.2-v6',
          currentVersionName: '2.2.2',
          currentBuildTime: baseTime,
        ),
        isFalse,
      );
    });

    test('Layer 2: untagged build compares core version when cores differ', () {
      expect(
        BiliUpdate.hasNewerRelease(
          {'tag_name': 'v2.2.2-v5', 'created_at': isoAt(baseTime - 86400)},
          currentReleaseTag: '',
          currentVersionName: '2.1.2-a1b2c3d4e',
          currentBuildTime: baseTime,
        ),
        isTrue,
      );
      expect(
        BiliUpdate.hasNewerRelease(
          {'tag_name': 'v2.2.2-v5', 'created_at': isoAt(baseTime + 86400)},
          currentReleaseTag: '',
          currentVersionName: '2.3.0',
          currentBuildTime: baseTime,
        ),
        isFalse,
      );
    });

    test('Layer 3: untagged same-core build applies 30-min CI compile buffer', () {
      // 15 minutes compile-to-release lag -> NOT newer (prevents loop)
      expect(
        BiliUpdate.hasNewerRelease(
          {'tag_name': 'v2.2.2-v5', 'created_at': isoAt(baseTime + 15 * 60)},
          currentReleaseTag: '',
          currentVersionName: '2.2.2-a1b2c3d4e',
          currentBuildTime: baseTime,
        ),
        isFalse,
      );
      // 2 hours later -> genuinely newer release
      expect(
        BiliUpdate.hasNewerRelease(
          {'tag_name': 'v2.2.2-v6', 'created_at': isoAt(baseTime + 2 * 3600)},
          currentReleaseTag: '',
          currentVersionName: '2.2.2-a1b2c3d4e',
          currentBuildTime: baseTime,
        ),
        isTrue,
      );
    });

    test('handles missing or malformed created_at safely', () {
      expect(
        BiliUpdate.hasNewerRelease(
          {'tag_name': 'custom-tag', 'created_at': null},
          currentReleaseTag: '',
          currentVersionName: 'SNAPSHOT',
          currentBuildTime: baseTime,
        ),
        isFalse,
      );
      expect(
        BiliUpdate.hasNewerRelease(
          {'tag_name': 'custom-tag', 'published_at': isoAt(baseTime + 7200)},
          currentReleaseTag: '',
          currentVersionName: 'SNAPSHOT',
          currentBuildTime: baseTime,
        ),
        isTrue,
      );
    });
  });

  group('BiliUpdate download target & asset resolution', () {
    final fullRelease = {
      'tag_name': 'v2.2.2-v5',
      'assets': [
        {
          'name': 'PiliPick_android_armeabi-v7a.apk',
          'browser_download_url': 'https://example.com/android-v7a.apk',
        },
        {
          'name': 'PiliPick_android_arm64-v8a.apk',
          'browser_download_url': 'https://example.com/android-arm64.apk',
        },
        {
          'name': 'PiliPick_android_x86_64.apk',
          'browser_download_url': 'https://example.com/android-x64.apk',
        },
        {
          'name': 'PiliPick_windows_x64.zip',
          'browser_download_url': 'https://example.com/win.zip',
        },
        {
          'name': 'PiliPick_windows_x64.exe',
          'browser_download_url': 'https://example.com/win.exe',
        },
        {
          'name': 'PiliPick_linux_amd64.AppImage',
          'browser_download_url': 'https://example.com/linux.AppImage',
        },
        {
          'name': 'PiliPick_linux_amd64.deb',
          'browser_download_url': 'https://example.com/linux.deb',
        },
        {
          'name': 'PiliPick_linux_amd64.rpm',
          'browser_download_url': 'https://example.com/linux.rpm',
        },
        {
          'name': 'PiliPick_linux_amd64.tar.gz',
          'browser_download_url': 'https://example.com/linux.tar.gz',
        },
        {
          'name': 'PiliPick_macos_arm64.dmg',
          'browser_download_url': 'https://example.com/macos-arm64.dmg',
        },
        {
          'name': 'PiliPick_macos_x86_64.dmg',
          'browser_download_url': 'https://example.com/macos-x64.dmg',
        },
        {
          'name': 'PiliPick_ios.ipa',
          'browser_download_url': 'https://example.com/ios.ipa',
        },
      ],
    };

    test('Android matches highest-priority ABI and falls back safely', () {
      expect(
        BiliUpdate.resolveDownloadUrl(
          fullRelease,
          operatingSystem: 'android',
          androidSupportedAbis: const ['arm64-v8a', 'armeabi-v7a'],
        ),
        'https://example.com/android-arm64.apk',
      );
      expect(
        BiliUpdate.resolveDownloadUrl(
          fullRelease,
          operatingSystem: 'android',
          androidSupportedAbis: const ['armeabi-v7a'],
        ),
        'https://example.com/android-v7a.apk',
      );
      // Multiple ABI-specific APKs with unknown device ABI -> returns null (opens release page)
      expect(
        BiliUpdate.resolveDownloadUrl(
          fullRelease,
          operatingSystem: 'android',
          androidSupportedAbis: const [],
        ),
        isNull,
      );
      // Single universal APK fallback
      final universalRelease = {
        'assets': [
          {
            'name': 'app-release.apk',
            'browser_download_url': 'https://example.com/app-release.apk',
          },
        ],
      };
      expect(
        BiliUpdate.resolveDownloadUrl(
          universalRelease,
          operatingSystem: 'android',
          androidSupportedAbis: const ['arm64-v8a'],
        ),
        'https://example.com/app-release.apk',
      );
    });

    test('Windows exposes EXE and ZIP buttons and resolves each format', () {
      final targets = BiliUpdate.buildDownloadTargets(
        fullRelease,
        operatingSystem: 'windows',
      );
      expect(targets.map((t) => t.label).toList(), ['EXE 安装包', 'ZIP 便携版']);
      expect(
        BiliUpdate.resolveDownloadUrl(
          fullRelease,
          operatingSystem: 'windows',
          ext: '.exe',
        ),
        'https://example.com/win.exe',
      );
      expect(
        BiliUpdate.resolveDownloadUrl(
          fullRelease,
          operatingSystem: 'windows',
          ext: '.zip',
        ),
        'https://example.com/win.zip',
      );
    });

    test('Linux exposes 4 formats and matches AppImage case-insensitively', () {
      final targets = BiliUpdate.buildDownloadTargets(
        fullRelease,
        operatingSystem: 'linux',
      );
      expect(
        targets.map((t) => t.label).toList(),
        ['AppImage', 'DEB', 'RPM', 'tar.gz'],
      );
      expect(
        BiliUpdate.resolveDownloadUrl(
          fullRelease,
          operatingSystem: 'linux',
          ext: '.appimage',
        ),
        'https://example.com/linux.AppImage',
      );
      expect(
        BiliUpdate.resolveDownloadUrl(
          fullRelease,
          operatingSystem: 'linux',
          ext: '.deb',
        ),
        'https://example.com/linux.deb',
      );
      expect(
        BiliUpdate.resolveDownloadUrl(
          fullRelease,
          operatingSystem: 'linux',
          ext: '.rpm',
        ),
        'https://example.com/linux.rpm',
      );
      expect(
        BiliUpdate.resolveDownloadUrl(
          fullRelease,
          operatingSystem: 'linux',
          ext: '.tar.gz',
        ),
        'https://example.com/linux.tar.gz',
      );
    });

    test('macOS orders detected arch first and supports single universal DMG fallback', () {
      final armTargets = BiliUpdate.buildDownloadTargets(
        fullRelease,
        operatingSystem: 'macos',
        currentArch: 'arm64',
      );
      expect(armTargets.map((t) => t.label).toList(), ['Apple Silicon', 'Intel']);

      final intelTargets = BiliUpdate.buildDownloadTargets(
        fullRelease,
        operatingSystem: 'macos',
        currentArch: 'x86_64',
      );
      expect(intelTargets.map((t) => t.label).toList(), ['Intel', 'Apple Silicon']);

      expect(
        BiliUpdate.resolveDownloadUrl(
          fullRelease,
          operatingSystem: 'macos',
          ext: '.dmg',
          arch: 'arm64',
        ),
        'https://example.com/macos-arm64.dmg',
      );
      expect(
        BiliUpdate.resolveDownloadUrl(
          fullRelease,
          operatingSystem: 'macos',
          ext: '.dmg',
          arch: 'x86_64',
        ),
        'https://example.com/macos-x64.dmg',
      );

      final legacyMacRelease = {
        'assets': [
          {
            'name': 'PiliPlus_macos_2.2.2+1.dmg',
            'browser_download_url': 'https://example.com/legacy.dmg',
          },
        ],
      };
      expect(
        BiliUpdate.resolveDownloadUrl(
          legacyMacRelease,
          operatingSystem: 'macos',
          ext: '.dmg',
          arch: 'arm64',
        ),
        'https://example.com/legacy.dmg',
      );
    });

    test('detectCurrentArch parses Platform.version strings', () {
      expect(
        BiliUpdate.detectCurrentArch('3.7.0 (stable) on "macos_arm64"'),
        'arm64',
      );
      expect(
        BiliUpdate.detectCurrentArch('3.7.0 (stable) on "macos_x64"'),
        'x86_64',
      );
      expect(
        BiliUpdate.detectCurrentArch('3.7.0 (stable) on "windows_x64"'),
        'x86_64',
      );
    });
  });
}
