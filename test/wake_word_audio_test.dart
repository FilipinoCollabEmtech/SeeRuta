import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:seeruta/services/wake_word_audio.dart';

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
