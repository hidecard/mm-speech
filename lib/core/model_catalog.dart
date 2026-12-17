/// Model pack catalog types. The Rust core is the source of truth for
/// the bundled catalog (`model_catalog_json`); [fallbackCatalog]
/// mirrors it for when the native library cannot load. Since v0.11.0
/// a validated remote catalog (`models/catalog.json`, see
/// remote_catalog.dart and docs/MODEL-UPDATES.md) may merge over the
/// bundled one; the bundled catalog is always the offline floor.
library;

import 'dart:convert';

/// Engines this app build knows how to run. A remote pack naming any
/// other engine is shown as "needs a newer app version" and is never
/// installable here (docs/MODEL-UPDATES.md section 5).
const Set<String> kKnownModelEngines = {
  'freecoco',
  'nara',
  'whisper',
  'small100',
};

/// Catalog version of the bundled catalog. The published
/// `models/catalog.json` starts at 2 because it already includes the
/// Whisper-small packs; every later publish bumps it, and the client
/// rejects a remote catalog older than the last one it accepted.
const int kBundledCatalogVersion = 3;

class ModelPack {
  const ModelPack({
    required this.id,
    required this.name,
    required this.purpose,
    required this.sizeBytes,
    required this.sha256,
    required this.license,
    required this.attribution,
    required this.downloadUrl,
    this.installableOverride,
    this.version = 1,
    this.versionLabelOverride,
    this.engine = '',
    this.minAppVersion = '',
  });

  final String id;
  final String name;
  final String purpose;
  final int sizeBytes;
  final String sha256;
  final String license;
  final String attribution;

  /// Final models-v1 release-asset URL.
  final String downloadUrl;

  /// Installable flag from the Rust catalog JSON, when present.
  final bool? installableOverride;

  /// Per-pack version, bumped only when the pack's bytes change.
  /// Never publish different bytes under the same id + version.
  final int version;

  /// Human version label from the catalog (`versionLabel` in JSON).
  /// When null, [versionLabel] derives one from the id family.
  final String? versionLabelOverride;

  /// App feature that can run this pack (`freecoco`, `nara`,
  /// `whisper`, `small100`, ...). Empty for legacy/test packs, where
  /// [effectiveEngine] derives it from the id family.
  final String engine;

  /// Minimum app version that can run this pack (`0.11.0`), or empty
  /// for no extra gate beyond [engine].
  final String minAppVersion;

  /// [engine] when set, else derived from the id family so legacy
  /// packs (and test fixtures with unknown ids, which derive to
  /// themselves) keep a stable value.
  String get effectiveEngine {
    if (engine.isNotEmpty) return engine;
    if (id.startsWith('freecoco-')) return 'freecoco';
    if (id.startsWith('nara-')) return 'nara';
    if (id.startsWith('whisper-')) return 'whisper';
    if (id.startsWith('small100-')) return 'small100';
    return id;
  }

  /// True when this build knows the pack's engine and meets its
  /// [minAppVersion]. Unknown engine / newer minimum means the pack
  /// needs a newer app version and must not be installed here.
  bool compatibleWith(String appVersion) {
    if (!kKnownModelEngines.contains(effectiveEngine)) return false;
    if (minAppVersion.isEmpty) return true;
    return compareVersionStrings(appVersion, minAppVersion) >= 0;
  }

  /// Why this pack cannot run on [appVersion], or null when it can.
  String? incompatibilityReason(String appVersion) {
    if (!kKnownModelEngines.contains(effectiveEngine)) {
      return 'Needs a newer app version (unknown engine '
          '"$effectiveEngine")';
    }
    if (minAppVersion.isNotEmpty &&
        compareVersionStrings(appVersion, minAppVersion) < 0) {
      return 'Needs Mm Speech $minAppVersion or newer '
          '(this is $appVersion)';
    }
    return null;
  }

  bool get installable =>
      installableOverride ??
      (modelsHosted && downloadUrl.isNotEmpty && sha256.length == 64);

