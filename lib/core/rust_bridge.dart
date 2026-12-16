/// flutter_rust_bridge wiring.
///
/// Generated bindings live in `lib/src/rust/` (from `rust_core/src/api.rs`
/// via flutter_rust_bridge_codegen 2.11.1; config in
/// `flutter_rust_bridge.yaml`). Native linking is done by the cargokit FFI
/// plugin in `rust_builder/` (Android/Linux/macOS/Windows).
/// [tryInitRustCore] only reports ready after a real init **and** a real
/// `core_version()` round-trip — otherwise the app keeps the honest Dart
/// fallback catalog. Nothing here fakes a Rust call.
library;

import '../src/rust/api.dart' as rust_api;
import '../src/rust/frb_generated.dart';
import 'model_catalog.dart';

bool _rustCoreReady = false;
String? _rustCoreVersion;
List<ModelPack>? _rustCatalog;

bool get rustCoreReady => _rustCoreReady;
String? get rustCoreVersion => _rustCoreVersion;

/// Catalog from the Rust core when it answered, else the Dart mirror.
List<ModelPack> get effectiveCatalog => _rustCatalog ?? fallbackCatalog;

Future<bool> tryInitRustCore() async {
  if (_rustCoreReady) return true;
  try {
    await RustLib.init();
    _rustCoreVersion = await rust_api.coreVersion();
    _rustCatalog = parseCatalogJson(await rust_api.modelCatalogJson());
    _rustCoreReady = true;
  } catch (_) {
    _rustCoreReady = false;
    _rustCoreVersion = null;
    _rustCatalog = null;
  }
  return _rustCoreReady;
}
