import 'package:core_domain/core_domain.dart';
import 'package:test/test.dart';

void main() {
  test('a reading compares by value, both phases included', () {
    TunerReading reading({double cycles = 55, double needle = 110}) => TunerReading(
      epoch: 1,
      end: 24000,
      sampleRate: 48000,
      playing: true,
      frequencyHz: 110,
      needleHz: needle,
      phase: TurnedPhase(cycles: cycles, samples: 24000),
    );
    expect(reading(), equals(reading()));
    expect(reading().hashCode, equals(reading().hashCode));
    expect(reading(), isNot(equals(reading(cycles: 56))));
    expect(reading(), isNot(equals(reading(needle: 111))));
  });

  test('a reading with nothing but its place on the clock is silence', () {
    const silence = TunerReading(epoch: 1, end: 960, sampleRate: 48000);
    expect(silence.playing, isFalse);
    expect(silence.frequencyHz, isNull);
    expect(silence.needleHz, isNull);
    expect(silence.locked, isFalse);
  });
}
