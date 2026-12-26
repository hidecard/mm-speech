/// In-app update check against GitHub Releases.
///
/// On launch (unless the user opted out) the app asks GitHub for the
/// latest release of hidecard/mm-speech and, if it is newer than this
/// build, offers to download the platform asset. Nothing is installed
/// silently: the user taps Download & Install, sees progress, and
/// the system installer opens (Android ACTION_VIEW via FileProvider;
/// desktop: OS opener on the downloaded zip/deb/dmg). Android
/// installs OVER the old version (same package + signature), so
/// models/history/settings are kept; the user still confirms in
/// the system dialog — silent overwrite is impossible sideloaded.
///
/// Privacy: the only request is a plain GET to api.github.com with a
/// User-Agent header. No telemetry, no identifiers, no account. Every
/// failure (offline, rate limit, malformed JSON) is silent — the app
/// is offline-first and an update check must never get in the way.
///
/// No new dependencies: pubspec has no http / shared_preferences /
/// package_info_plus / url_launcher, so this uses dart:io HttpClient,
/// a small JSON settings file in the app support directory (same
/// pattern as HistoryStore), and Process.start for desktop opening.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../ui/app_ui.dart';

/// Version of this build. Keep in sync with `version:` in pubspec.yaml
/// (package_info_plus is not a dependency, so this constant is the
/// source the update check compares against).
const String kCurrentVersion = '1.2.1';

const String kLatestReleaseApiUrl =
    'https://api.github.com/repos/hidecard/mm-speech/releases/latest';
const String kReleasesPageUrl =
    'https://github.com/hidecard/mm-speech/releases';

enum UpdatePlatform { android, windows, linux, macos, other }

/// Outcome of handing a downloaded update to the OS installer.
enum InstallResult {
  /// System installer / opener started; user confirms there.
  started,

  /// Android: "install unknown apps" not yet granted for Mm Speech;
  /// the settings page was opened. Tap Install again after allowing.
  needsPermission,

  /// Could not start anything; caller shows the saved path.
  failed,
}

/// Launches the platform installer for [file]. Injectable for tests.
typedef InstallLauncher = Future<InstallResult> Function(File file);

const MethodChannel _updateChannel = MethodChannel(
  'com.hidecard.mm_speech/update',
);

/// Android: ACTION_VIEW install intent via MainActivity/FileProvider.
Future<InstallResult> _androidInstall(File file) async {
  try {
    final result = await _updateChannel.invokeMethod<String>('installApk', {
      'path': file.path,
    });
    return switch (result) {
      'started' => InstallResult.started,
      'needs_permission' => InstallResult.needsPermission,
      _ => InstallResult.failed,
    };
  } catch (_) {
    return InstallResult.failed;
  }
}

/// Human size for the dialog, e.g. `21.7 MB`.
String formatAssetSize(int bytes) {
  if (bytes <= 0) return 'size unknown';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}

UpdatePlatform currentUpdatePlatform() {
  try {
    if (Platform.isAndroid) return UpdatePlatform.android;
    if (Platform.isWindows) return UpdatePlatform.windows;
    if (Platform.isLinux) return UpdatePlatform.linux;
    if (Platform.isMacOS) return UpdatePlatform.macos;
  } catch (_) {
    // Non-IO platform (web/tests without dart:io support): no asset.
  }
  return UpdatePlatform.other;
}

/// Minimal semantic version: major.minor.patch with optional
/// prerelease. Build metadata (`+9`) is ignored, a leading `v` is
/// accepted, missing minor/patch default to 0.
class SemVer implements Comparable<SemVer> {
  const SemVer(this.major, this.minor, this.patch, [this.prerelease = '']);

  final int major;
  final int minor;
  final int patch;
  final String prerelease;

  static SemVer? tryParse(String raw) {
    var text = raw.trim();
    if (text.startsWith('v') || text.startsWith('V')) {
      text = text.substring(1);
    }
    final plus = text.indexOf('+');
    if (plus >= 0) text = text.substring(0, plus);
    var prerelease = '';
    final dash = text.indexOf('-');
    if (dash >= 0) {
      prerelease = text.substring(dash + 1);
      text = text.substring(0, dash);
    }
    final parts = text.split('.');
    if (parts.isEmpty || parts.length > 3) return null;
    final numbers = <int>[];
    for (final part in parts) {
      final value = int.tryParse(part);
      if (value == null || value < 0) return null;
      numbers.add(value);
    }
    while (numbers.length < 3) {
      numbers.add(0);
    }
    return SemVer(numbers[0], numbers[1], numbers[2], prerelease);
  }

