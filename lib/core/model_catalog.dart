/// Model pack catalog types. The Rust core is the source of truth
/// (`model_catalog_json`); [fallbackCatalog] mirrors it for when the
/// native library cannot load, so the Models screen stays honest either
/// way. A pack is installable only with a verified URL + SHA-256.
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
  });

  final String id;
  final String name;
  final String purpose;
  final int sizeBytes;
  final String sha256;
  final String license;
  final String attribution;

  /// Empty while the pack is not hosted yet — never a guessed URL.
  final String downloadUrl;

  bool get installable => downloadUrl.isNotEmpty && sha256.length == 64;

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
  );
}

List<ModelPack> parseCatalogJson(String json) {
  final decoded = jsonDecode(json) as List<dynamic>;
  return decoded
      .map((e) => ModelPack.fromJson(e as Map<String, dynamic>))
      .toList();
}

/// Mirror of rust_core/src/catalog.rs. Keep in sync; the catalog test
/// pins the freecoco fp16 checksum/size so drift fails loudly.
/// Hosting the fp16 pack is the M2 entry task — until then these packs
/// are honestly not installable.
const List<ModelPack> fallbackCatalog = [
  ModelPack(
    id: 'freecoco-asr-fp16',
    name: 'Burmese speech recognition (freecoco, fp16)',
    purpose: 'Dictate + Transcribe/subtitles ASR engine',
    sizeBytes: 39336215,
    sha256: '0c0a365e07eac0939c0a4f996fd6e9dcdbe456e48bdee13b6c213d5f9ae22e40',
    license: 'Apache-2.0',
    attribution: 'Model by freococo (myanmar_asr), ONNX export by thura2',
    downloadUrl: '',
  ),
  ModelPack(
    id: 'freecoco-vocab',
    name: 'Burmese syllable vocabulary',
    purpose: 'CTC decoding vocabulary for the ASR engine',
    sizeBytes: 60989,
    sha256: '5154e188dec1e665f0d6411f003ba91bbdf62757f45c5188f39d018e058a4e8e',
    license: 'Apache-2.0',
    attribution: 'Vocabulary by freococo (myanmar_asr)',
    downloadUrl: '',
  ),
];
