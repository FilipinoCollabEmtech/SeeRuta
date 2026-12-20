import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/services.dart' show rootBundle;







class RouteReference {
  const RouteReference({
    required this.code,
    required this.from,
    required this.to,
    required this.landmarks,
  });

  final String code;
  final String from;
  final String to;
  final List<String> landmarks;
}


class RouteCandidate {
  const RouteCandidate({
    required this.code,
    required this.score,
    required this.confidence,
    required this.evidence,
  });

  final String code;

  
  
  final double score;

  
  final double confidence;

  
  
  final List<String> evidence;

  @override
  String toString() => '$code ${score.toStringAsFixed(0)} '
      '(${evidence.join(', ')})';
}








class RouteMatcher {
  RouteMatcher._(this._refs, this._keys);

  final List<RouteReference> _refs;
  final Map<String, List<_Key>> _keys;

  
  static const assetPath = 'assets/data/cebu_route_landmarks.json';

  bool get isEmpty => _refs.isEmpty;

  
  RouteReference? refFor(String code) {
    final upper = code.toUpperCase();
    for (final r in _refs) {
      if (r.code == upper) return r;
    }
    return null;
  }

  static Future<RouteMatcher> load({String asset = assetPath}) async {
    final raw = await rootBundle.loadString(asset);
    return fromJson(raw);
  }

  static RouteMatcher fromJson(String raw) {
    final map = jsonDecode(raw) as Map<String, dynamic>;
    final list = (map['routes'] as List).cast<Map<String, dynamic>>();
    final refs = [
      for (final r in list)
        RouteReference(
          code: (r['code'] as String).toUpperCase(),
          from: r['from'] as String? ?? '',
          to: r['to'] as String? ?? '',
          landmarks: [
            for (final l in (r['landmarks'] as List? ?? const []))
              l as String,
          ],
        ),
    ];

    
    final df = <String, int>{};
    void count(String phrase, Set<String> seen) {
      final key = normalize(phrase);
      if (key.isEmpty) return;
      if (seen.add(key)) df[key] = (df[key] ?? 0) + 1;
    }

    final perRoute = <String, Set<String>>{};
    for (final ref in refs) {
      final seen = perRoute.putIfAbsent(ref.code, () => <String>{});
      count(ref.from, seen);
      count(ref.to, seen);
      for (final l in ref.landmarks) {
        count(l, seen);
      }
    }

    final total = math.max(refs.length, 1);
    double weightOf(String phrase) {
      final key = normalize(phrase);
      final n = df[key] ?? 1;
      
      
      return (math.log(1 + total / n) * 2).clamp(0.5, 8.0).toDouble();
    }

    final keys = <String, List<_Key>>{};
    for (final ref in refs) {
      final out = <_Key>[];
      final seen = <String>{};

      void add(String phrase, bool endpoint, double role) {
        final key = normalize(phrase);
        if (key.isEmpty || key.length < 3) return;
        if (!seen.add(key)) return;
        out.add(_Key(key, weightOf(phrase) * role, endpoint));
      }

      add(ref.from, true, 2.0);
      add(ref.to, true, 2.0);
      for (final l in ref.landmarks) {
        add(l, false, 1.0);
      }
      keys[ref.code] = out;
    }

    return RouteMatcher._(refs, keys);
  }

  
  
