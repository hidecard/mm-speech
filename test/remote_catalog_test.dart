import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mm_speech/core/asr_service.dart';
import 'package:mm_speech/core/model_catalog.dart';
import 'package:mm_speech/core/model_manager.dart';
import 'package:mm_speech/core/remote_catalog.dart';
import 'package:mm_speech/core/sha256.dart';
import 'package:mm_speech/ui/asr_widgets.dart';
import 'package:mm_speech/ui/models_screen.dart';

ModelPack pack({
  String id = 'fixture',
  int version = 1,
  String engine = 'whisper',
  String minAppVersion = '',
  List<int>? bytes,
  String? sha256,
  String downloadUrl = 'https://huggingface.co/example/fixture.pack',
}) {
  final body = bytes ?? 'fixture-bytes'.codeUnits;
  return ModelPack(
    id: id,
    version: version,
    engine: engine,
    minAppVersion: minAppVersion,
    name: 'Fixture $id',
    purpose: 'test',
    sizeBytes: body.length,
    sha256: sha256 ?? sha256Hex(body),
    license: 'MIT',
    attribution: 'test',
    downloadUrl: downloadUrl,
    installableOverride: true,
  );
}

String catalogJson({
  int catalogVersion = 3,
  int schemaVersion = 1,
  required List<ModelPack> packs,
}) => jsonEncode({
  'schemaVersion': schemaVersion,
  'catalogVersion': catalogVersion,
  'generatedAt': '2026-12-17T00:00:00Z',
  'packs': [for (final p in packs) p.toJson()],
});

