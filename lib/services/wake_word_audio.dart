import 'dart:typed_data';

/// Turns the little-endian PCM16 chunks produced by `record` into the
/// [-1, 1] float samples sherpa-onnx's feature extractor expects.
///
/// `record` normally hands out an even number of bytes per chunk, but a
/// platform buffer boundary is allowed to split a sample. [Pcm16Framer]
/// carries the odd trailing byte into the next chunk instead of dropping it,
/// so the audio stream never goes out of phase.
class Pcm16Framer {
  final BytesBuilder _pending = BytesBuilder(copy: true);

  /// Whether a byte is waiting for its partner in the next chunk.
  bool get hasPendingByte => _pending.isNotEmpty;

  /// Converts [chunk] and returns the samples that are now complete.
  Float32List add(Uint8List chunk) {
    if (chunk.isEmpty) return Float32List(0);

    // Fast path: nothing was carried over. Even chunks convert whole; for an
    // odd chunk, convert the complete samples and keep the last byte.
    if (_pending.isEmpty) {
      if (chunk.length.isEven) return pcm16ToFloat32(chunk);
      _pending.addByte(chunk.last);
      return pcm16ToFloat32(Uint8List.sublistView(chunk, 0, chunk.length - 1));
    }

    _pending.add(chunk);
    final bytes = _pending.takeBytes();
    final evenLength = bytes.length & ~1;
    if (evenLength < bytes.length) {
      _pending.add(Uint8List.sublistView(bytes, evenLength));
    }
    return pcm16ToFloat32(Uint8List.sublistView(bytes, 0, evenLength));
  }

  /// Drops a carried byte, for a fresh utterance.
  void reset() => _pending.clear();
}

/// Converts little-endian PCM16 bytes to floats in [-1, 1].
///
/// A trailing odd byte is ignored; use [Pcm16Framer] when reading a stream so
/// that byte is not lost.
Float32List pcm16ToFloat32(Uint8List bytes) {
  final count = bytes.lengthInBytes ~/ 2;
  if (count == 0) return Float32List(0);
  final data = ByteData.sublistView(bytes, 0, count * 2);
  final samples = Float32List(count);
  for (var i = 0; i < count; i++) {
    samples[i] = data.getInt16(i * 2, Endian.little) / 32768.0;
  }
  return samples;
}
