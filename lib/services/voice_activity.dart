import 'dart:math' as math;
import 'dart:typed_data';





















class VoiceActivityDetector {
  VoiceActivityDetector({
    this.sampleRate = 16000,
    this.speechRms = 0.006,
    this.ambientRatio = 1.6,
    this.roomFloorMax = 0.012,
    this.settleSeconds = 0.3,
    this.minVoicedSeconds = 0.45,
    this.endSilenceSeconds = 0.8,
    this.maxSpeechSeconds = 7.5,
    this.noSpeechSeconds = 10.0,
  });

  
  final int sampleRate;

  
  final double speechRms;

  
  final double ambientRatio;

  
  
  final double roomFloorMax;

  
  final double settleSeconds;

  
  final double minVoicedSeconds;

  
  final double endSilenceSeconds;

  
  
  
  
  final double maxSpeechSeconds;

  
  final double noSpeechSeconds;

  double _totalSeconds = 0;
  double _voicedSeconds = 0;
  double _silenceSeconds = 0;
  double _peak = 0;
  double _settleMin = double.infinity;
  double _roomFloor = -1; 
  int _sampleCursor = 0;
  int _firstVoicedSample = -1;
  int _firstSpeechSample = -1;
  int _lastVoicedSample = 0;
  int _chunks = 0;
  bool _heardSpeech = false;
  bool _ended = false;

  
  double get totalSeconds => _totalSeconds;

  
  double get voicedSeconds => _voicedSeconds;

  
  double get peak => _peak;

  
  int get chunks => _chunks;

  
  
  int get speechStartSample => _firstVoicedSample;

  
  int get speechEndSample => _lastVoicedSample;

  
  bool get heardSpeech => _heardSpeech;

  
  bool get ended => _ended;

  
  
  bool addChunk(Uint8List chunk) {
    if (_ended) return true;
    if (chunk.lengthInBytes < 2) return false;

    final samples = chunk.lengthInBytes ~/ 2;
    final rms = rmsOf(chunk);
    final seconds = samples / sampleRate;
    _chunks++;
    _totalSeconds += seconds;
    _peak = math.max(_peak, rms);

    
    
    final floor = _roomFloor < 0 ? speechRms : _roomFloor;
    if (rms >= floor) {
      if (_firstVoicedSample < 0) _firstVoicedSample = _sampleCursor;
      _lastVoicedSample = _sampleCursor + samples;
    }

    
    
    
    if (_totalSeconds <= settleSeconds) {
      _settleMin = math.min(_settleMin, rms);
    } else {
      if (_roomFloor < 0) {
        final ambient = _settleMin.isFinite ? _settleMin : 0.0;
        _roomFloor = math.max(
          speechRms,
          math.min(ambientRatio * ambient, roomFloorMax),
        );
      }

      if (rms >= _roomFloor) {
        if (_firstSpeechSample < 0) _firstSpeechSample = _sampleCursor;
        _voicedSeconds += seconds;
        _silenceSeconds = 0;
        if (_voicedSeconds >= minVoicedSeconds) _heardSpeech = true;
      } else if (_heardSpeech) {
        _silenceSeconds += seconds;
      }

      final speechSeconds = _firstSpeechSample < 0
          ? 0.0
          : (_sampleCursor + samples - _firstSpeechSample) / sampleRate;
      if (_heardSpeech &&
          _totalSeconds >= settleSeconds + minVoicedSeconds &&
          _silenceSeconds >= endSilenceSeconds - 1e-9) {
        _ended = true;
      } else if (_heardSpeech &&
          maxSpeechSeconds > 0 &&
          speechSeconds >= maxSpeechSeconds) {
        _ended = true;
      } else if (!_heardSpeech && _totalSeconds >= noSpeechSeconds) {
        _ended = true;
      }
    }
    _sampleCursor += samples;
    return _ended;
  }

  
  static double rmsOf(Uint8List chunk) {
    var samples = _samplesOf(chunk);
    if (samples.isEmpty) return 0;

    var sum = 0.0;
    var sumSq = 0.0;
    for (var i = 0; i < samples.length; i++) {
      final v = samples[i] / 32768.0;
      sum += v;
      sumSq += v * v;
    }
    final mean = sum / samples.length;
    final variance = math.max(0.0, sumSq / samples.length - mean * mean);
    return math.sqrt(variance);
  }

  static Int16List _samplesOf(Uint8List chunk) {
    final count = chunk.lengthInBytes ~/ 2;
    
    
    if (chunk.offsetInBytes.isOdd) {
      final copy = Uint8List.fromList(chunk);
      return copy.buffer.asInt16List(0, count);
    }
    return chunk.buffer.asInt16List(chunk.offsetInBytes, count);
  }
}
