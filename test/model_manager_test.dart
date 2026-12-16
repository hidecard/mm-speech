import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mm_speech/core/model_catalog.dart';
import 'package:mm_speech/core/model_manager.dart';
import 'package:mm_speech/core/sha256.dart';

void main() {
  group('sha256 known answers', () {
    test('abc vector', () {
      expect(
        sha256Hex('abc'.codeUnits),
        'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
      );
    });
    test('empty vector', () {
      expect(
        sha256Hex(const []),
        'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
      );
    });
  });

  group('catalog', () {
    test('fallback catalog pins freecoco fp16, honestly not hosted', () {
      final asr = fallbackCatalog.first;
      expect(asr.id, 'freecoco-asr-fp16');
      expect(asr.sizeBytes, 39336215);
      expect(
        asr.sha256,
        '0c0a365e07eac0939c0a4f996fd6e9dcdbe456e48bdee13b6c213d5f9ae22e40',
      );
      // Final URL is pinned; installable only once models-v1 is live.
      expect(asr.installable, modelsHosted);
      expect(asr.downloadUrl, endsWith('/models-v1/freecoco-asr-fp16.onnx'));
    });

    test('parses rust catalog json', () {
      final packs = parseCatalogJson(
        '[{"id":"x","name":"X","purpose":"p","sizeBytes":3,'
        '"sha256":"${'a' * 64}","license":"MIT","attribution":"a",'
        '"downloadUrl":"https://example.invalid/x","installable":true}]',
      );
      expect(packs.single.installable, isTrue);
      expect(packs.single.sizeBytes, 3);
    });
  });

  group('model manager', () {
    late Directory tmp;
    final fixtureBytes = 'mm-speech-fixture'.codeUnits;
    late ModelPack fixture;

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('mm_speech_test');
      fixture = ModelPack(
        id: 'fixture',
        name: 'Fixture',
        purpose: 'test',
        sizeBytes: fixtureBytes.length,
        sha256: sha256Hex(fixtureBytes),
        license: 'MIT',
        attribution: 'test',
        downloadUrl: '',
      );
    });

    tearDown(() async {
      if (await tmp.exists()) await tmp.delete(recursive: true);
    });

    test('installFromBytes verifies, installs, deletes', () async {
      final manager = ModelManager(rootDir: tmp, catalog: [fixture]);
      expect(manager.stateOf(fixture), ModelState.notInstalled);
      expect(await manager.installFromBytes(fixture, fixtureBytes), isTrue);
      expect(manager.stateOf(fixture), ModelState.installed);
      expect(await manager.storageUsageBytes(), fixtureBytes.length);

      final manager2 = ModelManager(rootDir: tmp, catalog: [fixture]);
      await manager2.refresh();
      expect(manager2.stateOf(fixture), ModelState.installed);

      await manager.delete(fixture);
      expect(manager.stateOf(fixture), ModelState.notInstalled);
      expect(await manager.storageUsageBytes(), 0);
    });

    test('checksum mismatch fails and leaves no file', () async {
      final manager = ModelManager(rootDir: tmp, catalog: [fixture]);
      final wrong = List<int>.from(fixtureBytes)..[0] ^= 0xFF;
      expect(await manager.installFromBytes(fixture, wrong), isFalse);
      expect(manager.stateOf(fixture), ModelState.failed);
      expect(manager.errorOf(fixture), contains('Checksum mismatch'));
      expect(await manager.storageUsageBytes(), 0);
    });

    // Regression: Smith's phone, v0.3.0 — Models screen died with
    // PathNotFoundException on 'freecoco-asr-fp16.pack.part' from
    // storageUsageBytes. The .part file is renamed/deleted when a
    // download finishes/cancels, racing the directory scan (which the
    // screen re-runs on every progress notification). Missing files
    // must count as 0, never throw.
    test('storageUsageBytes on fresh empty dir returns 0', () async {
      final manager = ModelManager(rootDir: tmp, catalog: [fixture]);
      expect(await manager.storageUsageBytes(), 0);
    });

    test('storageUsageBytes with nonexistent root dir returns 0', () async {
      final manager = ModelManager(
        rootDir: Directory('${tmp.path}/models'),
        catalog: [fixture],
      );
      expect(await manager.storageUsageBytes(), 0);
    });

    test('storageUsageBytes counts only .part file', () async {
      await File('${tmp.path}/fixture.pack.part').writeAsBytes([1, 2, 3]);
      final manager = ModelManager(rootDir: tmp, catalog: [fixture]);
      expect(await manager.storageUsageBytes(), 3);
    });

    test('storageUsageBytes counts only final file', () async {
      await File('${tmp.path}/fixture.pack').writeAsBytes([1, 2, 3, 4]);
      final manager = ModelManager(rootDir: tmp, catalog: [fixture]);
      expect(await manager.storageUsageBytes(), 4);
    });

    test('fileLengthOrZero on vanished file returns 0, never throws', () {
      // The exact phone crash: length() on a .part file that was
      // renamed away throws PathNotFoundException.
      final gone = File('${tmp.path}/fixture.pack.part');
      expect(fileLengthOrZero(gone), completion(0));
    });

    test('storageUsageBytes survives files vanishing during scan', () async {
      // Race the scan against deletions/renames like a finishing
      // download does; whatever the interleaving, no throw and the
      // total never exceeds the bytes that existed.
      final manager = ModelManager(rootDir: tmp, catalog: [fixture]);
      for (var round = 0; round < 20; round++) {
        final part = File('${tmp.path}/fixture.pack.part');
        await part.writeAsBytes(List.filled(1024, 1));
        final scan = manager.storageUsageBytes();
        await part.rename('${tmp.path}/fixture.pack');
        final total = await scan;
        expect(total, anyOf(0, 1024));
        await File('${tmp.path}/fixture.pack').delete();
      }
    });

    test('refresh survives vanished pack file', () async {
      final manager = ModelManager(rootDir: tmp, catalog: [fixture]);
      await manager.refresh();
      expect(manager.stateOf(fixture), ModelState.notInstalled);
    });

    test('not-hosted pack cannot install and says why', () async {
      // models-v1 is live now, so build an explicitly not-hosted pack
      // to keep covering the refusal path.
      const notHosted = ModelPack(
        id: 'not-hosted',
        name: 'Not hosted',
        purpose: 'test',
        sizeBytes: 1,
        sha256:
            'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
        license: 'MIT',
        attribution: 'test',
        downloadUrl: '',
        installableOverride: false,
      );
      final manager = ModelManager(rootDir: tmp, catalog: [notHosted]);
      expect(await manager.install(notHosted), isFalse);
      expect(manager.stateOf(notHosted), ModelState.failed);
      expect(manager.errorOf(notHosted), contains('not hosted yet'));
    });
  });
}