  /// Human version label: the catalog's own label when it carries
  /// one, else derived from the pack id family. The Whisper families
  /// are distinguished exactly — small must never read as base, and
  /// the shared vocab belongs to neither size. Unknown ids say so
  /// instead of guessing a version.
  String get versionLabel {
    final override = versionLabelOverride;
    if (override != null && override.isNotEmpty) return override;
    if (id.startsWith('freecoco-')) return 'models-v1';
    if (id.startsWith('nara-mini-')) return 'Nara Mini v1';
    if (id.startsWith('whisper-small-')) {
      return 'Whisper small int8 · pinned revision';
    }
    if (id.startsWith('whisper-tiny-')) {
      return 'Whisper tiny int8 · pinned revision';
    }
    if (id.startsWith('whisper-base-')) {
      return 'Whisper base int8 · pinned revision';
    }
    if (id == 'whisper-vocab') {
      return 'Whisper vocabulary · shared by tiny, base and small';
    }
    if (id.startsWith('small100-')) {
      return 'SMaLL-100 int8 · pinned revision';
    }
    return 'Unversioned catalog pack';
  }

  /// Truncated SHA-256 for display; the full [sha256] stays copyable
  /// in the UI. Short hashes (test fixtures) are shown whole.
  String get sha256Short =>
      sha256.length <= 16 ? sha256 : '${sha256.substring(0, 16)}…';

