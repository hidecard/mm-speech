/// Remote model catalog (v0.11.0): fetch, validate, cache and merge
/// `models/catalog.json` from this repo over the bundled catalog, so
/// new/fixed packs can reach installed apps without an app release
/// (design: docs/MODEL-UPDATES.md section 5).
///
/// Trust boundary, stated plainly: the catalog carries the SHA-256s,
/// so whoever controls the catalog controls what the app downloads.
/// Protection in v1 is HTTPS + GitHub account security, plus the
/// client-side validation here: schema version, monotonic
/// `catalogVersion` (downgrade/replay rejection), download-host
/// allowlist, 64-hex SHA-256, positive size, unique well-formed ids.
/// Nothing ever auto-downloads a pack; an accepted catalog only
/// changes what the Models screen offers. Every failure (offline,
/// timeout, invalid JSON, downgrade) falls back to the last cached
/// catalog, or the bundled one — the Models screen never blocks on
/// the network and never claims "up to date" after a failed check.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'model_catalog.dart';
import 'update_service.dart' show kCurrentVersion;

/// Published catalog location (raw file on `main`; git history is
/// the audit trail and rollback).
const String kRemoteCatalogUrl =
    'https://raw.githubusercontent.com/hidecard/mm-speech/main/models/catalog.json';

/// The only catalog schema this build understands.
const int kRemoteCatalogSchemaVersion = 1;

/// Hard cap on a catalog download; the real file is a few KB.
const int kRemoteCatalogMaxBytes = 2 * 1024 * 1024;

/// A validated remote catalog document.
class RemoteCatalog {
  const RemoteCatalog({
    required this.schemaVersion,
    required this.catalogVersion,
    required this.generatedAt,
    required this.packs,
  });

  final int schemaVersion;

  /// Monotonic publish counter, bumped on every publish.
  final int catalogVersion;

  /// Publisher timestamp string from the document (may be empty).
  final String generatedAt;

  final List<ModelPack> packs;

  Map<String, dynamic> toJson() => {
    'schemaVersion': schemaVersion,
    'catalogVersion': catalogVersion,
    'generatedAt': generatedAt,
    'packs': [for (final pack in packs) pack.toJson()],
  };
}

/// Where the catalog currently in use came from, for honest UI
/// provenance ("Model catalog v2 · checked …" vs "Offline — showing
/// cached catalog v2 from …" vs "Bundled catalog v2").
enum CatalogSource { bundled, cache, remote }

class CatalogProvenance {
  const CatalogProvenance({
    required this.source,
    required this.catalogVersion,
    this.checkedAt,
    this.note,
  });

  final CatalogSource source;
  final int catalogVersion;

  /// When the remote catalog was fetched (cache/remote only).
  final DateTime? checkedAt;

  /// Extra honesty note, e.g. why a check fell back.
  final String? note;

  String get label {
    final when = checkedAt == null
        ? ''
        : ' · ${checkedAt!.toIso8601String().split('T').first}';
    final base = switch (source) {
      CatalogSource.bundled => 'Bundled model catalog v$catalogVersion',
      CatalogSource.cache =>
        'Offline — showing cached model catalog v$catalogVersion$when',
      CatalogSource.remote => 'Model catalog v$catalogVersion · checked$when',
    };
    return note == null || note!.isEmpty ? base : '$base ($note)';
  }
}

/// Outcome of one catalog check/load: the merged catalog to use and
/// where it came from. [error] is set when a fetch/validation failed
/// and a fallback is in use; it is a note for the UI, never thrown.
class CatalogResult {
  const CatalogResult({
    required this.packs,
    required this.provenance,
    required this.newPackIds,
    this.error,
  });

  /// Bundled catalog with the accepted remote/cache packs merged in.
  final List<ModelPack> packs;
  final CatalogProvenance provenance;

  /// Pack ids the remote/cache catalog added that the bundled
  /// catalog does not know (shown with a "New" badge).
  final Set<String> newPackIds;

  final String? error;
}

final RegExp _packIdPattern = RegExp(r'^[a-z0-9][a-z0-9._-]*$');
final RegExp _sha256Pattern = RegExp(r'^[0-9a-fA-F]{64}$');
final RegExp _versionPattern = RegExp(r'^v?\d+(\.\d+){0,2}$');

