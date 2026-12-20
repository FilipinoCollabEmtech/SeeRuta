import 'dart:math' as math;
import 'dart:typed_data';












class UtteranceAudio {
  const UtteranceAudio._();

  static const int sampleRate = 16000;

  
  
  static const double padBeforeSeconds = 0.25;

  
  static const double padAfterSeconds = 0.5;

  
  static const double _targetPeak = 0.9;

  
  static const double _maxGain = 4.0;

  
  
  static const double _noGainAbove = 0.5;

  
  
  
  
  
  
  
  static Uint8List prepare(
    Uint8List pcm, {
    int? firstSample,
    int? endSample,
    int sampleRate = sampleRate,
    double padBefore = padBeforeSeconds,
    double padAfter = padAfterSeconds,
  }) {
    final totalSamples = pcm.lengthInBytes ~/ 2;
    if (totalSamples == 0) return Uint8List(0);

    var start = 0;
    var end = totalSamples;
    if (firstSample != null &&
        endSample != null &&
        endSample > firstSample) {
      final before = (math.max(0, padBefore) * sampleRate).round();
      final after = (math.max(0, padAfter) * sampleRate).round();
      start = math.max(0, firstSample - before);
      end = math.min(totalSamples, endSample + after);
    }
    if (end - start < sampleRate ~/ 4) {
      
      
      start = 0;
      end = totalSamples;
    }

    final count = end - start;
    final source = ByteData.sublistView(pcm);
    final samples = Int16List(count);
    for (var i = 0; i < count; i++) {
      samples[i] = source.getInt16((start + i) * 2, Endian.little);
    }

    
    var sum = 0.0;
    for (final sample in samples) {
      sum += sample;
    }
    final mean = sum / count;

    var peak = 0.0;
    for (var i = 0; i < count; i++) {
      final value = samples[i] - mean;
      peak = math.max(peak, value.abs());
    }

    
    
    final peakFraction = peak / 32768.0;
    final gain = peakFraction >= _noGainAbove
        ? 1.0
        : peakFraction < 0.001
            ? 1.0
            : math.min(_maxGain, _targetPeak / peakFraction);

    final out = Uint8List(count * 2);
    final target = ByteData.sublistView(out);
    for (var i = 0; i < count; i++) {
      final value = ((samples[i] - mean) * gain)
          .round()
          .clamp(-32768, 32767)
          .toInt();
      target.setInt16(i * 2, value, Endian.little);
    }
    return out;
  }
}
