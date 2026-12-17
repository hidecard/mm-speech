/// Model pack catalog types. The Rust core is the source of truth
/// (`model_catalog_json`); [fallbackCatalog] mirrors it for when the
/// native library cannot load, so the Models screen stays honest either
/// way. URLs are final (models-v1 release assets) but a pack is only
/// installable once the upload is verified live — see [modelsHosted].
library;

import 'dart:convert';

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

  bool get installable =>
      installableOverride ??
      (modelsHosted && downloadUrl.isNotEmpty && sha256.length == 64);

  /// Human version label derived from the pack id family only — the
  /// catalog carries no separate version field, so nothing here is
  /// invented: freecoco packs ship in the `models-v1` release, Nara
  /// packs are Nara Mini v1, Whisper packs are the pinned-revision
  /// base int8 export, and SMaLL-100 packs are the pinned-revision
  /// int8 export. Unknown ids say so instead of guessing a version.
  String get versionLabel {
    if (id.startsWith('freecoco-')) return 'models-v1';
    if (id.startsWith('nara-mini-')) return 'Nara Mini v1';
    if (id.startsWith('whisper-')) {
      return 'Whisper base int8 · pinned revision';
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
  );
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
    name: 'Burmese AI voice — Shoon (Nara Mini v1)',
    purpose: 'Speak text-to-speech voice',
    sizeBytes: 173121142,
    sha256: 'e31d74e809b4129d976c261105a8f9faa7c4cf772738c66f34d0e9cd0e978ce4',
    license: 'Apache-2.0',
    attribution:
        'Nara Mini v1 by Nara contributors (YeeNyunn/nara-mini-v1), '
        'Apache-2.0; adapted from Kokoro, voices developed using VoxCPM2',
    downloadUrl:
        'https://huggingface.co/YeeNyunn/nara-mini-v1/resolve/main/packages/nara-mini-1-shoon.nara',
  ),
  ModelPack(
    id: 'nara-mini-thazin',
    name: 'Burmese AI voice — Thazin (Nara Mini v1)',
    purpose: 'Speak text-to-speech voice',
    sizeBytes: 173128771,
    sha256: '7a5ebd0fada86a1c603d644a1964b41602593a59d337ab2b5380fc26225854ea',
    license: 'Apache-2.0',
    attribution:
        'Nara Mini v1 by Nara contributors (YeeNyunn/nara-mini-v1), '
        'Apache-2.0; adapted from Kokoro, voices developed using VoxCPM2',
    downloadUrl:
        'https://huggingface.co/YeeNyunn/nara-mini-v1/resolve/main/packages/nara-mini-1-thazin.nara',
  ),
  ModelPack(
    id: 'nara-mini-ko-banyar',
    name: 'Burmese AI voice — Ko Banyar (Nara Mini v1)',
    purpose: 'Speak text-to-speech voice',
    sizeBytes: 173125747,
    sha256: 'dbddc4d0f17787ac4f29806d0c0a05317bc1560acaaf23f5fd56a25e65b31f73',
    license: 'Apache-2.0',
    attribution:
        'Nara Mini v1 by Nara contributors (YeeNyunn/nara-mini-v1), '
        'Apache-2.0; adapted from Kokoro, voices developed using VoxCPM2',
    downloadUrl:
        'https://huggingface.co/YeeNyunn/nara-mini-v1/resolve/main/packages/nara-mini-1-ko-banyar.nara',
  ),
  ModelPack(
    id: 'nara-mini-htet-myat',
    name: 'Burmese AI voice — Htet Myat (Nara Mini v1)',
    purpose: 'Speak text-to-speech voice',
    sizeBytes: 173127303,
    sha256: 'e8eb76f4f08e5f5863ecb0153e7bde346e54b3eb5478c37c08ce4eb0a773a919',
    license: 'Apache-2.0',
    attribution:
        'Nara Mini v1 by Nara contributors (YeeNyunn/nara-mini-v1), '
        'Apache-2.0; adapted from Kokoro, voices developed using VoxCPM2',
    downloadUrl:
        'https://huggingface.co/YeeNyunn/nara-mini-v1/resolve/main/packages/nara-mini-1-htet-myat.nara',
  ),
  // Whisper-base int8 (v0.6.0 other-language Transcribe). Mirror of
  // catalog.rs; pinned HF revision, hashes verified 2026-12-17.
  ModelPack(
    id: 'whisper-base-encoder',
    name: 'Other-language speech recognition — Whisper base encoder (int8)',
    purpose: 'Transcribe English/Chinese/Japanese/Korean/Thai audio/video',
    sizeBytes: 23201314,
    sha256: '5862993336bf33acd23736071aae2b32261d3b1b2f37780194460d4ef974dd46',
    license: 'MIT (weights) / Apache-2.0 (ONNX export)',
    attribution:
        'Whisper by OpenAI (MIT), int8 ONNX export by onnx-community (Apache-2.0)',
    downloadUrl:
        'https://huggingface.co/onnx-community/whisper-base/resolve/27a07b4b52b3a4c5886134bb4320e93e1a4bbc7c/onnx/encoder_model_quantized.onnx',
  ),
  ModelPack(
    id: 'whisper-base-decoder',
    name: 'Other-language speech recognition — Whisper base decoder (int8)',
    purpose: 'Transcribe English/Chinese/Japanese/Korean/Thai audio/video',
    sizeBytes: 53693315,
    sha256: 'fa3ef9902734ce5ae6f9ef2bdb2ba9a6c4b5785b09f4f420ce036573dc9d090b',
    license: 'MIT (weights) / Apache-2.0 (ONNX export)',
    attribution:
        'Whisper by OpenAI (MIT), int8 ONNX export by onnx-community (Apache-2.0)',
    downloadUrl:
        'https://huggingface.co/onnx-community/whisper-base/resolve/27a07b4b52b3a4c5886134bb4320e93e1a4bbc7c/onnx/decoder_model_merged_quantized.onnx',
  ),
  ModelPack(
    id: 'whisper-vocab',
    name: 'Whisper multilingual vocabulary',
    purpose: 'Decoding vocabulary for other-language transcription',
    sizeBytes: 1036584,
    sha256: '50d6a919f0a0601d56a04eb583c780d18553aa388254ba3158eb6a00f13e2c1a',
    license: 'MIT (weights) / Apache-2.0 (ONNX export)',
    attribution:
        'Whisper by OpenAI (MIT), ONNX export by onnx-community (Apache-2.0)',
    downloadUrl:
        'https://huggingface.co/onnx-community/whisper-base/resolve/27a07b4b52b3a4c5886134bb4320e93e1a4bbc7c/vocab.json',
  ),
  // SMaLL-100 int8 (v0.6.0 translate into Myanmar, MIT). Mirror of
  // catalog.rs; pinned HF revision, hashes verified 2026-12-17.
  ModelPack(
    id: 'small100-encoder',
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
