import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const assetDir = 'assets/models/kws';
  const keyword = 'S IY1 R UW1 T AH0 @SeeRuta';

  test('the bundled keyword file spells SeeRuta as phonemes', () async {
    final text = await rootBundle.loadString('$assetDir/keywords.txt');
    final lines = text
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .toList();

    expect(lines, [keyword]);
  });

  test('every keyword phoneme exists in the model vocabulary', () async {
    final text = await rootBundle.loadString('$assetDir/tokens.txt');
    final vocabulary = <String>{
      for (final line in text.split('\n'))
        if (line.trim().isNotEmpty) line.trim().split(RegExp(r'\s+')).first,
    };

    final phones = keyword.split(' ').where((part) => !part.startsWith('@'));
    for (final phone in phones) {
      expect(vocabulary, contains(phone), reason: 'missing token "$phone"');
    }
  });

  test('all wake-word model assets are bundled and not truncated', () async {
    const minimumSizes = {
      'encoder-epoch-13-avg-2-chunk-16-left-64.int8.onnx': 4 * 1024 * 1024,
      'decoder-epoch-13-avg-2-chunk-16-left-64.onnx': 600 * 1024,
      'joiner-epoch-13-avg-2-chunk-16-left-64.int8.onnx': 60 * 1024,
      'tokens.txt': 1024,
      'keywords.txt': 4,
    };

    for (final entry in minimumSizes.entries) {
      final data = await rootBundle.load('$assetDir/${entry.key}');
      expect(
        data.lengthInBytes,
        greaterThanOrEqualTo(entry.value),
        reason: '${entry.key} looks half-copied',
      );
    }
  });
}
