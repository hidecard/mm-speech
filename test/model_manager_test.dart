import 'dart:async';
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

    test('versionLabel is derived honestly from pack id family', () {
      String labelFor(String id) => ModelPack(
        id: id,
        name: id,
        purpose: 'test',
        sizeBytes: 1,
        sha256: 'a' * 64,
        license: 'MIT',
        attribution: 'test',
        downloadUrl: '',
      ).versionLabel;
      expect(labelFor('freecoco-asr-fp16'), 'models-v1');
      expect(labelFor('freecoco-vocab'), 'models-v1');
      expect(labelFor('nara-mini-shoon'), 'Nara Mini v1');
      expect(
        labelFor('whisper-base-encoder'),
        'Whisper base int8 · pinned revision',
      );
      expect(
        labelFor('whisper-small-encoder'),
        'Whisper small int8 · pinned revision',
      );
      expect(
        labelFor('whisper-small-decoder'),
        'Whisper small int8 · pinned revision',
      );
      expect(
        labelFor('whisper-vocab'),
        'Whisper vocabulary · shared by tiny, base and small',
      );
      expect(labelFor('small100-encoder'), 'SMaLL-100 int8 · pinned revision');
      expect(labelFor('mystery-pack'), 'Unversioned catalog pack');
      // Every real catalog pack gets a real family label.
      for (final pack in fallbackCatalog) {
        expect(
          pack.versionLabel,
          isNot('Unversioned catalog pack'),
          reason: pack.id,
        );
      }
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
        engine: 'whisper',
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
      // Pack file plus manifest/settings sidecars.
      expect(
        await manager.storageUsageBytes(),
        greaterThan(fixtureBytes.length),
      );

      final manager2 = ModelManager(rootDir: tmp, catalog: [fixture]);
      await manager2.refresh();
      expect(manager2.stateOf(fixture), ModelState.installed);

      await manager.delete(fixture);
      expect(manager.stateOf(fixture), ModelState.notInstalled);
      expect(await manager.fileFor(fixture).exists(), isFalse);
    });

    test('checksum mismatch fails and leaves no file', () async {
      final manager = ModelManager(rootDir: tmp, catalog: [fixture]);
      final wrong = List<int>.from(fixtureBytes)..[0] ^= 0xFF;
      expect(await manager.installFromBytes(fixture, wrong), isFalse);
      expect(manager.stateOf(fixture), ModelState.failed);
      expect(manager.errorOf(fixture), contains('Checksum mismatch'));
      expect(await manager.fileFor(fixture).exists(), isFalse);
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
        engine: 'whisper',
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

  group('resumable download (local HttpServer)', () {
    late Directory tmp;
    HttpServer? server;
    ServerSocket? rawServer;
    final body = List<int>.generate(10000, (i) => i % 251);
    late ModelPack pack;
    String? seenRange;

    ModelPack packFor(int port) => ModelPack(
      id: 'fixture',
      engine: 'whisper',
      name: 'Fixture',
      purpose: 'test',
      sizeBytes: body.length,
      sha256: sha256Hex(body),
      license: 'MIT',
      attribution: 'test',
      downloadUrl: 'http://127.0.0.1:$port/fixture.pack',
      installableOverride: true,
    );

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('mm_speech_resume');
      seenRange = null;
    });

    tearDown(() async {
      await server?.close(force: true);
      await rawServer?.close();
      if (await tmp.exists()) await tmp.delete(recursive: true);
    });

    Future<ModelManager> startServer(
      FutureOr<void> Function(HttpRequest request) handler,
    ) async {
      final httpServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server = httpServer;
      httpServer.listen((request) async {
        seenRange = request.headers.value(HttpHeaders.rangeHeader);
        try {
          await handler(request);
        } catch (_) {
          // Client may have cancelled mid-response; nothing to fix.
        }
      });
      pack = packFor(httpServer.port);
      return ModelManager(rootDir: tmp, catalog: [pack]);
    }

    File partFile() => File('${tmp.path}/fixture.pack.part');

    test('Range resume: 206 appends to kept partial and installs', () async {
      const kept = 4000;
      await partFile().writeAsBytes(body.sublist(0, kept), flush: true);
      final manager = await startServer((request) async {
        final range = request.headers.value(HttpHeaders.rangeHeader);
        expect(range, 'bytes=$kept-');
        request.response.statusCode = HttpStatus.partialContent;
        request.response.headers.set(
          HttpHeaders.contentRangeHeader,
          'bytes $kept-${body.length - 1}/${body.length}',
        );
        request.response.add(body.sublist(kept));
        await request.response.close();
      });
      await manager.refresh();
      expect(manager.partBytesOf(pack), kept);
      expect(manager.isResumable(pack), isTrue);
      expect(manager.noteOf(pack), contains('Partial download kept'));

      // install() is the Resume/Retry path.
      expect(await manager.install(pack), isTrue);
      expect(seenRange, 'bytes=$kept-');
      expect(manager.stateOf(pack), ModelState.installed);
      expect(manager.progressOf(pack), 1);
      expect(manager.partBytesOf(pack), 0);
      expect(manager.installedCount, 1);
      expect(await partFile().exists(), isFalse);
      expect(await manager.fileFor(pack).readAsBytes(), body);
    });

    test(
      '200 restart: server ignoring Range truncates wrong partial',
      () async {
        // Wrong prefix bytes: if the client appended the 200 body to
        // this partial, size/checksum would fail instead of installing.
        await partFile().writeAsBytes(List.filled(4000, 0), flush: true);
        final manager = await startServer((request) async {
          request.response.statusCode = HttpStatus.ok;
          request.response.add(body);
          await request.response.close();
        });
        expect(await manager.install(pack), isTrue);
        expect(seenRange, 'bytes=4000-');
        expect(manager.stateOf(pack), ModelState.installed);
        expect(await manager.fileFor(pack).readAsBytes(), body);
      },
    );

    test('416 with complete partial goes straight to verify', () async {
      await partFile().writeAsBytes(body, flush: true);
      final manager = await startServer((request) async {
        request.response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
        await request.response.close();
      });
      expect(await manager.install(pack), isTrue);
      expect(seenRange, 'bytes=${body.length}-');
      expect(manager.stateOf(pack), ModelState.installed);
      expect(await manager.fileFor(pack).readAsBytes(), body);
    });

    test('cancel keeps partial for resume, state notInstalled', () async {
      final release = Completer<void>();
      final manager = await startServer((request) async {
        request.response.bufferOutput = false;
        request.response.contentLength = body.length;
        request.response.add(body.sublist(0, 3000));
        await request.response.flush();
        await release.future;
        try {
          await request.response.close();
        } catch (_) {}
      });
      final installing = manager.install(pack);
      // Wait until the first chunk has been counted.
      for (var i = 0; i < 200 && manager.partBytesOf(pack) == 0; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(manager.partBytesOf(pack), greaterThan(0));
      expect(manager.stateOf(pack), ModelState.downloading);
      manager.cancel(pack);
      expect(await installing, isFalse);
      release.complete();

      expect(manager.stateOf(pack), ModelState.notInstalled);
      expect(manager.errorOf(pack), isNull);
      expect(await partFile().exists(), isTrue);
      final kept = await partFile().length();
      expect(kept, greaterThan(0));
      expect(kept, lessThan(body.length));
      expect(manager.partBytesOf(pack), kept);
      expect(manager.isResumable(pack), isTrue);
      expect(manager.noteOf(pack), contains('Partial download kept'));
      // The kept bytes are the true prefix, so resume can append.
      expect(await partFile().readAsBytes(), body.sublist(0, kept));
    });

    test('network failure keeps partial, state failed, resumable', () async {
      // Raw socket speaking just enough HTTP, then dying mid-body:
      // the promised Content-Length is never delivered. (HttpServer's
      // detachSocket after a flush does not reliably kill the client
      // stream, so the failure is produced at the socket level.)
      rawServer = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      rawServer!.listen((socket) {
        socket.listen((_) async {
          socket.write(
            'HTTP/1.1 200 OK\r\n'
            'Content-Length: ${body.length}\r\n'
            'Connection: close\r\n\r\n',
          );
          socket.add(body.sublist(0, 3000));
          await socket.flush();
          socket.destroy();
        });
      });
      pack = packFor(rawServer!.port);
      final manager = ModelManager(rootDir: tmp, catalog: [pack]);
      expect(await manager.install(pack), isFalse);
      expect(manager.stateOf(pack), ModelState.failed);
      expect(await partFile().exists(), isTrue);
      final kept = await partFile().length();
      expect(kept, greaterThan(0));
      expect(manager.isResumable(pack), isTrue);
      expect(await partFile().readAsBytes(), body.sublist(0, kept));
    });
  });

  group('verifyInstalled', () {
    late Directory tmp;
    final fixtureBytes = 'mm-speech-fixture'.codeUnits;
    late ModelPack fixture;

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('mm_speech_verify');
      fixture = ModelPack(
        id: 'fixture',
        engine: 'whisper',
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

    test(
      'ok file verifies installed; corrupt file fails and is kept',
      () async {
        final manager = ModelManager(rootDir: tmp, catalog: [fixture]);
        expect(await manager.installFromBytes(fixture, fixtureBytes), isTrue);
        expect(await manager.verifyInstalled(fixture), isTrue);
        expect(manager.stateOf(fixture), ModelState.installed);
        expect(manager.errorOf(fixture), isNull);

        // Corrupt one byte, same size (refresh alone would trust size).
        final file = manager.fileFor(fixture);
        final corrupt = List<int>.from(fixtureBytes)..[0] ^= 0xFF;
        await file.writeAsBytes(corrupt, flush: true);

        expect(await manager.verifyInstalled(fixture), isFalse);
        expect(manager.stateOf(fixture), ModelState.failed);
        expect(manager.errorOf(fixture), contains('Verification failed'));
        // Kept on disk for inspection / Delete, not auto-deleted.
        expect(await file.exists(), isTrue);
        expect(await file.readAsBytes(), corrupt);
        expect(manager.installedBytesOf(fixture), fixtureBytes.length);

        // Refresh must not flip a verification-failed file back to
        // installed on size alone.
        await manager.refresh();
        expect(manager.stateOf(fixture), ModelState.failed);

        await manager.delete(fixture);
        expect(manager.stateOf(fixture), ModelState.notInstalled);
        expect(await file.exists(), isFalse);
        expect(manager.installedBytesOf(fixture), 0);
      },
    );

    test('no installed file: false, notInstalled, explanatory note', () async {
      final manager = ModelManager(rootDir: tmp, catalog: [fixture]);
      expect(await manager.verifyInstalled(fixture), isFalse);
      expect(manager.stateOf(fixture), ModelState.notInstalled);
      expect(manager.noteOf(fixture), contains('No installed file'));
    });

    test('refresh scans partial sizes for resume after restart', () async {
      await File(
        '${tmp.path}/fixture.pack.part',
      ).writeAsBytes(fixtureBytes.sublist(0, 5), flush: true);
      final manager = ModelManager(rootDir: tmp, catalog: [fixture]);
      await manager.refresh();
      expect(manager.stateOf(fixture), ModelState.notInstalled);
      expect(manager.partBytesOf(fixture), 5);
      expect(manager.isResumable(fixture), isTrue);
      expect(
        manager.progressOf(fixture),
        closeTo(5 / fixtureBytes.length, 1e-9),
      );
      expect(manager.noteOf(fixture), contains('Partial download kept'));
      // Delete also clears a kept partial.
      await manager.delete(fixture);
      expect(manager.partBytesOf(fixture), 0);
      expect(manager.isResumable(fixture), isFalse);
      expect(await File('${tmp.path}/fixture.pack.part').exists(), isFalse);
    });
  });
}
