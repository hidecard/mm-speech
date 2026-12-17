import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mm_speech/core/update_service.dart';

/// Trimmed fixture shaped like the GitHub "latest release" API reply.
Map<String, dynamic> releaseFixture({String tag = 'v99.0.0'}) => {
  'tag_name': tag,
  'name': 'Mm Speech $tag',
  'html_url': 'https://github.com/hidecard/mm-speech/releases/tag/$tag',
  'body': 'Faster dictation.\n\n- Fix A\n- Fix B',
  'assets': [
    {
      'name': 'mm-speech-$tag-android.apk',
      'browser_download_url':
          'https://github.com/hidecard/mm-speech/releases/download/$tag/mm-speech-$tag-android.apk',
      'size': 52428800,
    },
    {
      'name': 'mm-speech-$tag-windows.zip',
      'browser_download_url':
          'https://github.com/hidecard/mm-speech/releases/download/$tag/mm-speech-$tag-windows.zip',
      'size': 41943040,
    },
    {
      'name': 'mm-speech-$tag-linux.deb',
      'browser_download_url':
          'https://github.com/hidecard/mm-speech/releases/download/$tag/mm-speech-$tag-linux.deb',
      'size': 31457280,
    },
    {
      'name': 'mm-speech-$tag-macos.dmg',
      'browser_download_url':
          'https://github.com/hidecard/mm-speech/releases/download/$tag/mm-speech-$tag-macos.dmg',
      'size': 36700160,
    },
    {
      'name': 'SHA256SUMS.txt',
      'browser_download_url':
          'https://github.com/hidecard/mm-speech/releases/download/$tag/SHA256SUMS.txt',
      'size': 512,
    },
  ],
};

