import 'dart:math' as math;

import 'package:core_domain/core_domain.dart';
import 'package:test/test.dart';

const int _rate = 48000;
const double _e2 = 82.4069;

double _off(double hz, double cents) => hz * math.pow(2, cents / 1200);

/// A string at [_hz], read as the engine reads it, and a screen that draws at 60 Hz.
class _Rig {
  new(this._hz, {this.target = _e2});

  double _hz;
  double? target;
  int epoch = 1;
  final StrobeClock clock = StrobeClock();
  int _end = 0;
  double _cycles = 0;
  int _samples = 0;

  void read(int samples) {
    _end += samples;
    if (target != null) {
      _cycles += _hz * samples / _rate;
      _samples += samples;
    }
    final phase = TurnedPhase(cycles: _cycles, samples: _samples);
    clock.hear(
      TunerReading(
        epoch: epoch,
        end: _end,
        sampleRate: _rate,
        playing: true,
        phase: phase,
        needlePhase: phase,
      ),
      targetHz: target,
    );
  }

  /// Runs [seconds] of readings every [every] samples in turn, each arriving when it ends, and draws.
  /// Returns how far the strobe turned in each frame.
  List<double> run(double seconds, {List<int> every = const [800]}) {
    final steps = <double>[];
    final stop = _end + (seconds * _rate).round();
    var drawn = _end;
    var i = 0;
    while (_end < stop) {
      read(every[i++ % every.length]);
      while (drawn + 800 <= _end) {
        drawn += 800;
        final before = clock.turns;
        clock.advance(1 / 60);
        steps.add(clock.turns - before);
      }
    }
    return steps;
  }
}

double _sum(Iterable<double> steps) => steps.fold(0, (a, b) => a + b);

void main() {
  test('the rate follows the cents: odd, never still off zero, and never too fast', () {
    expect(strobeRate(0), 0);
    expect(strobeRate(1), closeTo(strobeFastest / strobeKneeCents, 1e-3));
    for (var cents = 0.1; cents < 2000; cents *= 1.3) {
      expect(strobeRate(cents), greaterThan(0));
      expect(strobeRate(cents), lessThanOrEqualTo(strobeFastest));
      expect(strobeRate(-cents), closeTo(-strobeRate(cents), 1e-12));
    }
  });

  test('a string in tune stands still, and one off it turns by its cents, low or high', () {
    for (final target in [_e2, 1318.51]) {
      for (final cents in [0.0, 1.0, -1.0, 10.0, -50.0]) {
        final rig = _Rig(_off(target, cents), target: target)..run(0.5);
        final turned = _sum(rig.run(2));
        expect(turned, closeTo(2 * strobeRate(cents), 0.02), reason: '$cents ¢ at $target Hz');
        if (cents == 0) expect(turned.abs(), lessThan(1e-6));
      }
    }
  });

  test('readings that come in uneven pairs, as on the Redmi, move it as evenly as steady ones', () {
    final rig = _Rig(_off(_e2, 10))..run(1, every: [320, 1040]);
    final steps = rig.run(2, every: [320, 1040]);
    final even = strobeRate(10) / 60;
    for (final step in steps) {
      expect(step, closeTo(even, even * 0.02));
    }
  });

  test('with no reading it stands still within its delay, and never guesses ahead', () {
    final rig = _Rig(_off(_e2, 20))..run(1);
    final before = rig.clock.turns;
    for (var i = 0; i < 60; i++) {
      rig.clock.advance(1 / 60);
    }
    final after = rig.clock.turns;
    expect(after - before, inInclusiveRange(0, strobeRate(20) * StrobeClock.delaySeconds * 1.05));
    expect((rig.clock..advance(1)).turns, after);
  });

  test('another stream, another note or a gap start again without a jump', () {
    for (final (what, change) in <(String, void Function(_Rig))>[
      ('epoch', (r) => r.epoch++),
      (
        'note',
        (r) => r
          .._hz = 110
          ..target = 110,
      ),
      ('gap', (r) => r._end += _rate),
      (
        'blank',
        (r) => r
          ..target = null
          ..read(800)
          ..target = _e2,
      ),
    ]) {
      final rig = _Rig(_off(_e2, 30))..run(1);
      change(rig);
      final steps = rig.run(1);
      final most = strobeRate(30) / 60 * 1.05;
      expect(steps.every((s) => s.abs() <= most), isTrue, reason: what);
    }
  });

  test('a stray frame an octave up does not throw it', () {
    final rig = _Rig(_e2)
      ..run(0.5)
      .._hz = _e2 * 2
      ..read(240)
      .._hz = _e2;
    expect(_sum(rig.run(0.5)).abs(), lessThan(1e-6));
  });

  test('a clock nothing was read to does not move', () {
    final clock = StrobeClock()..advance(1);
    expect(clock.turns, 0);
  });
}