/// Download hosts a catalog may point at: GitHub (release assets and
/// raw files) and Hugging Face (model files and its CDNs). Anything
/// else rejects the whole catalog — a partially trusted catalog is
/// not trusted at all.
bool isAllowedDownloadHost(String host) {
  final h = host.toLowerCase();
  return h == 'github.com' ||
      h.endsWith('.githubusercontent.com') ||
      h == 'huggingface.co' ||
      h.endsWith('.huggingface.co') ||
      h.endsWith('.hf.co');
}

/// Parse and validate a remote catalog document. Throws
/// [FormatException] with a plain reason on any violation; callers
/// fall back to cache/bundled. [minCatalogVersion] enforces the
/// monotonic rule: a catalog older than the last accepted one (or
/// than the bundled catalog) is a downgrade/replay and is rejected.
/// Unknown engines and future `minAppVersion`s are NOT rejected —
/// those packs are kept and shown as needing a newer app version.
RemoteCatalog parseRemoteCatalog(
  String body, {
  int minCatalogVersion = kBundledCatalogVersion,
}) {
  final Object? decoded;
  try {
    decoded = jsonDecode(body);
  } on FormatException catch (e) {
    throw FormatException('Catalog is not valid JSON: ${e.message}');
  }
  if (decoded is! Map<String, dynamic>) {
    throw const FormatException('Catalog root is not a JSON object');
  }
  final schema = decoded['schemaVersion'];
  if (schema is! num || schema.toInt() != kRemoteCatalogSchemaVersion) {
    throw FormatException(
      'Unsupported catalog schemaVersion: $schema '
      '(this app understands $kRemoteCatalogSchemaVersion)',
    );
  }
  final catalogVersionRaw = decoded['catalogVersion'];
  if (catalogVersionRaw is! num || catalogVersionRaw.toInt() <= 0) {
    throw FormatException(
      'Catalog catalogVersion is missing or not positive: '
      '$catalogVersionRaw',
    );
  }
  final catalogVersion = catalogVersionRaw.toInt();
  if (catalogVersion < minCatalogVersion) {
    throw FormatException(
      'Catalog v$catalogVersion is older than the last accepted '
      'catalog v$minCatalogVersion (downgrade rejected)',
    );
  }
  final rawPacks = decoded['packs'];
  if (rawPacks is! List || rawPacks.isEmpty) {
    throw const FormatException('Catalog packs list is missing or empty');
  }
  final packs = <ModelPack>[];
  final seenIds = <String>{};
  for (final raw in rawPacks) {
    if (raw is! Map<String, dynamic>) {
      throw const FormatException('Catalog pack entry is not an object');
    }
    packs.add(_validatePack(raw, seenIds));
  }
  return RemoteCatalog(
    schemaVersion: kRemoteCatalogSchemaVersion,
    catalogVersion: catalogVersion,
    generatedAt: decoded['generatedAt'] as String? ?? '',
    packs: packs,
  );
}

ModelPack _validatePack(Map<String, dynamic> json, Set<String> seenIds) {
  String requireString(String key) {
    final value = json[key];
    if (value is! String || value.trim().isEmpty) {
      throw FormatException('Catalog pack is missing a valid "$key"');
    }
    return value;
  }

  final id = requireString('id');
  if (!_packIdPattern.hasMatch(id)) {
    throw FormatException('Catalog pack id is malformed: "$id"');
  }
  if (!seenIds.add(id)) {
    throw FormatException('Catalog has a duplicate pack id: "$id"');
  }
  final sizeRaw = json['sizeBytes'];
  if (sizeRaw is! num || sizeRaw.toInt() <= 0) {
    throw FormatException('Catalog pack "$id" has no positive sizeBytes');
  }
  final sha256 = requireString('sha256');
  if (!_sha256Pattern.hasMatch(sha256)) {
    throw FormatException('Catalog pack "$id" sha256 is not 64 hex characters');
  }
  final versionRaw = json['version'];
  if (versionRaw != null && (versionRaw is! num || versionRaw.toInt() < 1)) {
    throw FormatException('Catalog pack "$id" has an invalid version');
  }
  final minAppVersion = json['minAppVersion'] as String? ?? '';
  if (minAppVersion.isNotEmpty && !_versionPattern.hasMatch(minAppVersion)) {
    throw FormatException(
      'Catalog pack "$id" has a malformed minAppVersion: '
      '"$minAppVersion"',
    );
  }
  final downloadUrl = requireString('downloadUrl');
  final uri = Uri.tryParse(downloadUrl);
  if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
    throw FormatException('Catalog pack "$id" downloadUrl is not an https URL');
  }
  if (!isAllowedDownloadHost(uri.host)) {
    throw FormatException(
      'Catalog pack "$id" download host is not allowed: ${uri.host}',
    );
  }
  // Name/purpose/license/attribution are required display honesty:
  // a pack the UI cannot describe truthfully is not offered.
  requireString('name');
  requireString('purpose');
  requireString('license');
  requireString('attribution');
  return ModelPack.fromJson(json);
}