void main() {
  installTests();
  group('semver compare', () {
    test('newer patch is an update', () {
      expect(isNewerVersion('0.7.1', '0.7.0'), isTrue);
      expect(isNewerVersion('0.8.0', '0.7.9'), isTrue);
      expect(isNewerVersion('1.0.0', '0.99.99'), isTrue);
    });

    test('v prefix on either side', () {
      expect(isNewerVersion('v0.7.1', '0.7.0'), isTrue);
      expect(isNewerVersion('0.7.1', 'v0.7.0'), isTrue);
      expect(isNewerVersion('v0.7.0', 'v0.7.0'), isFalse);
    });

    test('equal and older are not updates', () {
      expect(isNewerVersion('0.7.0', '0.7.0'), isFalse);
      expect(isNewerVersion('0.6.9', '0.7.0'), isFalse);
      expect(isNewerVersion('v0.6.0', '0.7.0'), isFalse);
    });

    test('build metadata ignored, short versions padded', () {
      expect(isNewerVersion('0.7.0+10', '0.7.0+9'), isFalse);
      expect(isNewerVersion('0.8', '0.7.0'), isTrue);
    });

    test('prerelease ranks below its release', () {
      expect(isNewerVersion('0.8.0-beta.1', '0.7.0'), isTrue);
      expect(isNewerVersion('0.8.0-beta.1', '0.8.0'), isFalse);
      expect(isNewerVersion('0.8.0', '0.8.0-beta.1'), isTrue);
    });

    test('garbage never counts as an update', () {
      expect(isNewerVersion('latest', '0.7.0'), isFalse);
      expect(isNewerVersion('', '0.7.0'), isFalse);
      expect(isNewerVersion('0.7.1', 'unknown'), isFalse);
      expect(SemVer.tryParse('1.2.3.4'), isNull);
    });
  });

  group('release JSON parsing', () {
    test('parses tag, notes, url and assets from fixture', () {
      final release = ReleaseInfo.fromJson(releaseFixture());
      expect(release.tagName, 'v99.0.0');
      expect(release.version, '99.0.0');
      expect(release.notes, contains('Faster dictation'));
      expect(
        release.htmlUrl,
        'https://github.com/hidecard/mm-speech/releases/tag/v99.0.0',
      );
      expect(release.assets, hasLength(5));
      expect(release.assets.first.size, 52428800);
      expect(
        release.assets.first.downloadUrl,
        endsWith('mm-speech-v99.0.0-android.apk'),
      );
    });

    test('missing fields degrade to empty, not a crash', () {
      final release = ReleaseInfo.fromJson(const {});
      expect(release.tagName, '');
      expect(release.assets, isEmpty);
      expect(release.htmlUrl, kReleasesPageUrl);
    });
  });

  group('asset selection per platform', () {
    final assets = ReleaseInfo.fromJson(releaseFixture()).assets;

    test('picks apk / zip / deb / dmg respectively', () {
      expect(
        selectAsset(assets, UpdatePlatform.android)?.name,
        endsWith('-android.apk'),
      );
      expect(
        selectAsset(assets, UpdatePlatform.windows)?.name,
        endsWith('-windows.zip'),
      );
      expect(
        selectAsset(assets, UpdatePlatform.linux)?.name,
        endsWith('-linux.deb'),
      );
      expect(
        selectAsset(assets, UpdatePlatform.macos)?.name,
        endsWith('-macos.dmg'),
      );
    });

    test('unknown platform and missing asset return null', () {
      expect(selectAsset(assets, UpdatePlatform.other), isNull);
      expect(selectAsset(const [], UpdatePlatform.android), isNull);
    });

    test('prefers universal apk and skips debug builds', () {
      const split = [
        ReleaseAsset(
          name: 'app-arm64-v8a-release.apk',
          downloadUrl: 'https://example.invalid/arm64.apk',
          size: 1,
        ),
        ReleaseAsset(
          name: 'mm-speech-android-universal.apk',
          downloadUrl: 'https://example.invalid/universal.apk',
          size: 1,
        ),
        ReleaseAsset(
          name: 'mm-speech-windows-debug.zip',
          downloadUrl: 'https://example.invalid/debug.zip',
          size: 1,
        ),
        ReleaseAsset(
          name: 'mm-speech-windows.zip',
          downloadUrl: 'https://example.invalid/windows.zip',
          size: 1,
        ),
      ];
      expect(
        selectAsset(split, UpdatePlatform.android)?.name,
        'mm-speech-android-universal.apk',
      );
      expect(
        selectAsset(split, UpdatePlatform.windows)?.name,
        'mm-speech-windows.zip',
      );
    });
  });

  group('checkForUpdate with injected fetcher (no network)', () {
    late Directory tempDir;
    late File settingsFile;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('update_test');
      settingsFile = File('${tempDir.path}/update_settings.json');
    });

    tearDown(() async {
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    UpdateService serviceReturning(String body, {String current = '0.7.0'}) {
      return UpdateService(
        settingsFile: settingsFile,
        supportDir: tempDir,
        currentVersion: current,
        platform: UpdatePlatform.android,
        fetcher: (uri) async {
          expect(uri.toString(), kLatestReleaseApiUrl);
          return body;
        },
      );
    }

    test('newer release is returned', () async {
      final service = serviceReturning(jsonEncode(releaseFixture()));
      final release = await service.checkForUpdate();
      expect(release?.tagName, 'v99.0.0');
    });

    test('same or older release returns null', () async {
      expect(
        await serviceReturning(
          jsonEncode(releaseFixture(tag: 'v0.7.0')),
        ).checkForUpdate(),
        isNull,
      );
      expect(
        await serviceReturning(
          jsonEncode(releaseFixture(tag: 'v0.6.0')),
        ).checkForUpdate(),
        isNull,
      );
    });

    test('fetch failure and bad JSON are silent nulls', () async {
      final failing = UpdateService(
        settingsFile: settingsFile,
        supportDir: tempDir,
        platform: UpdatePlatform.android,
        fetcher: (uri) async => throw const SocketException('offline'),
      );
      expect(await failing.checkForUpdate(), isNull);
      expect(await serviceReturning('not json').checkForUpdate(), isNull);
    });

    test('opt-out persists and skips the fetch', () async {
      var fetched = false;
      final service = UpdateService(
        settingsFile: settingsFile,
        supportDir: tempDir,
        platform: UpdatePlatform.android,
        fetcher: (uri) async {
          fetched = true;
          return jsonEncode(releaseFixture());
        },
      );
      expect(await service.autoCheckEnabled(), isTrue);
      await service.setAutoCheckEnabled(false);
      expect(await service.autoCheckEnabled(), isFalse);
      expect(await service.checkForUpdate(), isNull);
      expect(fetched, isFalse);
      // Explicit manual check can still bypass the opt-out.
      expect(
        (await service.checkForUpdate(respectOptOut: false))?.tagName,
        'v99.0.0',
      );
    });
  });

  test('notes truncation', () {
    expect(truncateNotes('  short  '), 'short');
    final long = 'x' * 1000;
    final truncated = truncateNotes(long, maxChars: 100);
    expect(truncated.length, 101); // 100 chars + ellipsis
    expect(truncated, endsWith('…'));
  });
}

void installTests() {
  group('installDownloadedFile', () {
    test('injected launcher result passes through', () async {
      final dir = await Directory.systemTemp.createTemp('mm_update');
      addTearDown(() => dir.delete(recursive: true));
      final service = UpdateService(
        settingsFile: File('${dir.path}/settings.json'),
        supportDir: dir,
        platform: UpdatePlatform.android,
        installLauncher: (_) async => InstallResult.needsPermission,
      );
      expect(
        await service.installDownloadedFile(File('${dir.path}/x.apk')),
        InstallResult.needsPermission,
      );
      expect(
        await service.openDownloadedFile(File('${dir.path}/x.apk')),
        isFalse,
      );
    });

    test('formatAssetSize', () {
      expect(formatAssetSize(0), 'size unknown');
      expect(formatAssetSize(512 * 1024), '512 KB');
      expect(formatAssetSize(22700000), '21.6 MB');
    });
  });
}
