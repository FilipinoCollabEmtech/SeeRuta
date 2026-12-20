import 'dart:math' show sin;

import 'package:material_ui/material_ui.dart';




class KonamiController extends ChangeNotifier {
  static const List<String> sequence = [
    'up',
    'up',
    'down',
    'down',
    'left',
    'right',
    'left',
    'right',
    'b',
    'a',
    'start',
  ];

  final List<String> _inputs = [];

  
  
  void add(String input) {
    
    
    if (_inputs.isNotEmpty &&
        _inputs.last == input &&
        (input == 'b' || input == 'a' || input == 'start')) {
      return;
    }
    _inputs.add(input);
    if (_inputs.length > sequence.length) {
      _inputs.removeAt(0);
    }
    if (completed) notifyListeners();
  }

  bool get completed {
    if (_inputs.length != sequence.length) return false;
    for (var i = 0; i < sequence.length; i++) {
      if (_inputs[i] != sequence[i]) return false;
    }
    return true;
  }

  void reset() => _inputs.clear();
}


class ZombieLurch extends Curve {
  const ZombieLurch();

  @override
  double transform(double t) {
    return t + 0.05 * (1 - t) * sin(t * 12.566);
  }
}