/// Merge [remote] packs over [bundled] by id: a remote pack replaces
/// the bundled pack with the same id (keeping the bundled position),
/// bundled-only packs stay (removal from the remote catalog never
/// deletes or hides an installed pack), and remote-only packs are
/// appended in remote order.
List<ModelPack> mergeCatalogs(List<ModelPack> bundled, List<ModelPack> remote) {
  final remoteById = {for (final pack in remote) pack.id: pack};
  final bundledIds = {for (final pack in bundled) pack.id};
  return [
    for (final pack in bundled) remoteById[pack.id] ?? pack,
    for (final pack in remote)
      if (!bundledIds.contains(pack.id)) pack,
  ];
}

/// One catalog HTTP response. Injectable so tests never touch the
/// network.
typedef CatalogFetcher =
    Future<({int statusCode, String body, String? etag})> Function(
      Uri uri, {
      String? ifNoneMatch,
    });

Future<({int statusCode, String body, String? etag})> _defaultFetcher(
  Uri uri, {
  String? ifNoneMatch,
}) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  try {
    final request = await client.getUrl(uri);
    request.headers.set(
      HttpHeaders.userAgentHeader,
      'MmSpeech/$kCurrentVersion (+https://github.com/hidecard/mm-speech)',
    );
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    if (ifNoneMatch != null && ifNoneMatch.isNotEmpty) {
      request.headers.set(HttpHeaders.ifNoneMatchHeader, ifNoneMatch);
    }
    final response = await request.close().timeout(const Duration(seconds: 15));
    if (response.statusCode == HttpStatus.notModified) {
      await response.drain<void>();
      return (
        statusCode: response.statusCode,
        body: '',
        etag: response.headers.value(HttpHeaders.etagHeader) ?? ifNoneMatch,
      );
    }
    final chunks = <int>[];
    await for (final chunk in response) {
      chunks.addAll(chunk);
      if (chunks.length > kRemoteCatalogMaxBytes) {
        throw const HttpException('Model catalog download is too large');
      }
    }
    return (
      statusCode: response.statusCode,
      body: utf8.decode(chunks),
      etag: response.headers.value(HttpHeaders.etagHeader),
    );
  } finally {
    client.close(force: true);
  }
}

/// Fetches/caches the remote catalog and merges it over [bundled].
/// The opt-out setting (`{"remoteCatalogCheck": bool}`, default on)
/// gates the automatic check on opening the Models screen; a manual
/// "Check for updates" tap is user-initiated and always runs.
class RemoteCatalogService {
  RemoteCatalogService({
    required this.bundled,
    required this.cacheFile,
    required this.settingsFile,
    CatalogFetcher? fetcher,
    this.catalogUrl = kRemoteCatalogUrl,
    this.bundledCatalogVersion = kBundledCatalogVersion,
  }) : _fetcher = fetcher ?? _defaultFetcher;

  final List<ModelPack> bundled;
  final File cacheFile;
  final File settingsFile;
  final String catalogUrl;
  final int bundledCatalogVersion;
  final CatalogFetcher _fetcher;

  CatalogResult _bundledResult({String? error}) => CatalogResult(
    packs: bundled,
    provenance: CatalogProvenance(
      source: CatalogSource.bundled,
      catalogVersion: bundledCatalogVersion,
      note: error,
    ),
    newPackIds: const {},
    error: error,
  );

  CatalogResult _mergedResult(
    RemoteCatalog catalog,
    CatalogSource source, {
    DateTime? checkedAt,
    String? error,
  }) {
    final bundledIds = {for (final pack in bundled) pack.id};
    return CatalogResult(
      packs: mergeCatalogs(bundled, catalog.packs),
      provenance: CatalogProvenance(
        source: source,
        catalogVersion: catalog.catalogVersion,
        checkedAt: checkedAt,
        note: error,
      ),
      newPackIds: {
        for (final pack in catalog.packs)
          if (!bundledIds.contains(pack.id)) pack.id,
      },
      error: error,
    );
  }

