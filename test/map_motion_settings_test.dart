import 'package:flutter_test/flutter_test.dart';
import 'package:seeruta/services/map_motion.dart';

void main() {
  late MapMotionSettings settings;

  setUp(() => settings = MapMotionSettings());
  tearDown(() => settings.dispose());

  test('defaults keep the pretty map', () {
    expect(settings.snappy.value, isFalse);
    expect(settings.showBoundaryFeather.value, isTrue);
    expect(settings.showLabels.value, isTrue);
    expect(settings.throttleCamera.value, isFalse);
  });

  test('snappy turns every cheap switch on', () {
    settings.setSnappy(true);

    expect(settings.snappy.value, isTrue);
    expect(settings.showBoundaryFeather.value, isFalse);
    expect(settings.showLabels.value, isFalse);
    expect(settings.throttleCamera.value, isTrue);
  });

  test('snappy off restores the pretty map', () {
    settings.setSnappy(true);
    settings.setSnappy(false);

    expect(settings.snappy.value, isFalse);
    expect(settings.showBoundaryFeather.value, isTrue);
    expect(settings.showLabels.value, isTrue);
    expect(settings.throttleCamera.value, isFalse);
  });

  test('turning one switch back flips the master off', () {
    settings.setSnappy(true);
    settings.showLabels.value = true;

    expect(settings.snappy.value, isFalse);
  });

  test('the master is on when all three are set by hand', () {
    settings.showBoundaryFeather.value = false;
    settings.showLabels.value = false;
    settings.throttleCamera.value = true;

    expect(settings.snappy.value, isTrue);
  });
}