  List<RouteCandidate> rank(String text) {
    final normalized = normalize(text);
    if (normalized.isEmpty) return const [];
    final padded = ' $normalized ';
    final tokens = normalized.split(' ');
    final tokensLong = [
      for (final t in tokens)
        if (t.length >= 5) t,
    ];

    final out = <RouteCandidate>[];
    for (final ref in _refs) {
      final evidence = <String>[];
      final codeScore = _codeScore(ref.code, tokens, padded);
      if (codeScore > 0) evidence.add('code ${ref.code}');

      var textScore = 0.0;
      for (final key in _keys[ref.code] ?? const <_Key>[]) {
        if (padded.contains(' ${key.phrase} ')) {
          textScore += key.weight;
          if (evidence.length < 4) evidence.add(key.phrase);
          continue;
        }
        
        
        if (key.phrase.contains(' ') || key.phrase.length < 5) continue;
        for (final token in tokensLong) {
          if ((token.length - key.phrase.length).abs() > 2) continue;
          if (_ratio(token, key.phrase) >= 0.82) {
            textScore += key.weight * 0.6;
            if (evidence.length < 4) evidence.add('~${key.phrase}');
            break;
          }
        }
      }

      final score = math.min(100.0, codeScore + math.min(85.0, textScore * 7));
      if (score < 1) continue;
      out.add(RouteCandidate(
        code: ref.code,
        score: score,
        confidence: 0,
        evidence: evidence,
      ));
    }

    out.sort((a, b) => b.score.compareTo(a.score));
    final top = out.take(5).toList();

    
    
    for (var i = 0; i < top.length; i++) {
      final c = top[i];
      final gap = i == 0 && top.length == 1
          ? c.score
          : (i == 0 ? c.score - top[1].score : 0.0);
      final margin = (gap / 40).clamp(0.0, 1.0);
      top[i] = RouteCandidate(
        code: c.code,
        score: c.score,
        confidence: ((c.score / 100) * (0.5 + 0.5 * margin)).clamp(0.0, 1.0),
        evidence: c.evidence,
      );
    }
    return top;
  }

  
  double _codeScore(String code, List<String> tokens, String padded) {
    final bare = code.startsWith('0') ? code.substring(1) : code;
    for (final t in tokens) {
      if (t == code || t == bare) return 100;
    }
    var best = 0.0;
    for (final t in tokens) {
      if (t.length < 2 || t.length > 5) continue;
      if (t.length != code.length) continue;
      final r = _ratio(t, code);
      
      if (r >= 0.75) best = math.max(best, 55 + 30 * r);
    }
    return best;
  }
}

class _Key {
  const _Key(this.phrase, this.weight, this.endpoint);
  final String phrase;
  final double weight;
  final bool endpoint;
}



const _diacritics = {
  'á': 'a', 'à': 'a', 'â': 'a', 'ä': 'a', 'ã': 'a', 'å': 'a',
  'é': 'e', 'è': 'e', 'ê': 'e', 'ë': 'e',
  'í': 'i', 'ì': 'i', 'î': 'i', 'ï': 'i',
  'ó': 'o', 'ò': 'o', 'ô': 'o', 'ö': 'o', 'õ': 'o',
  'ú': 'u', 'ù': 'u', 'û': 'u', 'ü': 'u',
  'ñ': 'n', 'ç': 'c',
};





String normalize(String input) {
  final buf = StringBuffer();
  for (final rune in input.toUpperCase().runes) {
    final ch = String.fromCharCode(rune);
    
    
    
    final flat = _diacritics[ch] ?? _diacritics[ch.toLowerCase()];
    if (flat != null) {
      buf.write(flat.toUpperCase());
    } else if (_isAlnum(rune)) {
      buf.write(ch);
    } else {
      buf.write(' ');
    }
  }
  return buf.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
}

bool _isAlnum(int rune) =>
    (rune >= 0x30 && rune <= 0x39) || (rune >= 0x41 && rune <= 0x5A);


double _ratio(String a, String b) {
  if (a == b) return 1;
  if (a.isEmpty || b.isEmpty) return 0;
  final prev = List<int>.generate(b.length + 1, (i) => i);
  final cur = List<int>.filled(b.length + 1, 0);
  for (var i = 1; i <= a.length; i++) {
    cur[0] = i;
    for (var j = 1; j <= b.length; j++) {
      final cost = a.codeUnitAt(i - 1) == b.codeUnitAt(j - 1) ? 0 : 1;
      cur[j] = math.min(
        math.min(cur[j - 1] + 1, prev[j] + 1),
        prev[j - 1] + cost,
      );
    }
    prev.setAll(0, cur);
  }
  return 1 - prev[b.length] / math.max(a.length, b.length);
}