  Future<bool> autoCheckEnabled() async {
    try {
      if (!await settingsFile.exists()) return true;
      final decoded = jsonDecode(await settingsFile.readAsString());
      if (decoded is Map<String, dynamic>) {
        return decoded['remoteCatalogCheck'] as bool? ?? true;
      }
    } catch (_) {
      // Corrupt settings read as the default rather than crashing.
    }
    return true;
  }

  Future<void> setAutoCheckEnabled(bool enabled) async {
    try {
      await settingsFile.parent.create(recursive: true);
      await settingsFile.writeAsString(
        jsonEncode({'remoteCatalogCheck': enabled}),
        flush: true,
      );
    } catch (_) {
      // Best effort: failing to persist must not break the screen.
    }
  }

  /// The last accepted catalog from the cache file, with its fetch
  /// time and ETag. A cache older than the bundled catalog (the app
  /// was upgraded past it) or failing validation reads as no cache.
  Future<({RemoteCatalog catalog, DateTime? fetchedAt, String? etag})?>
  _readCache() async {
    try {
      if (!await cacheFile.exists()) return null;
      final decoded = jsonDecode(await cacheFile.readAsString());
      if (decoded is! Map<String, dynamic>) return null;
      final catalogJson = decoded['catalog'];
      if (catalogJson is! Map<String, dynamic>) return null;
      final catalog = parseRemoteCatalog(
        jsonEncode(catalogJson),
        minCatalogVersion: bundledCatalogVersion,
      );
      return (
        catalog: catalog,
        fetchedAt: DateTime.tryParse(decoded['fetchedAt'] as String? ?? ''),
        etag: decoded['etag'] as String?,
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> _writeCache(
    RemoteCatalog catalog, {
    String? etag,
    DateTime? fetchedAt,
  }) async {
    try {
      await cacheFile.parent.create(recursive: true);
      final tmp = File('${cacheFile.path}.tmp');
      await tmp.writeAsString(
        jsonEncode({
          'fetchedAt': (fetchedAt ?? DateTime.now()).toIso8601String(),
          'etag': etag,
          'catalog': catalog.toJson(),
        }),
        flush: true,
      );
      await tmp.rename(cacheFile.path);
    } catch (_) {
      // A cache write failure only loses offline freshness.
    }
  }

  /// Offline start: cached catalog merged over bundled, or bundled
  /// alone. Never touches the network, never throws.
  Future<CatalogResult> loadCachedOrBundled() async {
    final cached = await _readCache();
    if (cached == null) return _bundledResult();
    return _mergedResult(
      cached.catalog,
      CatalogSource.cache,
      checkedAt: cached.fetchedAt,
    );
  }

  /// Fetch + validate the remote catalog. On success the catalog is
  /// cached atomically and merged in. On any failure the cached (or
  /// bundled) catalog is returned with [CatalogResult.error] set and
  /// provenance that does not claim freshness. Never throws.
  Future<CatalogResult> checkForUpdates() async {
    final cached = await _readCache();
    final minVersion = cached == null
        ? bundledCatalogVersion
        : (cached.catalog.catalogVersion > bundledCatalogVersion
              ? cached.catalog.catalogVersion
              : bundledCatalogVersion);
    CatalogResult fallback(String error) => cached == null
        ? _bundledResult(error: error)
        : _mergedResult(
            cached.catalog,
            CatalogSource.cache,
            checkedAt: cached.fetchedAt,
            error: error,
          );
    try {
      final response = await _fetcher(
        Uri.parse(catalogUrl),
        ifNoneMatch: cached?.etag,
      );
      if (response.statusCode == HttpStatus.notModified && cached != null) {
        final now = DateTime.now();
        await _writeCache(cached.catalog, etag: response.etag, fetchedAt: now);
        return _mergedResult(
          cached.catalog,
          CatalogSource.remote,
          checkedAt: now,
        );
      }
      if (response.statusCode != HttpStatus.ok) {
        return fallback('catalog check failed (HTTP ${response.statusCode})');
      }
      final catalog = parseRemoteCatalog(
        response.body,
        minCatalogVersion: minVersion,
      );
      final now = DateTime.now();
      await _writeCache(catalog, etag: response.etag, fetchedAt: now);
      return _mergedResult(catalog, CatalogSource.remote, checkedAt: now);
    } on FormatException catch (e) {
      return fallback('remote catalog rejected: ${e.message}');
    } catch (e) {
      return fallback('catalog check failed (offline?): $e');
    }
  }
}
