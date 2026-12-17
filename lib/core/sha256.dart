/// Minimal pure-Dart SHA-256 (FIPS 180-4), used to verify downloaded
/// on-device AI model files before they are cached.
///
/// Implemented locally so Mm Speech needs no pub.dev dependency for model
/// verification. Correctness is pinned by known-answer tests
/// (test/model_manager_test.dart) using the standard test vectors.
library;

import 'dart:typed_data';

const List<int> _k = [
  0x428a2f98,
  0x71374491,
  0xb5c0fbcf,
  0xe9b5dba5,
  0x3956c25b,
  0x59f111f1,
  0x923f82a4,
  0xab1c5ed5,
  0xd807aa98,
  0x12835b01,
  0x243185be,
  0x550c7dc3,
  0x72be5d74,
  0x80deb1fe,
  0x9bdc06a7,
  0xc19bf174,
  0xe49b69c1,
  0xefbe4786,
  0x0fc19dc6,
  0x240ca1cc,
  0x2de92c6f,
  0x4a7484aa,
  0x5cb0a9dc,
  0x76f988da,
  0x983e5152,
  0xa831c66d,
  0xb00327c8,
  0xbf597fc7,
  0xc6e00bf3,
  0xd5a79147,
  0x06ca6351,
  0x14292967,
  0x27b70a85,
  0x2e1b2138,
  0x4d2c6dfc,
  0x53380d13,
  0x650a7354,
  0x766a0abb,
  0x81c2c92e,
  0x92722c85,
  0xa2bfe8a1,
  0xa81a664b,
  0xc24b8b70,
  0xc76c51a3,
  0xd192e819,
  0xd6990624,
  0xf40e3585,
  0x106aa070,
  0x19a4c116,
  0x1e376c08,
  0x2748774c,
  0x34b0bcb5,
  0x391c0cb3,
  0x4ed8aa4a,
  0x5b9cca4f,
  0x682e6ff3,
  0x748f82ee,
  0x78a5636f,
  0x84c87814,
  0x8cc70208,
  0x90befffa,
  0xa4506ceb,
  0xbef9a3f7,
  0xc67178f2,
];

int _rotr(int x, int n) => ((x >> n) | (x << (32 - n))) & 0xffffffff;

/// Incremental SHA-256 hasher: feed chunks with [add] (any size, any
/// split), then read [digestHex]/[digestBytes] once. Lets the model
/// manager hash a 600 MB pack from a file stream instead of loading
/// the whole file into memory. Correctness is pinned against the
/// one-shot vectors and chunked-vs-whole equality in tests.
class Sha256 {
  final List<int> _h = [
    0x6a09e667,
    0xbb67ae85,
    0x3c6ef372,
    0xa54ff53a,
    0x510e527f,
    0x9b05688c,
    0x1f83d9ab,
    0x5be0cd19,
  ];
  final Uint8List _block = Uint8List(64);
  int _blockLength = 0;
  int _totalLength = 0;
  bool _finished = false;

  /// Total bytes fed so far.
  int get length => _totalLength;

  void add(List<int> chunk) {
    if (_finished) throw StateError('Sha256 already finished');
    _totalLength += chunk.length;
    var offset = 0;
    if (_blockLength > 0) {
      final take = chunk.length < 64 - _blockLength
          ? chunk.length
          : 64 - _blockLength;
      _block.setRange(_blockLength, _blockLength + take, chunk);
      _blockLength += take;
      offset += take;
      if (_blockLength == 64) {
        _compress(_block, 0);
        _blockLength = 0;
      }
    }
    while (chunk.length - offset >= 64) {
      // Compress straight out of the caller's chunk when possible.
      if (chunk is Uint8List) {
        _compress(chunk, offset);
      } else {
        _block.setRange(0, 64, chunk, offset);
        _compress(_block, 0);
      }
      offset += 64;
    }
    if (offset < chunk.length) {
      _block.setRange(0, chunk.length - offset, chunk, offset);
      _blockLength = chunk.length - offset;
    }
  }

  void _compress(Uint8List data, int offset) {
    final view = ByteData.view(data.buffer, data.offsetInBytes + offset, 64);
    final w = List<int>.filled(64, 0);
    for (var i = 0; i < 16; i++) {
      w[i] = view.getUint32(i * 4, Endian.big);
    }
    for (var i = 16; i < 64; i++) {
      final s0 = _rotr(w[i - 15], 7) ^ _rotr(w[i - 15], 18) ^ (w[i - 15] >> 3);
      final s1 = _rotr(w[i - 2], 17) ^ _rotr(w[i - 2], 19) ^ (w[i - 2] >> 10);
      w[i] = (w[i - 16] + s0 + w[i - 7] + s1) & 0xffffffff;
    }
    var a = _h[0], b = _h[1], c = _h[2], d = _h[3];
    var e = _h[4], f = _h[5], g = _h[6], hh = _h[7];
    for (var i = 0; i < 64; i++) {
      final s1 = _rotr(e, 6) ^ _rotr(e, 11) ^ _rotr(e, 25);
      final ch = (e & f) ^ ((~e & 0xffffffff) & g);
      final temp1 = (hh + s1 + ch + _k[i] + w[i]) & 0xffffffff;
      final s0 = _rotr(a, 2) ^ _rotr(a, 13) ^ _rotr(a, 22);
      final maj = (a & b) ^ (a & c) ^ (b & c);
      final temp2 = (s0 + maj) & 0xffffffff;
      hh = g;
      g = f;
      f = e;
      e = (d + temp1) & 0xffffffff;
      d = c;
      c = b;
      b = a;
      a = (temp1 + temp2) & 0xffffffff;
    }
    _h[0] = (_h[0] + a) & 0xffffffff;
    _h[1] = (_h[1] + b) & 0xffffffff;
    _h[2] = (_h[2] + c) & 0xffffffff;
    _h[3] = (_h[3] + d) & 0xffffffff;
    _h[4] = (_h[4] + e) & 0xffffffff;
    _h[5] = (_h[5] + f) & 0xffffffff;
    _h[6] = (_h[6] + g) & 0xffffffff;
    _h[7] = (_h[7] + hh) & 0xffffffff;
  }

  /// Final digest. Callable once; further [add] throws.
  Uint8List digestBytes() {
    if (_finished) throw StateError('Sha256 already finished');
    _finished = true;
    final bitLength = _totalLength * 8;
    final tail = Uint8List(128);
    tail.setRange(0, _blockLength, _block);
    tail[_blockLength] = 0x80;
    final tailLength = _blockLength < 56 ? 64 : 128;
    ByteData.view(tail.buffer).setUint64(tailLength - 8, bitLength, Endian.big);
    _compress(tail, 0);
    if (tailLength == 128) _compress(tail, 64);
    final out = Uint8List(32);
    final outView = ByteData.view(out.buffer);
    for (var i = 0; i < 8; i++) {
      outView.setUint32(i * 4, _h[i], Endian.big);
    }
    return out;
  }

  String digestHex() =>
      digestBytes().map((b) => b.toRadixString(16).padLeft(2, '0')).join();
}

/// SHA-256 digest of [data] as 32 bytes.
Uint8List sha256Bytes(List<int> data) => (Sha256()..add(data)).digestBytes();

/// SHA-256 of [data] as a lowercase hex string.
String sha256Hex(List<int> data) => (Sha256()..add(data)).digestHex();
