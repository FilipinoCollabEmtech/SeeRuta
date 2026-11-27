import 'package:flutter/services.dart' show HapticFeedback;
import 'package:vibration/vibration.dart';

/// Cues the user has to *feel*, not glance at.
///
/// `HapticFeedback.vibrate()` is a system touch tick (about 30 ms on Android)
/// and stays silent when the user turned touch feedback off, so it is easy to
/// miss in a pocket. These use the vibrator directly instead, and fall back to
/// the system haptic where the plugin is unavailable (desktop, a device with
/// no vibrator, or a platform error) so a cue never crashes and never lies
/// about being delivered.
abstract final class Haptics {
  /// Two pulses that say "I heard you, the Assistant is opening".
  ///
  /// A pattern alternates wait/vibrate from index 0, so this is
  /// wait 0 ms, buzz 110 ms, pause 90 ms, buzz 150 ms — short enough not to
  /// delay speech, long enough to feel through a pocket.
  static const List<int> _wakePattern = <int>[0, 110, 90, 150];

  /// Buzzes when the wake word hands the microphone to the Assistant.
  ///
  /// Called before the Assistant's files load, so the acknowledgement reaches
  /// the user while they are still deciding to talk.
  static Future<void> wakeWordHeard() async {
    try {
      await Vibration.vibrate(pattern: _wakePattern);
    } catch (_) {
      // Missing VIBRATE permission, no vibrator, or no plugin implementation.
      await HapticFeedback.vibrate();
    }
  }
}