  @override
  int compareTo(SemVer other) {
    if (major != other.major) return major.compareTo(other.major);
    if (minor != other.minor) return minor.compareTo(other.minor);
    if (patch != other.patch) return patch.compareTo(other.patch);
    // A release outranks its own prereleases (1.0.0 > 1.0.0-beta).
    if (prerelease.isEmpty && other.prerelease.isEmpty) return 0;
    if (prerelease.isEmpty) return 1;
    if (other.prerelease.isEmpty) return -1;
    final mine = prerelease.split('.');
    final theirs = other.prerelease.split('.');
    for (var i = 0; i < mine.length && i < theirs.length; i++) {
      final a = mine[i];
      final b = theirs[i];
      if (a == b) continue;
      final aNum = int.tryParse(a);
      final bNum = int.tryParse(b);
      if (aNum != null && bNum != null) return aNum.compareTo(bNum);
      if (aNum != null) return -1; // numeric < alphanumeric
      if (bNum != null) return 1;
      return a.compareTo(b);
    }
    return mine.length.compareTo(theirs.length);
  }

  @override
  String toString() =>
      '$major.$minor.$patch${prerelease.isEmpty ? '' : '-$prerelease'}';
}

/// True only when [latest] parses and is strictly newer than
/// [current]. Unparseable input is never an update.
bool isNewerVersion(String latest, String current) {
  final latestVer = SemVer.tryParse(latest);
  final currentVer = SemVer.tryParse(current);
  if (latestVer == null || currentVer == null) return false;
  return latestVer.compareTo(currentVer) > 0;
}

class ReleaseAsset {
  const ReleaseAsset({
    required this.name,
    required this.downloadUrl,
    required this.size,
  });

  final String name;
  final String downloadUrl;
  final int size;

  factory ReleaseAsset.fromJson(Map<String, dynamic> json) => ReleaseAsset(
    name: json['name'] is String ? json['name'] as String : '',
    downloadUrl: json['browser_download_url'] is String
        ? json['browser_download_url'] as String
        : '',
    size: json['size'] is num ? (json['size'] as num).toInt() : 0,
  );
}

class ReleaseInfo {
  const ReleaseInfo({
    required this.tagName,
    required this.name,
    required this.notes,
    required this.htmlUrl,
    required this.assets,
  });

  final String tagName;
  final String name;
  final String notes;
  final String htmlUrl;
  final List<ReleaseAsset> assets;

  /// Tag without the leading `v`, for display and comparison.
  String get version => tagName.startsWith('v') || tagName.startsWith('V')
      ? tagName.substring(1)
      : tagName;

  factory ReleaseInfo.fromJson(Map<String, dynamic> json) {
    final rawAssets = json['assets'];
    String strOr(Object? v, String fallback) => v is String ? v : fallback;
    return ReleaseInfo(
      tagName: strOr(json['tag_name'], ''),
      name: strOr(json['name'], ''),
      notes: strOr(json['body'], ''),
      htmlUrl: strOr(json['html_url'], kReleasesPageUrl),
      assets: [
        if (rawAssets is List)
          for (final asset in rawAssets)
            if (asset is Map<String, dynamic>) ReleaseAsset.fromJson(asset),
      ],
    );
  }
}

/// Pick the downloadable asset for [platform] from a release's assets:
/// Android `.apk`, Windows `.zip`, Linux `.deb`, macOS `.dmg`. When
/// several match, prefer a name mentioning the platform (and, on
/// Android, a universal APK over a per-ABI split). Checksum/signature
/// sidecars never match because their extension differs.
ReleaseAsset? selectAsset(List<ReleaseAsset> assets, UpdatePlatform platform) {
  final extension = switch (platform) {
    UpdatePlatform.android => '.apk',
    UpdatePlatform.windows => '.zip',
    UpdatePlatform.linux => '.deb',
    UpdatePlatform.macos => '.dmg',
    UpdatePlatform.other => null,
  };
  if (extension == null) return null;
  final matches = [
    for (final asset in assets)
      if (asset.downloadUrl.isNotEmpty &&
          asset.name.toLowerCase().endsWith(extension))
        asset,
  ];
  if (matches.isEmpty) return null;
  if (matches.length == 1) return matches.single;

  int score(ReleaseAsset asset) {
    final name = asset.name.toLowerCase();
    var value = 0;
    if (name.contains(platform.name)) value += 2;
    if (platform == UpdatePlatform.android && name.contains('universal')) {
      value += 4;
    }
    if (name.contains('debug') || name.contains('symbols')) value -= 4;
    return value;
  }

  matches.sort((a, b) => score(b).compareTo(score(a)));
  return matches.first;
}

