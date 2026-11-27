import 'dart:math' as math;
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

/// Brings quiet microphone audio up to the level the keyword spotter expects,
/// and leaves loud audio alone.
///
/// A phone held at arm's length, or the platform's speech source turning its
/// own gain down to reject a noisy room, delivers "SeeRuta" far below full
/// scale. The spotter is not level-invariant: measured on the bundled model
/// with the word scaled down, clean detections fell from 10/10 at full level
/// to 8/10 at -20 dBFS peak, 3/10 at -31 dBFS and 0/10 at -41 dBFS. The same
/// model with this leveler in front detected 10/10, 10/10, 10/10 and 9/10.
/// See `assets/models/kws/README.md`.
///
/// It is a slow automatic gain, not an AGC for listening: 20 ms blocks, an
/// exponential level estimate, gain toward [targetRms] capped at [maxGain],
/// and the gain change itself smoothed so a word does not pump. Gain only goes
/// up (quiet rooms were the problem; loud input is already fine), and blocks
/// below [gateRms] hold the current gain instead of amplifying silence.
class InputLeveler {
  InputLeveler({
    this.targetRms = 0.05,
    this.maxGain = 32,
    this.gateRms = 3e-4,
  });

  /// 20 ms at 16 kHz, the smallest window with a stable level estimate.
  static const int blockSize = 320;

  /// Speech the model handles well measures 0.04-0.07 RMS on the bundled
  /// clips, so 0.05 restores a quiet word to the level it was trained on.
  final double targetRms;

  /// +30 dB. 16x (+24 dB) was measured too and left the quietest input at
  /// 6/10 clean; 32x recovers 9/10 there, and noise-only clips still never
  /// woke (0/14) even with a quiet room lifted to speech level.
  final double maxGain;

  /// About -70 dBFS: below this the microphone is hearing noise, not a voice.
  final double gateRms;

  double _level = 0;
  double _gain = 1;
  Float32List _carry = Float32List(0);

  /// Gain currently applied, 1 or more. Exposed for tests and diagnostics.
  double get gain => _gain;

  /// Returns the leveled samples. Only complete 20 ms blocks come out, so the
  /// tail of a chunk is held for the next call (at most 20 ms of latency).
  Float32List add(Float32List samples) {
    if (samples.isEmpty) return samples;

    final total = _carry.length + samples.length;
    final blocks = total ~/ blockSize;
    if (blocks == 0) {
      final merged = Float32List(total)
        ..setRange(0, _carry.length, _carry)
        ..setRange(_carry.length, total, samples);
      _carry = merged;
      return Float32List(0);
    }

    final work = Float32List(total)..setRange(0, _carry.length, _carry);
    work.setRange(_carry.length, total, samples);
    final end = blocks * blockSize;
    for (var start = 0; start < end; start += blockSize) {
      _processBlock(work, start);
    }
    _carry = Float32List(end == total ? 0 : total - end)
      ..setRange(0, total - end, Float32List.sublistView(work, end));
    return Float32List.sublistView(work, 0, end);
  }

  void _processBlock(Float32List block, int start) {
    var sum = 0.0;
    final stop = start + blockSize;
    for (var i = start; i < stop; i++) {
      sum += block[i] * block[i];
    }
    final rms = math.sqrt(sum / blockSize);
    _level = _level == 0 ? rms : 0.9 * _level + 0.1 * rms;

    // Hold during silence. Resetting to 1 there would make the gain jump at
    // the start of every word.
    final want = _level < gateRms
        ? _gain
        : math.min(maxGain, math.max(1.0, targetRms / _level));
    _gain += 0.25 * (want - _gain);

    for (var i = start; i < stop; i++) {
      final scaled = block[i] * _gain;
      block[i] = scaled > 1.0 ? 1.0 : (scaled < -1.0 ? -1.0 : scaled);
    }
  }

  /// Forgets the estimate and the pending tail, for a fresh stream.
  void reset() {
    _level = 0;
    _gain = 1;
    _carry = Float32List(0);
  }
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
