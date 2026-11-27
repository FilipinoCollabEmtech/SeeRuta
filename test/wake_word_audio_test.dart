import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:seeruta/services/wake_word_audio.dart';

Float32List _sine({required double amplitude, required int blocks}) {
  final samples = Float32List(blocks * InputLeveler.blockSize);
  for (var i = 0; i < samples.length; i++) {
    samples[i] = amplitude * math.sin(2 * math.pi * 220 * i / 16000);
  }
  return samples;
}

List<double> _collect(InputLeveler leveler, Float32List samples) {
  final out = <double>[];
  for (var offset = 0; offset < samples.length; offset += 1600) {
    final end = math.min(offset + 1600, samples.length);
    out.addAll(leveler.add(Float32List.sublistView(samples, offset, end)));
  }
  return out;
}

double _rms(List<double> samples, int fromBlock) {
  final start = fromBlock * InputLeveler.blockSize;
  var sum = 0.0;
  for (var i = start; i < samples.length; i++) {
    sum += samples[i] * samples[i];
  }
  return math.sqrt(sum / (samples.length - start));
}

void main() {
  test('pcm16 is little-endian and scaled to full range', () {
    final bytes = Uint8List.fromList([
      0x00, 0x00, // 0
      0xFF, 0x7F, // 32767
      0x00, 0x80, // -32768
      0x00, 0x40, // 16384
    ]);

    final samples = pcm16ToFloat32(bytes);

    expect(samples.length, 4);
    expect(samples[0], 0.0);
    expect(samples[1], closeTo(1.0, 1e-4));
    expect(samples[2], -1.0);
    expect(samples[3], closeTo(0.5, 1e-4));
  });

  test('a trailing odd byte is ignored by the one-shot converter', () {
    final samples = pcm16ToFloat32(Uint8List.fromList([0x00, 0x40, 0x7F]));

    expect(samples.length, 1);
    expect(samples[0], closeTo(0.5, 1e-4));
  });

  test('the framer carries a sample split across two chunks', () {
    final framer = Pcm16Framer();

    // First half of 16384 (0x4000), then its high byte and a complete -32768.
    final first = framer.add(Uint8List.fromList([0x00, 0x40, 0x00]));
    expect(first.length, 1);
    expect(first[0], closeTo(0.5, 1e-4));
    expect(framer.hasPendingByte, isTrue);

    final second = framer.add(Uint8List.fromList([0x80, 0x00, 0x80]));
    expect(second.length, 2);
    expect(second[0], -1.0);
    expect(second[1], -1.0);
    expect(framer.hasPendingByte, isFalse);
  });

  test('normal-level speech passes through untouched', () {
    final leveler = InputLeveler();
    final loud = _sine(amplitude: 0.4, blocks: 50);

    final out = _collect(leveler, loud);

    expect(leveler.gain, closeTo(1.0, 0.01));
    expect(_rms(out, 40), closeTo(_rms(loud, 40), 0.01));
  });

  test('a quiet word is turned up toward the speech level', () {
    final leveler = InputLeveler();
    // 0.01 peak sine = about 0.0071 RMS, roughly -43 dBFS: a phone across
    // the room. The model treated that as near-silence before this change.
    final quiet = _sine(amplitude: 0.01, blocks: 50);

    final out = _collect(leveler, quiet);

    expect(leveler.gain, greaterThan(4.0));
    expect(_rms(out, 40), greaterThan(_rms(quiet, 40) * 4));
    expect(_rms(out, 40), closeTo(0.05, 0.02));
  });

  test('a rising gain cannot drive the output past full scale', () {
    final leveler = InputLeveler(maxGain: 8);
    _collect(leveler, _sine(amplitude: 0.002, blocks: 100));
    expect(leveler.gain, closeTo(8.0, 0.01));

    // A loud syllable arrives while the gain is still up: clamped, not wrapped.
    final out = _collect(leveler, _sine(amplitude: 0.9, blocks: 5));

    expect(out.any((sample) => sample.abs() > 0.99), isTrue,
        reason: 'the clamp must actually be reached');
    expect(out.every((sample) => sample >= -1.0 && sample <= 1.0), isTrue);
  });

  test('silence and room noise do not get amplified', () {
    final leveler = InputLeveler();

    final silence = _collect(leveler, Float32List(3200));
    expect(leveler.gain, 1.0);
    expect(silence.every((sample) => sample == 0), isTrue);

    final hiss = Float32List(3200);
    for (var i = 0; i < hiss.length; i++) {
      hiss[i] = (i.isEven ? 1 : -1) * 2e-5; // -94 dBFS
    }
    _collect(leveler, hiss);
    expect(leveler.gain, 1.0);
  });

  test('chunk boundaries do not change the result', () {
    final whole = InputLeveler();
    final pieces = InputLeveler();
    final signal = _sine(amplitude: 0.01, blocks: 30);

    final expected = _collect(whole, signal);

    final actual = <double>[];
    for (var offset = 0; offset < signal.length; offset += 97) {
      final end = math.min(offset + 97, signal.length);
      actual.addAll(pieces.add(Float32List.sublistView(signal, offset, end)));
    }

    expect(actual.length, expected.length);
    for (var i = 0; i < expected.length; i++) {
      expect(actual[i], closeTo(expected[i], 1e-6));
    }
    expect(actual.length % InputLeveler.blockSize, 0);
    expect(actual.length, signal.length);
  });

  test('reset forgets the held tail and the gain', () {
    final leveler = InputLeveler();
    _collect(leveler, _sine(amplitude: 0.01, blocks: 20));
    expect(leveler.gain, greaterThan(1.5));

    leveler.reset();
    expect(leveler.gain, 1.0);
    expect(leveler.add(Float32List(100)), isEmpty,
        reason: 'the previous tail must not return');
  });

  test('reset drops a partial sample instead of shifting the next stream', () {
    final framer = Pcm16Framer();

    expect(framer.add(Uint8List.fromList([0x7F])), isEmpty);
    expect(framer.hasPendingByte, isTrue);

    framer.reset();
    expect(framer.hasPendingByte, isFalse);

    final samples = framer.add(Uint8List.fromList([0x00, 0x40]));
    expect(samples.length, 1);
    expect(samples[0], closeTo(0.5, 1e-4));
  });
}
