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
