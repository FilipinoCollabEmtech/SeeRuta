import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:seeruta/services/haptics.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('wakeWordHeard falls back to the system haptic without the plugin',
      () async {
    final calls = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      calls.add(call.method);
      return null;
    });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });

    // No vibration plugin is registered in a test binary, so the vibrator call
    // throws MissingPluginException and the cue must fall back, not crash.
    await Haptics.wakeWordHeard();

    expect(calls, contains('HapticFeedback.vibrate'));
  });
}
