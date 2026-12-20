import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/scheduler.dart';














class AdaptiveTileGate {
  AdaptiveTileGate({
    this.minLimit = 1,
    this.maxLimit = 6,
    int startLimit = 2,
    this.holdAfterUse = const Duration(milliseconds: 50),
    this.slowFrameFactor = 1.25,
    this.goodFramesToSpeedUp = 40,
    this.backOffCooldown = const Duration(milliseconds: 250),
  })  : _limit = startLimit.clamp(minLimit, maxLimit).toInt(),
        _startLimit = startLimit.clamp(minLimit, maxLimit).toInt();

  final int minLimit;
  final int maxLimit;

  
  
  final Duration holdAfterUse;

  
  
  final double slowFrameFactor;

  
  final int goodFramesToSpeedUp;

  
  final Duration backOffCooldown;

  int _limit;
  final int _startLimit;
  int _active = 0;
  int _goodStreak = 0;
  bool _started = false;
  bool _disposed = false;
  DateTime _lastBackOff = DateTime.fromMillisecondsSinceEpoch(0);
  final Queue<Completer<void>> _waiting = Queue<Completer<void>>();

  
  
  
  bool _pinchMode = false;

  int get limit => _limit;
  int get active => _active;
  int get queued => _waiting.length;

  
  
  
  bool get pinchMode => _pinchMode;

  void setPinchMode(bool active) {
    _pinchMode = active;
    if (active) {
      _limit = minLimit.clamp(minLimit, maxLimit).toInt();
      _goodStreak = 0;
      _lastBackOff = DateTime.fromMillisecondsSinceEpoch(0);
    } else {
      _limit = _startLimit.clamp(minLimit, maxLimit).toInt();
    }
  }

  String get stats => 'limit $_limit · active $_active · queued $queued';

  void start() {
    if (_started || _disposed) return;
    _started = true;
    SchedulerBinding.instance.addTimingsCallback(_onTimings);
  }

  
  Future<void> acquire() {
    if (_disposed) return Future.error(StateError('Tile gate disposed'));
    if (_active < _limit) {
      _active++;
      return Future<void>.value();
    }
    final waiter = Completer<void>();
    _waiting.addLast(waiter);
    return waiter.future;
  }

  void release() {
    Future<void>.delayed(holdAfterUse, () {
      _active = math.max(0, _active - 1);
      _pump();
    });
  }

  void _pump() {
    while (!_disposed && _active < _limit && _waiting.isNotEmpty) {
      _active++;
      _waiting.removeLast().complete(); 
    }
  }

  double get _frameBudgetMs {
    final views = PlatformDispatcher.instance.views;
    final rate = views.isEmpty ? 60.0 : views.first.display.refreshRate;
    return 1000 / (rate > 0 ? rate : 60);
  }

  void _onTimings(List<FrameTiming> timings) {
    if (_disposed) return;
    final loading = _active > 0 || _waiting.isNotEmpty;
    if (!loading) {
      _goodStreak = 0;
      return;
    }

    final slowAbove = _frameBudgetMs * slowFrameFactor;
    for (final t in timings) {
      final worstMs = math.max(
        t.buildDuration.inMicroseconds,
        t.rasterDuration.inMicroseconds,
      ) /
          1000;

      if (worstMs > slowAbove) {
        _goodStreak = 0;
        final now = DateTime.now();
        if (_limit > minLimit && now.difference(_lastBackOff) > backOffCooldown) {
          _limit--;
          _lastBackOff = now;
        }
      } else if (++_goodStreak >= goodFramesToSpeedUp) {
        _goodStreak = 0;
        if (_limit < maxLimit) {
          _limit++;
          _pump();
        }
      }
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    if (_started) {
      SchedulerBinding.instance.removeTimingsCallback(_onTimings);
    }
    for (final w in _waiting) {
      if (!w.isCompleted) w.completeError(StateError('Tile gate disposed'));
    }
    _waiting.clear();
  }
}
