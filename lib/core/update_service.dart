/// In-app update check against GitHub Releases.
///
/// On launch (unless the user opted out) the app asks GitHub for the
/// latest release of hidecard/mm-speech and, if it is newer than this
/// build, offers to download the platform asset. Nothing is installed
/// silently: the user taps Download, sees progress, and then opens the
/// downloaded file themselves (desktop: we hand it to the OS opener;
/// Android: no installer-intent plugin is bundled, so we show the
/// saved path and the release page URL instead of pretending).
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
import 'package:path_provider/path_provider.dart';

/// Version of this build. Keep in sync with `version:` in pubspec.yaml
/// (package_info_plus is not a dependency, so this constant is the
/// source the update check compares against).
const String kCurrentVersion = '0.11.0';

const String kLatestReleaseApiUrl =
    'https://api.github.com/repos/hidecard/mm-speech/releases/latest';
const String kReleasesPageUrl =
    'https://github.com/hidecard/mm-speech/releases';

enum UpdatePlatform { android, windows, linux, macos, other }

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
    name: json['name'] as String? ?? '',
    downloadUrl: json['browser_download_url'] as String? ?? '',
    size: (json['size'] as num?)?.toInt() ?? 0,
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
    return ReleaseInfo(
      tagName: json['tag_name'] as String? ?? '',
      name: json['name'] as String? ?? '',
      notes: json['body'] as String? ?? '',
      htmlUrl: json['html_url'] as String? ?? kReleasesPageUrl,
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
  if (text.length <= maxChars) return text;
  return '${text.substring(0, maxChars).trimRight()}…';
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
  }) : _fetcher = fetcher ?? _defaultFetcher,
       platform = platform ?? currentUpdatePlatform();

  /// JSON file holding `{"autoCheck": bool}` in the app support dir.
  final File settingsFile;
  final Directory supportDir;
  final String currentVersion;
  final UpdatePlatform platform;
  final ReleaseFetcher _fetcher;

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
    await destDir.create(recursive: true);
    final target = File('${destDir.path}/${asset.name}');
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
      final sink = partial.openWrite();
      try {
        await for (final chunk in response) {
          sink.add(chunk);
          received += chunk.length;
          onProgress?.call(total > 0 ? received / total : null);
        }
        await sink.flush();
      } finally {
        await sink.close();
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

  /// Hands [file] to the OS opener on desktop (xdg-open / open /
  /// explorer). Returns false on Android/other, where no plugin is
  /// bundled to fire an install intent — the caller then shows the
  /// saved path honestly instead of claiming an install started.
  Future<bool> openDownloadedFile(File file) => _openWithOs(file.path);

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
      final opened = await widget.service.openDownloadedFile(file);
      if (!mounted) return;
      setState(() {
        _downloading = false;
        _downloaded = file;
        _status = opened
            ? 'Downloaded to ${file.path} and handed to your system '
                  'to open. Follow its prompts to finish updating.'
            : 'Downloaded to:\n${file.path}\n\n'
                  'Mm Speech cannot start the installer itself on this '
                  'platform. Open that file from your file manager to '
                  'install, or get it from the release page:\n'
                  '${widget.release.htmlUrl}';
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
              'A newer Mm Speech is on GitHub Releases.',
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
              LinearProgressIndicator(value: _progress),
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
            child: const Text('Download'),
          ),
      ],
    );
  }
}