  String get sizeLabel {
    if (sizeBytes >= 1024 * 1024) {
      return '${(sizeBytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(sizeBytes / 1024).toStringAsFixed(0)} KB';
  }

  factory ModelPack.fromJson(Map<String, dynamic> json) => ModelPack(
    id: json['id'] as String,
    name: json['name'] as String,
    purpose: json['purpose'] as String,
    sizeBytes: (json['sizeBytes'] as num).toInt(),
    sha256: json['sha256'] as String,
    license: json['license'] as String,
    attribution: json['attribution'] as String,
    downloadUrl: json['downloadUrl'] as String? ?? '',
    installableOverride: json['installable'] as bool?,
    version: (json['version'] as num?)?.toInt() ?? 1,
    versionLabelOverride: json['versionLabel'] as String?,
    engine: json['engine'] as String? ?? '',
    minAppVersion: json['minAppVersion'] as String? ?? '',
  );

  /// Catalog JSON shape shared by the Rust mirror, the remote
  /// `models/catalog.json`, and tests. `installable` is only written
  /// when an explicit override exists, so a published catalog never
  /// freezes a hosting flag.
  Map<String, dynamic> toJson() => {
    'id': id,
    'version': version,
    'versionLabel': versionLabel,
    'engine': effectiveEngine,
    'minAppVersion': minAppVersion,
    'name': name,
    'purpose': purpose,
    'sizeBytes': sizeBytes,
    'sha256': sha256,
    'license': license,
    'attribution': attribution,
    'downloadUrl': downloadUrl,
    if (installableOverride != null) 'installable': installableOverride,
  };
}

/// Compare dotted numeric versions (`0.11.0` vs `0.7`): negative when
/// [a] is older, 0 when equal, positive when newer. A leading `v` and
/// `+build` suffix are ignored; unparseable parts count as 0, so a
/// malformed minimum never silently blocks a pack on its own (remote
/// validation rejects malformed minima before they reach here).
int compareVersionStrings(String a, String b) {
  List<int> parts(String raw) {
    var text = raw.trim();
    if (text.startsWith('v') || text.startsWith('V')) {
      text = text.substring(1);
    }
    final plus = text.indexOf('+');
    if (plus >= 0) text = text.substring(0, plus);
    final dash = text.indexOf('-');
    if (dash >= 0) text = text.substring(0, dash);
    return [for (final part in text.split('.')) int.tryParse(part) ?? 0];
  }

  final pa = parts(a);
  final pb = parts(b);
  final length = pa.length > pb.length ? pa.length : pb.length;
  for (var i = 0; i < length; i++) {
    final va = i < pa.length ? pa[i] : 0;
    final vb = i < pb.length ? pb[i] : 0;
    if (va != vb) return va.compareTo(vb);
  }
  return 0;
}

List<ModelPack> parseCatalogJson(String json) {
  final decoded = jsonDecode(json) as List<dynamic>;
  return decoded
      .map((e) => ModelPack.fromJson(e as Map<String, dynamic>))
      .toList();
}

/// Whether the models-v1 release assets are actually live. Mirror of
/// `MODELS_HOSTED` in rust_core/src/catalog.rs — flip both only after
/// the upload is verified to resolve.
const bool modelsHosted = true;

/// Mirror of rust_core/src/catalog.rs. Keep in sync; the catalog test
/// pins the freecoco fp16 checksum/size/URL so drift fails loudly.
const List<ModelPack> fallbackCatalog = [
  ModelPack(
    id: 'freecoco-asr-fp16',
    engine: 'freecoco',
    minAppVersion: '0.2.0',
    name: 'Burmese speech recognition (freecoco, fp16)',
    purpose: 'Dictate + Transcribe/subtitles ASR engine',
    sizeBytes: 39336215,
    sha256: '0c0a365e07eac0939c0a4f996fd6e9dcdbe456e48bdee13b6c213d5f9ae22e40',
    license: 'Apache-2.0',
    attribution:
        'Model by freococo (myanmar_asr), ONNX export by thura2, '
        'fp16 conversion by Mm Speech',
    downloadUrl:
        'https://github.com/hidecard/mm-speech/releases/download/models-v1/freecoco-asr-fp16.onnx',
  ),
  ModelPack(
    id: 'freecoco-vocab',
    engine: 'freecoco',
    minAppVersion: '0.2.0',
    name: 'Burmese syllable vocabulary',
    purpose: 'CTC decoding vocabulary for the ASR engine',
    sizeBytes: 60989,
    sha256: '5154e188dec1e665f0d6411f003ba91bbdf62757f45c5188f39d018e058a4e8e',
    license: 'Apache-2.0',
    attribution: 'Vocabulary by freococo (myanmar_asr)',
    downloadUrl:
        'https://github.com/hidecard/mm-speech/releases/download/models-v1/freecoco-vocab.json',
  ),
  ModelPack(
    id: 'nara-mini-shoon',
    engine: 'nara',
    minAppVersion: '0.3.0',
    name: 'Burmese AI voice — Shoon (Nara Mini v1)',
    purpose: 'Speak text-to-speech voice',
    sizeBytes: 173121142,
    sha256: 'e31d74e809b4129d976c261105a8f9faa7c4cf772738c66f34d0e9cd0e978ce4',
    license: 'Apache-2.0',
    attribution:
        'Nara Mini v1 by Nara contributors (YeeNyunn/nara-mini-v1), '
        'Apache-2.0; adapted from Kokoro, voices developed using VoxCPM2',
    downloadUrl:
        'https://huggingface.co/YeeNyunn/nara-mini-v1/resolve/3bb67349a64aa700c48964687f02c69635d4eeb9/packages/nara-mini-1-shoon.nara',
  ),
  ModelPack(
    id: 'nara-mini-thazin',
    engine: 'nara',
    minAppVersion: '0.3.0',
    name: 'Burmese AI voice — Thazin (Nara Mini v1)',
    purpose: 'Speak text-to-speech voice',
    sizeBytes: 173128771,
    sha256: '7a5ebd0fada86a1c603d644a1964b41602593a59d337ab2b5380fc26225854ea',
    license: 'Apache-2.0',
    attribution:
        'Nara Mini v1 by Nara contributors (YeeNyunn/nara-mini-v1), '
        'Apache-2.0; adapted from Kokoro, voices developed using VoxCPM2',
    downloadUrl:
        'https://huggingface.co/YeeNyunn/nara-mini-v1/resolve/3bb67349a64aa700c48964687f02c69635d4eeb9/packages/nara-mini-1-thazin.nara',
  ),
  ModelPack(
    id: 'nara-mini-ko-banyar',
    engine: 'nara',
    minAppVersion: '0.3.0',
    name: 'Burmese AI voice — Ko Banyar (Nara Mini v1)',
    purpose: 'Speak text-to-speech voice',
    sizeBytes: 173125747,
    sha256: 'dbddc4d0f17787ac4f29806d0c0a05317bc1560acaaf23f5fd56a25e65b31f73',
    license: 'Apache-2.0',
    attribution:
        'Nara Mini v1 by Nara contributors (YeeNyunn/nara-mini-v1), '
        'Apache-2.0; adapted from Kokoro, voices developed using VoxCPM2',
    downloadUrl:
        'https://huggingface.co/YeeNyunn/nara-mini-v1/resolve/3bb67349a64aa700c48964687f02c69635d4eeb9/packages/nara-mini-1-ko-banyar.nara',
  ),
  ModelPack(
    id: 'nara-mini-htet-myat',
    engine: 'nara',
    minAppVersion: '0.3.0',
    name: 'Burmese AI voice — Htet Myat (Nara Mini v1)',
    purpose: 'Speak text-to-speech voice',
    sizeBytes: 173127303,
    sha256: 'e8eb76f4f08e5f5863ecb0153e7bde346e54b3eb5478c37c08ce4eb0a773a919',
    license: 'Apache-2.0',
    attribution:
        'Nara Mini v1 by Nara contributors (YeeNyunn/nara-mini-v1), '
        'Apache-2.0; adapted from Kokoro, voices developed using VoxCPM2',
    downloadUrl:
        'https://huggingface.co/YeeNyunn/nara-mini-v1/resolve/3bb67349a64aa700c48964687f02c69635d4eeb9/packages/nara-mini-1-htet-myat.nara',
  ),
  // Whisper-base int8 (v0.6.0 other-language Transcribe). Mirror of
  // catalog.rs; pinned HF revision, hashes verified 2026-12-17.
  ModelPack(
    id: 'whisper-base-encoder',
    engine: 'whisper',
    minAppVersion: '0.6.0',
    name: 'Other-language speech recognition — Whisper base encoder (int8)',
    purpose: 'Transcribe English/Chinese/Japanese/Korean/Thai audio/video',
    sizeBytes: 23201314,
    sha256: '5862993336bf33acd23736071aae2b32261d3b1b2f37780194460d4ef974dd46',
    license: 'Apache-2.0 (weights and ONNX export, both cards verified)',
    attribution:
        'Whisper by OpenAI (Apache-2.0 model card), int8 ONNX export by onnx-community (Apache-2.0 card)',
    downloadUrl:
        'https://huggingface.co/onnx-community/whisper-base/resolve/27a07b4b52b3a4c5886134bb4320e93e1a4bbc7c/onnx/encoder_model_quantized.onnx',
  ),
  ModelPack(
    id: 'whisper-base-decoder',
    engine: 'whisper',
    minAppVersion: '0.6.0',
    name: 'Other-language speech recognition — Whisper base decoder (int8)',
    purpose: 'Transcribe English/Chinese/Japanese/Korean/Thai audio/video',
    sizeBytes: 53693315,
    sha256: 'fa3ef9902734ce5ae6f9ef2bdb2ba9a6c4b5785b09f4f420ce036573dc9d090b',
    license: 'Apache-2.0 (weights and ONNX export, both cards verified)',
    attribution:
        'Whisper by OpenAI (Apache-2.0 model card), int8 ONNX export by onnx-community (Apache-2.0 card)',
    downloadUrl:
        'https://huggingface.co/onnx-community/whisper-base/resolve/27a07b4b52b3a4c5886134bb4320e93e1a4bbc7c/onnx/decoder_model_merged_quantized.onnx',
  ),
  ModelPack(
    id: 'whisper-vocab',
    engine: 'whisper',
    minAppVersion: '0.6.0',
    name: 'Whisper multilingual vocabulary',
    purpose: 'Decoding vocabulary for other-language transcription',
    sizeBytes: 1036584,
    sha256: '50d6a919f0a0601d56a04eb583c780d18553aa388254ba3158eb6a00f13e2c1a',
    license: 'Apache-2.0 (weights and ONNX export, both cards verified)',
    attribution:
        'Whisper by OpenAI (Apache-2.0 model card), ONNX export by onnx-community (Apache-2.0 card)',
    downloadUrl:
        'https://huggingface.co/onnx-community/whisper-base/resolve/27a07b4b52b3a4c5886134bb4320e93e1a4bbc7c/vocab.json',
  ),
  // Whisper-small int8 quality pack (v0.11.0). Mirror of catalog.rs;
  // pinned HF revision 36050c46d777d46dc4b5f43f6d90574fc38f8732,
  // sizes/hashes verified 2026-12-17 via HF LFS metadata
  // (docs/MODEL-UPDATES.md section 1). Shares whisper-vocab
  // (byte-identical vocab.json). New download 249,077,005 B; with
  // vocab 250,113,589 B. Phone speed/RAM and the accuracy gain are
  // NOT measured yet; never marketed for Burmese.
  ModelPack(
    id: 'whisper-small-encoder',
    engine: 'whisper',
    minAppVersion: '0.11.0',
    name:
        'Other-language speech recognition, quality — Whisper small encoder (int8)',
    purpose:
        'Transcribe English/Chinese/Japanese/Korean/Thai audio/video, '
        'higher accuracy than base (expected, not yet measured)',
    sizeBytes: 92326160,
    sha256: 'a43a83f3c5361cd591cfa7c36f14b43cf7cb22f47a415cc14a8d557be800fa92',
    license: 'Apache-2.0 (weights; ONNX export repo states no licence)',
    attribution:
        'Whisper by OpenAI (Apache-2.0 model card), int8 ONNX export '
        'by onnx-community (export repo states no licence of its own)',
    downloadUrl:
        'https://huggingface.co/onnx-community/whisper-small/resolve/36050c46d777d46dc4b5f43f6d90574fc38f8732/onnx/encoder_model_quantized.onnx',
  ),
  ModelPack(
    id: 'whisper-small-decoder',
    engine: 'whisper',
    minAppVersion: '0.11.0',
    name:
        'Other-language speech recognition, quality — Whisper small decoder (int8)',
    purpose:
        'Transcribe English/Chinese/Japanese/Korean/Thai audio/video, '
        'higher accuracy than base (expected, not yet measured)',
    sizeBytes: 156750845,
    sha256: 'ec07c3cbb64172c39791e26ee870a65ac22b458c36722bfe2776b3dbf741e0c9',
    license: 'Apache-2.0 (weights; ONNX export repo states no licence)',
    attribution:
        'Whisper by OpenAI (Apache-2.0 model card), int8 ONNX export '
        'by onnx-community (export repo states no licence of its own)',
    downloadUrl:
        'https://huggingface.co/onnx-community/whisper-small/resolve/36050c46d777d46dc4b5f43f6d90574fc38f8732/onnx/decoder_model_merged_quantized.onnx',
  ),
  // Whisper-tiny int8 fast pack (v1.0.1). Pinned HF revision
  // ff4177021cc41f7db950912b73ea4fdf7d01d8e7; sizes/hashes verified
  // 2026-12-17 (docs/MODEL-UPDATES.md section 4). Shares whisper-vocab.
  // New download 40,844,231 B; with vocab 41,880,815 B. Fastest and
  // smallest, lower accuracy than base (not measured in Mm Speech);
  // never used for Burmese. Licence labelled exactly as small.
  ModelPack(
    id: 'whisper-tiny-encoder',
    engine: 'whisper',
    minAppVersion: '1.0.1',
    name:
        'Other-language speech recognition, fast — Whisper tiny encoder (int8)',
    purpose:
        'Transcribe English/Chinese/Japanese/Korean/Thai audio/video, '
        'fastest, lower accuracy than base',
    sizeBytes: 10124990,
    sha256: '2af4a414ca47aa30f61246017e5fe82b0a8d229281d1255ba666a2a7f6b84d19',
    license: 'Apache-2.0 (weights; ONNX export repo states no licence)',
    attribution:
        'Whisper by OpenAI (Apache-2.0 model card), int8 ONNX export '
        'by onnx-community (export repo states no licence of its own)',
    downloadUrl:
        'https://huggingface.co/onnx-community/whisper-tiny/resolve/ff4177021cc41f7db950912b73ea4fdf7d01d8e7/onnx/encoder_model_quantized.onnx',
  ),
  ModelPack(
    id: 'whisper-tiny-decoder',
    engine: 'whisper',
    minAppVersion: '1.0.1',
    name:
        'Other-language speech recognition, fast — Whisper tiny decoder (int8)',
    purpose:
        'Transcribe English/Chinese/Japanese/Korean/Thai audio/video, '
        'fastest, lower accuracy than base',
    sizeBytes: 30719241,
    sha256: '25e807a962b6349356d0ea5d0dfe530b7e5bf0e2a484aeca0359d03143faddd3',
    license: 'Apache-2.0 (weights; ONNX export repo states no licence)',
    attribution:
        'Whisper by OpenAI (Apache-2.0 model card), int8 ONNX export '
        'by onnx-community (export repo states no licence of its own)',
    downloadUrl:
        'https://huggingface.co/onnx-community/whisper-tiny/resolve/ff4177021cc41f7db950912b73ea4fdf7d01d8e7/onnx/decoder_model_merged_quantized.onnx',
  ),
  // SMaLL-100 int8 (v0.6.0 translate into Myanmar, MIT). Mirror of
  // catalog.rs; pinned HF revision, hashes verified 2026-12-17.
  ModelPack(
    id: 'small100-encoder',
    engine: 'small100',
    minAppVersion: '0.6.0',
    name: 'Translate to Myanmar — SMaLL-100 encoder (int8)',
    purpose: 'Translate other-language transcripts/subtitles into Myanmar',
    sizeBytes: 287317499,
    sha256: 'a130f553106646e56c1908094074f354353c45d86b3e8d222b037784035e6dcd',
    license: 'MIT',
    attribution:
        'SMaLL-100 by Alireza Mohammadshahi et al. (MIT), int8 ONNX export by casawolice (MIT)',
    downloadUrl:
        'https://huggingface.co/casawolice/small100-onnx/resolve/5c2c73ac70bee9c58f5a7ac5e84a36bee25db8ee/onnx/encoder_model.onnx',
  ),
  ModelPack(
    id: 'small100-decoder',
    engine: 'small100',
    minAppVersion: '0.6.0',
    name: 'Translate to Myanmar — SMaLL-100 decoder (int8)',
    purpose: 'Translate other-language transcripts/subtitles into Myanmar',
    sizeBytes: 321741340,
    sha256: 'f966ce4f1f484c2307dc007ef0beadc3a1651220c1ff9b33ea8dddbce468a4b0',
    license: 'MIT',
    attribution:
        'SMaLL-100 by Alireza Mohammadshahi et al. (MIT), int8 ONNX export by casawolice (MIT)',
    downloadUrl:
        'https://huggingface.co/casawolice/small100-onnx/resolve/5c2c73ac70bee9c58f5a7ac5e84a36bee25db8ee/onnx/decoder_model_merged.onnx',
  ),
  ModelPack(
    id: 'small100-tokenizer',
    engine: 'small100',
    minAppVersion: '0.6.0',
    name: 'SMaLL-100 tokenizer',
    purpose: 'Tokenization for translation into Myanmar',
    sizeBytes: 5807639,
    sha256: 'e4fb8024a6278640a0e4a2f813e4ed4e0b531cadb12a54e10283a2ed5faf6bf3',
    license: 'MIT',
    attribution:
        'SMaLL-100 by Alireza Mohammadshahi et al. (MIT), ONNX export by casawolice (MIT)',
    downloadUrl:
        'https://huggingface.co/casawolice/small100-onnx/resolve/5c2c73ac70bee9c58f5a7ac5e84a36bee25db8ee/tokenizer.json',
  ),
];
