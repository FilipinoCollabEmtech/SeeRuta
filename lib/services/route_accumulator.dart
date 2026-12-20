import 'route_matcher.dart';


class Accumulation {
  const Accumulation({
    this.code,
    this.score = 0,
    this.runnerUp = 0,
    this.runnerUpCode,
    this.observations = 0,
    this.fromCode = false,
    this.readings = const [],
  });

  
  final String? code;

  
  final double score;

  
  final double runnerUp;

  
  final String? runnerUpCode;

  
  final int observations;

  
  final bool fromCode;

  
  
  final List<String> readings;

  double get margin => score - runnerUp;

  
  
  bool get isCloseCall => runnerUpCode != null && margin < 25;

  
  
  
  
  
  
  bool get ready =>
      code != null &&
      (fromCode || (score >= 90 && observations >= 2));

  @override
  String toString() =>
      '${code ?? '—'} ${score.toStringAsFixed(0)}/${runnerUp.toStringAsFixed(0)}'
      ' obs=$observations${fromCode ? ' code' : ''}';
}











class RouteAccumulator {
  
  static const floor = 40.0;

  
  
  static const perFramePenalty = 35.0;

  final Map<String, double> _scores = {};
  final Set<String> _seenReadings = {};
  final List<String> _readings = [];
  int _observations = 0;
  bool _fromCode = false;

  bool get isEmpty => _observations == 0;

  void reset() {
    _scores.clear();
    _seenReadings.clear();
    _readings.clear();
    _observations = 0;
    _fromCode = false;
  }

  
  Accumulation get current {
    final readings = List<String>.unmodifiable(_readings);
    if (_scores.isEmpty) {
      return Accumulation(readings: readings, observations: _observations);
    }
    final sorted = _scores.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final best = sorted.first;
    return Accumulation(
      code: best.key,
      score: best.value,
      runnerUp: sorted.length > 1 ? sorted[1].value : 0,
      runnerUpCode: sorted.length > 1 ? sorted[1].key : null,
      observations: _observations,
      fromCode: _fromCode,
      readings: readings,
    );
  }

  
  Accumulation add(String text, List<RouteCandidate> ranked) {
    if (ranked.isEmpty) return current;
    final key = normalize(text);
    if (key.isEmpty) return current;
    
    if (!_seenReadings.add(key)) return current;

    _observations++;
    final shown = text.trim();
    if (shown.isNotEmpty) {
      _readings.add(shown.length > 24 ? shown.substring(0, 24) : shown);
      if (_readings.length > 8) _readings.removeAt(0);
    }
    for (final c in ranked) {
      if (c.score < floor) continue;
      _scores[c.code] = (_scores[c.code] ?? 0) + (c.score - perFramePenalty);
      if (c.score >= 100) _fromCode = true;
    }
    return current;
  }
}