/// Release notes trimmed for the dialog; the full text stays on the
/// release page.
String truncateNotes(String notes, {int maxChars = 600}) {
  final text = notes.trim();
  if (maxChars < 1) return text.isEmpty ? '' : '…';
  if (text.length <= maxChars) return text;
  var cut = maxChars;
  final unit = text.codeUnitAt(cut - 1);
  if (unit >= 0xD800 && unit <= 0xDBFF) cut--; // keep surrogate pairs
  return '${text.substring(0, cut).trimRight()}…';
}

/// Fetches a URL body as text. Injectable so tests never touch the
/// network.
typedef ReleaseFetcher = Future<String> Function(Uri uri);

Future<String> _defaultFetcher(Uri uri) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  try {
    final request = await client.getUrl(uri);
    request.headers.set(
      HttpHeaders.userAgentHeader,
      'MmSpeech/$kCurrentVersion (+https://github.com/hidecard/mm-speech)',
    );
    request.headers.set(
      HttpHeaders.acceptHeader,
      'application/vnd.github+json',
    );
    final response = await request.close().timeout(const Duration(seconds: 15));
    if (response.statusCode != HttpStatus.ok) {
      await response.drain<void>();
      throw HttpException(
        'GitHub API returned ${response.statusCode}',
        uri: uri,
      );
    }
    return await response.transform(utf8.decoder).join();
  } finally {
    client.close(force: true);
  }
}

class UpdateService {
  UpdateService({
    required this.settingsFile,
    required this.supportDir,
    ReleaseFetcher? fetcher,
    this.currentVersion = kCurrentVersion,
    UpdatePlatform? platform,
    InstallLauncher? installLauncher,
  }) : _fetcher = fetcher ?? _defaultFetcher,
       _installLauncher = installLauncher,
       platform = platform ?? currentUpdatePlatform();

  /// JSON file holding `{"autoCheck": bool}` in the app support dir.
  final File settingsFile;
  final Directory supportDir;
  final String currentVersion;
  final UpdatePlatform platform;
  final ReleaseFetcher _fetcher;
  final InstallLauncher? _installLauncher;

  Future<bool> autoCheckEnabled() async {
    try {
      if (!await settingsFile.exists()) return true;
      final decoded = jsonDecode(await settingsFile.readAsString());
      if (decoded is Map<String, dynamic>) {
        return decoded['autoCheck'] as bool? ?? true;
      }
    } catch (_) {
      // Corrupt settings read as the default (check enabled) rather
      // than crashing startup, same policy as HistoryStore.
    }
    return true;
  }

  Future<void> setAutoCheckEnabled(bool enabled) async {
    try {
      await settingsFile.parent.create(recursive: true);
      await settingsFile.writeAsString(
        jsonEncode({'autoCheck': enabled}),
        flush: true,
      );
    } catch (_) {
      // Best effort: failing to persist must not break the dialog.
    }
  }

  /// Returns the latest release when it is newer than this build, or
  /// null when up to date, opted out, or anything went wrong. Never
  /// throws — update checks are silent by design.
  Future<ReleaseInfo?> checkForUpdate({bool respectOptOut = true}) async {
    try {
      if (respectOptOut && !await autoCheckEnabled()) return null;
      final body = await _fetcher(Uri.parse(kLatestReleaseApiUrl));
      final decoded = jsonDecode(body);
      if (decoded is! Map<String, dynamic>) return null;
      final release = ReleaseInfo.fromJson(decoded);
      if (!isNewerVersion(release.tagName, currentVersion)) return null;
      return release;
    } catch (_) {
      return null;
    }
  }

  /// Where a downloaded update lands: the OS Downloads folder when
  /// path_provider exposes one, else an `updates/` folder under the
  /// app support dir (Android external-files dir first, so the APK is
  /// reachable from a file manager).
  Future<Directory> resolveDownloadDir() async {
    try {
      if (platform == UpdatePlatform.android) {
        final external = await getExternalStorageDirectory();
        if (external != null) {
          return Directory('${external.path}/updates')
            ..createSync(recursive: true);
        }
      } else {
        final downloads = await getDownloadsDirectory();
        if (downloads != null) return downloads;
      }
    } catch (_) {
      // Fall through to the support-dir folder.
    }
    return Directory('${supportDir.path}/updates')..createSync(recursive: true);
  }