void main() {
  group('streaming sha256', () {
    test('chunked hashing equals one-shot and known vector', () {
      final data = List<int>.generate(100000, (i) => (i * 31 + 7) % 256);
      final hasher = Sha256();
      // Awkward splits crossing block boundaries.
      var offset = 0;
      for (final size in [1, 63, 64, 65, 1000, 65536]) {
        hasher.add(data.sublist(offset, offset + size));
        offset += size;
      }
      hasher.add(data.sublist(offset));
      expect(hasher.length, data.length);
      expect(hasher.digestHex(), sha256Hex(data));

      final abc = Sha256()
        ..add('a'.codeUnits)
        ..add('bc'.codeUnits);
      expect(
        abc.digestHex(),
        'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
      );
      expect(() => abc.add([1]), throwsStateError);
    });
  });

  group('remote catalog validation', () {
    test('accepts a well-formed catalog and round-trips packs', () {
      final parsed = parseRemoteCatalog(
        catalogJson(
          packs: [
            pack(),
            pack(id: 'other-pack'),
          ],
        ),
      );
      expect(parsed.catalogVersion, 3);
      expect(parsed.packs.length, 2);
      expect(parsed.packs.first.engine, 'whisper');
    });

    test('published models/catalog.json validates against bundled', () {
      final body = File('models/catalog.json').readAsStringSync();
      final parsed = parseRemoteCatalog(body);
      expect(parsed.schemaVersion, 1);
      expect(parsed.catalogVersion, kBundledCatalogVersion);
      expect(parsed.packs.length, fallbackCatalog.length);
      for (var i = 0; i < parsed.packs.length; i++) {
        expect(parsed.packs[i].id, fallbackCatalog[i].id);
        expect(parsed.packs[i].sha256, fallbackCatalog[i].sha256);
        expect(parsed.packs[i].sizeBytes, fallbackCatalog[i].sizeBytes);
        expect(parsed.packs[i].version, fallbackCatalog[i].version);
        expect(parsed.packs[i].engine, fallbackCatalog[i].engine);
        expect(parsed.packs[i].minAppVersion, fallbackCatalog[i].minAppVersion);
        expect(parsed.packs[i].license, fallbackCatalog[i].license);
        expect(parsed.packs[i].downloadUrl, fallbackCatalog[i].downloadUrl);
      }
    });

    test('rejects downgrade, bad schema, bad host, bad sha, bad size', () {
      expect(
        () => parseRemoteCatalog(
          catalogJson(catalogVersion: 1, packs: [pack()]),
          minCatalogVersion: 2,
        ),
        throwsFormatException,
      );
      expect(
        () =>
            parseRemoteCatalog(catalogJson(schemaVersion: 99, packs: [pack()])),
        throwsFormatException,
      );
      expect(
        () => parseRemoteCatalog(
          catalogJson(
            packs: [pack(downloadUrl: 'https://evil.example/x.pack')],
          ),
        ),
        throwsFormatException,
      );
      expect(
        () => parseRemoteCatalog(catalogJson(packs: [pack(sha256: 'not-hex')])),
        throwsFormatException,
      );
      final zeroSize =
          jsonDecode(catalogJson(packs: [pack()])) as Map<String, dynamic>;
      (zeroSize['packs'] as List).first['sizeBytes'] = 0;
      expect(
        () => parseRemoteCatalog(jsonEncode(zeroSize)),
        throwsFormatException,
      );
      expect(
        () => parseRemoteCatalog('not json at all'),
        throwsFormatException,
      );
      expect(
        () => parseRemoteCatalog(catalogJson(packs: [pack(), pack()])),
        throwsFormatException,
      );
    });

    test('unknown engine / future minAppVersion kept but incompatible', () {
      final parsed = parseRemoteCatalog(
        catalogJson(
          packs: [
            pack(id: 'future-pack', engine: 'hologram'),
            pack(id: 'newer-pack', minAppVersion: '99.0.0'),
          ],
        ),
      );
      expect(parsed.packs.length, 2);
      expect(parsed.packs[0].compatibleWith('0.11.0'), isFalse);
      expect(
        parsed.packs[0].incompatibilityReason('0.11.0'),
        contains('newer app version'),
      );
      expect(parsed.packs[1].compatibleWith('0.11.0'), isFalse);
      expect(
        parsed.packs[1].incompatibilityReason('0.11.0'),
        contains('99.0.0'),
      );
      expect(pack().compatibleWith('0.11.0'), isTrue);
    });

    test('merge replaces by id, keeps bundled-only, appends new', () {
      final bundled = [pack(id: 'a'), pack(id: 'b')];
      final remote = [pack(id: 'b', version: 2), pack(id: 'c')];
      final merged = mergeCatalogs(bundled, remote);
      expect(merged.map((p) => p.id), ['a', 'b', 'c']);
      expect(merged[1].version, 2);
    });
  });

  group('remote catalog service + manager', () {
    late Directory tmp;
    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('mm_remote_catalog');
    });
    tearDown(() async {
      if (await tmp.exists()) await tmp.delete(recursive: true);
    });

    ModelManager managerWith(List<ModelPack> bundled, CatalogFetcher fetcher) =>
        ModelManager(rootDir: tmp, catalog: bundled, catalogFetcher: fetcher);

    test('fetch merges, badges new, caches for offline restart', () async {
      final bundled = [pack(id: 'a')];
      final remoteBody = catalogJson(
        packs: [
          pack(id: 'a', version: 2),
          pack(id: 'brand-new'),
        ],
      );
      final manager = managerWith(bundled, (uri, {ifNoneMatch}) async {
        expect(uri.toString(), kRemoteCatalogUrl);
        return (statusCode: 200, body: remoteBody, etag: '"v3"');
      });
      await manager.refresh();
      expect(manager.catalogProvenance.source, CatalogSource.bundled);
      final result = await manager.checkForModelUpdates();
      expect(result.error, isNull);
      expect(manager.catalog.map((p) => p.id), ['a', 'brand-new']);
      expect(manager.catalog.first.version, 2);
      expect(manager.isNewPack(manager.catalog.last), isTrue);
      expect(manager.catalogProvenance.source, CatalogSource.remote);
      expect(manager.catalogProvenance.label, contains('catalog v3'));

      // Offline restart: cached catalog applies without a fetch.
      final manager2 = managerWith(bundled, (uri, {ifNoneMatch}) async {
        throw const SocketException('offline');
      });
      await manager2.refresh();
      expect(manager2.catalog.map((p) => p.id), ['a', 'brand-new']);
      expect(manager2.catalogProvenance.source, CatalogSource.cache);
      // A failed check keeps the cache and says so, never "up to date".
      final failed = await manager2.checkForModelUpdates();
      expect(failed.error, isNotNull);
      expect(manager2.catalogProvenance.source, CatalogSource.cache);
      expect(manager2.catalogProvenance.label, contains('Offline'));
    });

    test('downgrade and invalid JSON fall back to bundled', () async {
      final bundled = [pack(id: 'a')];
      var body = catalogJson(catalogVersion: 1, packs: [pack(id: 'a')]);
      final manager = managerWith(
        bundled,
        (uri, {ifNoneMatch}) async => (statusCode: 200, body: body, etag: null),
      );
      await manager.refresh();
      var result = await manager.checkForModelUpdates();
      expect(result.error, contains('downgrade'));
      expect(manager.catalogProvenance.source, CatalogSource.bundled);

      body = '{"schemaVersion": 1, broken';
      result = await manager.checkForModelUpdates();
      expect(result.error, isNotNull);
      expect(manager.catalog.single.id, 'a');
      expect(manager.catalogProvenance.source, CatalogSource.bundled);
    });

    test('opt-out persists and gates only the automatic check', () async {
      var fetches = 0;
      final manager = managerWith([pack(id: 'a')], (uri, {ifNoneMatch}) async {
        fetches++;
        return (
          statusCode: 200,
          body: catalogJson(packs: [pack(id: 'a')]),
          etag: null,
        );
      });
      await manager.refresh();
      await manager.setRemoteCatalogCheckEnabled(false);
      await manager.autoCheckModelUpdates();
      expect(fetches, 0);
      // Manual check still runs.
      await manager.checkForModelUpdates();
      expect(fetches, 1);

      final manager2 = managerWith([pack(id: 'a')], (uri, {ifNoneMatch}) async {
        fetches++;
        return (statusCode: 200, body: '{}', etag: null);
      });
      await manager2.refresh();
      expect(manager2.remoteCatalogCheckEnabled, isFalse);
    });

    test('incompatible pack cannot install', () async {
      final future = pack(id: 'future-pack', engine: 'hologram');
      final manager = managerWith([future], (uri, {ifNoneMatch}) async {
        throw StateError('no fetch expected');
      });
      await manager.refresh();
      expect(manager.canInstall(future), isFalse);
      expect(await manager.install(future), isFalse);
      expect(manager.errorOf(future), contains('newer app version'));
      expect(await manager.installFromBytes(future, 'x'.codeUnits), isFalse);
    });
  });

  group('installed manifest, update and repair', () {
    late Directory tmp;
    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('mm_manifest');
    });
    tearDown(() async {
      if (await tmp.exists()) await tmp.delete(recursive: true);
    });

    test(
      'legacy install migrates; catalog size change keeps installed',
      () async {
        final bytes = 'legacy-bytes'.codeUnits;
        final bundled = pack(bytes: bytes);
        // File on disk, no manifest: legacy inference at version 1.
        await File('${tmp.path}/fixture.pack').writeAsBytes(bytes);
        final manager = ModelManager(rootDir: tmp, catalog: [bundled]);
        await manager.refresh();
        expect(manager.stateOf(bundled), ModelState.installed);
        expect(manager.installedRecordOf(bundled)?.version, 1);
        expect(
          await File('${tmp.path}/installed_manifest.json').exists(),
          isTrue,
        );

        // Remote catalog v2 of the pack with a different size: the old
        // file must stay installed with an update badge, not vanish.
        final newBytes = 'legacy-bytes-v2-longer'.codeUnits;
        final updated = pack(version: 2, bytes: newBytes);
        final manager2 = ModelManager(
          rootDir: tmp,
          catalog: [bundled],
          catalogFetcher: (uri, {ifNoneMatch}) async => (
            statusCode: 200,
            body: catalogJson(packs: [updated]),
            etag: null,
          ),
        );
        await manager2.refresh();
        await manager2.checkForModelUpdates();
        final current = manager2.catalog.single;
        expect(manager2.stateOf(current), ModelState.installed);
        expect(manager2.updateAvailable(current), isTrue);
        expect(manager2.repairAvailable(current), isFalse);
        // Old version verifies against its own manifest record.
        expect(await manager2.verifyInstalled(current), isTrue);
        expect(manager2.stateOf(current), ModelState.installed);
      },
    );

    test('same version, different sha shows repair, not update', () async {
      final bytes = 'repair-bytes'.codeUnits;
      final bundled = pack(bytes: bytes);
      final manager = ModelManager(rootDir: tmp, catalog: [bundled]);
      expect(await manager.installFromBytes(bundled, bytes), isTrue);
      final republished = pack(
        bytes: bytes,
        sha256: sha256Hex('different'.codeUnits),
      );
      final manager2 = ModelManager(
        rootDir: tmp,
        catalog: [bundled],
        catalogFetcher: (uri, {ifNoneMatch}) async => (
          statusCode: 200,
          body: catalogJson(packs: [republished]),
          etag: null,
        ),
      );
      await manager2.refresh();
      await manager2.checkForModelUpdates();
      final current = manager2.catalog.single;
      expect(manager2.stateOf(current), ModelState.installed);
      expect(manager2.updateAvailable(current), isFalse);
      expect(manager2.repairAvailable(current), isTrue);
    });

    test('update installs new bytes; failed update keeps old pack', () async {
      final oldBytes = 'old-version'.codeUnits;
      final newBytes = 'new-version-longer'.codeUnits;
      final bundled = pack(bytes: oldBytes);
      final updated = pack(version: 2, bytes: newBytes);
      final manager = ModelManager(
        rootDir: tmp,
        catalog: [bundled],
        catalogFetcher: (uri, {ifNoneMatch}) async =>
            (statusCode: 200, body: catalogJson(packs: [updated]), etag: null),
      );
      expect(await manager.installFromBytes(bundled, oldBytes), isTrue);
      await manager.checkForModelUpdates();
      final current = manager.catalog.single;
      expect(manager.updateAvailable(current), isTrue);

      // Corrupt update bytes: checksum fails, old pack stays.
      final corrupt = List<int>.from(newBytes)..[0] ^= 0xFF;
      expect(await manager.installFromBytes(current, corrupt), isFalse);
      expect(manager.stateOf(current), ModelState.installed);
      expect(manager.errorOf(current), contains('previous version kept'));
      expect(await manager.fileFor(current).readAsBytes(), oldBytes);
      expect(manager.installedRecordOf(current)?.version, 1);

      // Good update bytes swap in and bump the manifest.
      expect(await manager.installFromBytes(current, newBytes), isTrue);
      expect(manager.stateOf(current), ModelState.installed);
      expect(manager.updateAvailable(current), isFalse);
      expect(manager.installedRecordOf(current)?.version, 2);
      expect(await manager.fileFor(current).readAsBytes(), newBytes);
      expect(await File('${tmp.path}/fixture.pack.bak').exists(), isFalse);

      // Up-to-date install() is a no-op success.
      expect(await manager.install(current), isTrue);
    });

    test('interrupted swap recovers the .bak on refresh', () async {
      final bytes = 'bak-bytes'.codeUnits;
      final bundled = pack(bytes: bytes);
      final manager = ModelManager(rootDir: tmp, catalog: [bundled]);
      expect(await manager.installFromBytes(bundled, bytes), isTrue);
      // Simulate a crash after old -> .bak, before .part -> target.
      await manager.fileFor(bundled).rename('${tmp.path}/fixture.pack.bak');
      final manager2 = ModelManager(rootDir: tmp, catalog: [bundled]);
      await manager2.refresh();
      expect(manager2.stateOf(bundled), ModelState.installed);
      expect(await manager2.fileFor(bundled).readAsBytes(), bytes);
    });
  });

  group('whisper picker', () {
    testWidgets('picker shows sizes, unverified note, switches', (
      tester,
    ) async {
      var value = WhisperModel.base;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => WhisperModelPicker(
                value: value,
                onChanged: (model) => setState(() => value = model),
              ),
            ),
          ),
        ),
      );
      expect(find.text('Whisper Base'), findsOneWidget);
      expect(find.textContaining('77.9 MB'), findsOneWidget);
      await tester.tap(find.text('Whisper Small · quality'));
      await tester.pump();
      expect(value, WhisperModel.small);
      expect(find.textContaining('250.1 MB'), findsOneWidget);
      expect(find.textContaining('unverified'), findsOneWidget);
      expect(
        find.textContaining('Burmese always uses freecoco'),
        findsOneWidget,
      );
    });

    testWidgets('models screen shows provenance, toggle, check button', (
      tester,
    ) async {
      final tmp = Directory.systemTemp.createTempSync('mm_models_widget');
      addTearDown(() => tmp.deleteSync(recursive: true));
      // Tall surface so every pack card is built without scrolling.
      tester.view.physicalSize = const Size(800, 6000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final manager = ModelManager(
        rootDir: tmp,
        catalog: fallbackCatalog,
        catalogFetcher: (uri, {ifNoneMatch}) async =>
            throw const SocketException('offline in test'),
      );
      await tester.pumpWidget(
        MaterialApp(home: ModelsScreen(modelManager: manager)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.textContaining('model catalog v2'), findsWidgets);
      expect(find.text('Check model catalog automatically'), findsOneWidget);
      expect(find.textContaining('Check for model updates'), findsOneWidget);
      // Small packs are listed with the honest licence label.
      expect(find.textContaining('Whisper small encoder'), findsWidgets);
      expect(
        find.textContaining('export repo states no licence'),
        findsWidgets,
      );
    });
  });
}
