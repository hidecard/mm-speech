/// Regenerate `models/catalog.json` (the published remote catalog)
/// from the bundled Dart catalog mirror, so the two cannot drift by
/// hand-editing. Run from the repo root:
///
///   dart tool/generate_model_catalog.dart
///
/// Bump `kBundledCatalogVersion` in lib/core/model_catalog.dart on
/// every publish (clients reject a catalog older than the last one
/// they accepted), then commit the regenerated file. See
/// docs/MODEL-UPDATES.md section 5.
library;

import 'dart:convert';
import 'dart:io';

import 'package:mm_speech/core/model_catalog.dart';

void main() {
  final catalog = {
    'schemaVersion': 1,
    'catalogVersion': kBundledCatalogVersion,
    'generatedAt': DateTime.now().toUtc().toIso8601String(),
    'packs': [for (final pack in fallbackCatalog) pack.toJson()],
  };
  final file = File('models/catalog.json');
  file.parent.createSync(recursive: true);
  file.writeAsStringSync(
    '${const JsonEncoder.withIndent('  ').convert(catalog)}\n',
  );
  stdout.writeln(
    'Wrote ${file.path}: catalog v$kBundledCatalogVersion, '
    '${fallbackCatalog.length} packs',
  );
}