  /// Downloads [asset] into [destDir] with progress in 0..1 (null
  /// fraction when the size is unknown). Writes to a `.part` file and
  /// renames on success so a half-download never looks installable.
  Future<File> downloadAsset(
    ReleaseAsset asset,
    Directory destDir, {
    void Function(double? fraction)? onProgress,
  }) async {
    // The asset name/URL come from a network JSON document: a name
    // like "../evil.apk" must never write outside destDir, and the
    // download must stay on GitHub over https.
    final safeName = asset.name.split(RegExp(r'[/\\]')).last;
    if (safeName.isEmpty ||
        safeName == '.' ||
        safeName == '..' ||
        safeName != asset.name) {
      throw ArgumentError.value(asset.name, 'asset.name', 'unsafe file name');
    }
    final uri = Uri.tryParse(asset.downloadUrl);
    final host = uri?.host.toLowerCase() ?? '';
    if (uri == null ||
        uri.scheme != 'https' ||
        !(host == 'github.com' || host.endsWith('.githubusercontent.com'))) {
      throw ArgumentError.value(
        asset.downloadUrl,
        'asset.downloadUrl',
        'not a GitHub https URL',
      );
    }
    await destDir.create(recursive: true);
    final target = File('${destDir.path}/$safeName');
    final partial = File('${target.path}.part');
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15);
    try {
      final request = await client.getUrl(Uri.parse(asset.downloadUrl));
      request.headers.set(
        HttpHeaders.userAgentHeader,
        'MmSpeech/$kCurrentVersion (+https://github.com/hidecard/mm-speech)',
      );
      final response = await request.close();
      if (response.statusCode != HttpStatus.ok) {
        await response.drain<void>();
        throw HttpException(
          'Download returned ${response.statusCode}',
          uri: Uri.parse(asset.downloadUrl),
        );
      }
      final total = response.contentLength > 0
          ? response.contentLength
          : asset.size;
      var received = 0;
      // Hard cap even when the size is unknown, so a broken/hostile
      // response cannot fill the disk.
      const maxBytes = 512 * 1024 * 1024;
      final sink = partial.openWrite();
      try {
        await for (final chunk in response) {
          if (received + chunk.length > maxBytes ||
              (total > 0 && received + chunk.length > total)) {
            throw HttpException('Update download exceeded expected size');
          }
          sink.add(chunk);
          received += chunk.length;
          onProgress?.call(total > 0 ? received / total : null);
        }
        await sink.flush();
      } finally {
        await sink.close();
      }
      if (asset.size > 0 && received != asset.size) {
        throw HttpException(
          'Update download incomplete ($received of ${asset.size} bytes)',
        );
      }
      if (await target.exists()) await target.delete();
      return await partial.rename(target.path);
    } catch (_) {
      try {
        if (await partial.exists()) await partial.delete();
      } catch (_) {}
      rethrow;
    } finally {
      client.close(force: true);
    }
  }

  /// Starts installing [file]: Android system installer intent
  /// (overwrite, data kept, user confirms), desktop OS opener on
  /// the zip/deb/dmg (safe: never extracts/replaces in place).
  Future<InstallResult> installDownloadedFile(File file) async {
    if (_installLauncher != null) return _installLauncher(file);
    if (platform == UpdatePlatform.android) return _androidInstall(file);
    return await _openWithOs(file.path)
        ? InstallResult.started
        : InstallResult.failed;
  }

  /// Back-compat boolean wrapper.
  Future<bool> openDownloadedFile(File file) async =>
      await installDownloadedFile(file) == InstallResult.started;

  /// Opens a web page (the release page) on desktop; false elsewhere.
  Future<bool> openReleasePage(String url) => _openWithOs(url);

  Future<bool> _openWithOs(String target) async {
    final command = switch (platform) {
      UpdatePlatform.linux => 'xdg-open',
      UpdatePlatform.macos => 'open',
      UpdatePlatform.windows => 'explorer',
      UpdatePlatform.android || UpdatePlatform.other => null,
    };
    if (command == null) return false;
    try {
      await Process.start(command, [target]);
      return true;
    } catch (_) {
      return false;
    }
  }
}

/// Shows the update dialog for [release]. The user can download now,
/// dismiss, or tick "Don't check automatically" (persisted at once).
/// No silent install on any platform.
Future<void> showUpdateDialog(
  BuildContext context, {
  required UpdateService service,
  required ReleaseInfo release,
}) {
  return showDialog<void>(
    context: context,
    builder: (context) => _UpdateDialog(service: service, release: release),
  );
}

