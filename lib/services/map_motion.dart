import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

/// Render-cost switches for the Home map, shown on Admin as
/// "Map motion (debug)". Every switch starts at the current (pretty) setting;
/// only [setSnappy] changes more than one at once.
class MapMotionSettings {
  /// Derived flag: true only while all three cheap switches are on. The Admin
  /// master switch writes them together (see [setSnappy]); turning any one of
  /// them back individually turns this off again.
  final ValueNotifier<bool> snappy = ValueNotifier<bool>(false);

  /// The 28 px line with `line-blur: 20` that feathers the Cebu outline. It is
  /// a full-island blurred stroke, i.e. the most expensive non-tile layer.
  final ValueNotifier<bool> showBoundaryFeather = ValueNotifier<bool>(true);

  /// The style's `symbol` layers (place, road and water text). Hiding them
  /// drops glyph drawing and per-tile label collision work while panning.
  final ValueNotifier<bool> showLabels = ValueNotifier<bool>(true);

  /// Publish camera moves to the compass / direction arrow / zoom readout at
  /// most 10x per second instead of on every native camera callback. The native
  /// map keeps drawing at full rate either way.
  final ValueNotifier<bool> throttleCamera = ValueNotifier<bool>(false);

  MapMotionSettings() {
    showBoundaryFeather.addListener(_syncSnappy);
    showLabels.addListener(_syncSnappy);
    throttleCamera.addListener(_syncSnappy);
  }

  /// The one-tap "make it cheap" set: no feather, no labels, 10 Hz camera
  /// publishing. Turning it off restores all three.
  void setSnappy(bool on) {
    showBoundaryFeather.value = !on;
    showLabels.value = !on;
    throttleCamera.value = on;
  }

  void _syncSnappy() {
    final all =
        !showBoundaryFeather.value && !showLabels.value && throttleCamera.value;
    if (snappy.value != all) snappy.value = all;
  }

  void dispose() {
    showBoundaryFeather.removeListener(_syncSnappy);
    showLabels.removeListener(_syncSnappy);
    throttleCamera.removeListener(_syncSnappy);
    showBoundaryFeather.dispose();
    showLabels.dispose();
    throttleCamera.dispose();
    snappy.dispose();
  }
}

/// One finished pan test.
///
/// Both rates are Flutter-side observations. MapLibre draws on its own native
/// thread, so its GPU time never appears in [worstFrame]: a high camera rate
/// with a stuttering swipe means the cost is inside MapLibre (tiles, GPU),
/// while a low overlay rate means the Dart side is the limit.
@immutable
class MapMotionSample {
  const MapMotionSample({
    required this.window,
    required this.cameraMoves,
    required this.flutterFrames,
    required this.worstFrame,
    required this.slowFrames,
    required this.targetHz,
  });

  final Duration window;

  /// Camera callbacks the native map produced (independent of throttling).
  final int cameraMoves;

  /// Flutter frames rendered: one per rebuild of the overlays above the map.
  final int flutterFrames;

  /// Longest Flutter frame (build + raster) seen during the window.
  final Duration worstFrame;

  /// Flutter frames over 1.5x the display's frame budget.
  final int slowFrames;

  /// Display refresh rate the budget is based on (60 when unknown).
  final double targetHz;

  double get cameraHz => _perSecond(cameraMoves);
  double get flutterHz => _perSecond(flutterFrames);

  /// The frame budget in milliseconds for this display.
  double get budgetMs => 1000 / targetHz;

  double get worstFrameMs => worstFrame.inMicroseconds / 1000;

  double _perSecond(int count) => window.inMicroseconds <= 0
      ? 0
      : count * Duration.microsecondsPerSecond / window.inMicroseconds;
}

/// Counts camera callbacks and Flutter frames over a fixed window, so the Admin
/// panel can compare what the native map delivered with what the Dart side
/// rebuilt on top of it.
class MapMotionProbe {
  MapMotionProbe._();

  static final MapMotionProbe instance = MapMotionProbe._();

  /// Long enough to swipe around, short enough to stay a quick test.
  static const Duration defaultWindow = Duration(seconds: 10);

  /// True while a test is collecting; the Admin button is disabled then.
  final ValueNotifier<bool> running = ValueNotifier<bool>(false);

  /// The most recent finished test, or null before the first one.
  final ValueNotifier<MapMotionSample?> last =
      ValueNotifier<MapMotionSample?>(null);

  final List<FrameTiming> _frames = <FrameTiming>[];
  int _cameraMoves = 0;
  Duration _window = defaultWindow;
  Stopwatch? _clock;
  Timer? _stopTimer;

  /// Called for every raw camera callback, before any UI throttling, so the
  /// count reflects what MapLibre actually produced.
  void recordCameraMove() {
    if (running.value) _cameraMoves++;
  }

  /// Starts a new measurement window. Ignored while one is already running.
  void start({Duration window = defaultWindow}) {
    if (running.value) return;
    _frames.clear();
    _cameraMoves = 0;
    _window = window;
    _clock = Stopwatch()..start();
    SchedulerBinding.instance.addTimingsCallback(_onTimings);
    running.value = true;
    _stopTimer = Timer(window, stop);
  }

  /// Ends the window early (or on the timer) and publishes the sample.
  void stop() {
    if (!running.value) return;
    _stopTimer?.cancel();
    _stopTimer = null;
    running.value = false;
    SchedulerBinding.instance.removeTimingsCallback(_onTimings);

    final elapsed = _clock?.elapsed ?? Duration.zero;
    _clock = null;
    final frames = List<FrameTiming>.of(_frames);
    _frames.clear();
    final moves = _cameraMoves;
    _cameraMoves = 0;

    last.value = _summarize(
      // A test stopped before the first frame still reports its intended
      // window, so the rates are not divided by a few milliseconds.
      elapsed > Duration.zero ? elapsed : _window,
      moves,
      frames,
    );
  }

  void _onTimings(List<FrameTiming> timings) {
    if (running.value) _frames.addAll(timings);
  }

  MapMotionSample _summarize(
    Duration window,
    int cameraMoves,
    List<FrameTiming> frames,
  ) {
    final targetHz = _refreshRate();
    final budgetUs = Duration.microsecondsPerSecond / targetHz;
    var worst = Duration.zero;
    var slow = 0;
    for (final frame in frames) {
      final span = frame.totalSpan;
      if (span > worst) worst = span;
      if (span.inMicroseconds > budgetUs * 1.5) slow++;
    }
    return MapMotionSample(
      window: window,
      cameraMoves: cameraMoves,
      flutterFrames: frames.length,
      worstFrame: worst,
      slowFrames: slow,
      targetHz: targetHz,
    );
  }

  static double _refreshRate() {
    final view = SchedulerBinding.instance.platformDispatcher.implicitView;
    final rate = view?.display.refreshRate ?? 0;
    return rate.isFinite && rate >= 30 ? rate : 60;
  }
}