class _UpdateDialog extends StatefulWidget {
  const _UpdateDialog({required this.service, required this.release});

  final UpdateService service;
  final ReleaseInfo release;

  @override
  State<_UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<_UpdateDialog> {
  bool _dontCheckAgain = false;
  bool _downloading = false;
  double? _progress;
  String? _status;
  File? _downloaded;

  ReleaseAsset? get _asset =>
      selectAsset(widget.release.assets, widget.service.platform);

  Future<void> _download() async {
    final asset = _asset;
    if (asset == null) return;
    setState(() {
      _downloading = true;
      _progress = null;
      _status = null;
    });
    try {
      final dir = await widget.service.resolveDownloadDir();
      final file = await widget.service.downloadAsset(
        asset,
        dir,
        onProgress: (fraction) {
          if (mounted) setState(() => _progress = fraction);
        },
      );
      if (!mounted) return;
      final result = await widget.service.installDownloadedFile(file);
      if (!mounted) return;
      setState(() {
        _downloading = false;
        _downloaded = file;
        _status = _installStatus(result, file);
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _downloading = false;
        _status =
            'Download failed (connection?). You can retry, or get '
            'the update from the release page:\n'
            '${widget.release.htmlUrl}';
      });
    }
  }

  String _installStatus(InstallResult result, File file) => switch (result) {
    InstallResult.started =>
      'Installer opened. Confirm there to finish — it installs '
          'over the current version, so your models, history '
          'and settings are kept. No need to uninstall.',
    InstallResult.needsPermission =>
      'Android needs permission to install updates from Mm '
          'Speech. Allow "install unknown apps" on the settings '
          'page that opened, come back, and tap Install.',
    InstallResult.failed =>
      'Downloaded to:\n${file.path}\n\n'
          'Could not open the installer automatically. Tap '
          'Install to retry, open that file from your file '
          'manager, or use the release page:\n'
          '${widget.release.htmlUrl}',
  };

  Future<void> _installAgain() async {
    final file = _downloaded;
    if (file == null) return;
    final result = await widget.service.installDownloadedFile(file);
    if (!mounted) return;
    setState(() => _status = _installStatus(result, file));
  }

  @override
  Widget build(BuildContext context) {
    final release = widget.release;
    final asset = _asset;
    final notes = truncateNotes(release.notes);
    return AlertDialog(
      title: Text('Update available: ${release.tagName}'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'You have ${widget.service.currentVersion}. '
              'A newer Mm Speech is on GitHub Releases.'
              '${asset == null ? '' : ' Download size: '
                        '${formatAssetSize(asset.size)}.'}',
            ),
            const SizedBox(height: 8),
            const Text(
              'Installs over the current version — models, history '
              'and settings are kept. You confirm in the system '
              'installer; nothing installs silently.',
            ),
            if (notes.isNotEmpty) ...[
              const SizedBox(height: 12),
              SelectableText(notes),
            ],
            if (asset == null) ...[
              const SizedBox(height: 12),
              SelectableText(
                'No download for this platform was attached to the '
                'release. See the release page:\n${release.htmlUrl}',
              ),
            ],
            if (_downloading) ...[
              const SizedBox(height: 16),
              FriendlyLinearProgress(value: _progress, showPercent: true),
              const SizedBox(height: 8),
              Text(
                _progress == null
                    ? 'Downloading ${asset?.name ?? ''}…'
                    : 'Downloading ${asset?.name ?? ''} — '
                          '${(_progress! * 100).round()}%',
              ),
            ],
            if (_status != null) ...[
              const SizedBox(height: 12),
              SelectableText(_status!),
            ],
            const SizedBox(height: 8),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: const Text("Don't check automatically"),
              value: _dontCheckAgain,
              onChanged: (value) {
                final dontCheck = value ?? false;
                setState(() => _dontCheckAgain = dontCheck);
                widget.service.setAutoCheckEnabled(!dontCheck);
              },
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _downloading ? null : () => Navigator.of(context).pop(),
          child: Text(_downloaded == null ? 'Later' : 'Close'),
        ),
        if (asset != null && _downloaded == null)
          FilledButton(
            onPressed: _downloading ? null : _download,
            child: const Text('Download & Install'),
          ),
        if (_downloaded != null)
          FilledButton(
            onPressed: _downloading ? null : _installAgain,
            child: const Text('Install'),
          ),
      ],
    );
  }
}
