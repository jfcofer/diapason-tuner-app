import 'dart:math' as math;

import 'package:core_ui/src/strobe_geometry.dart';
import 'package:core_ui/src/strobe_motion.dart';
import 'package:core_ui/src/tokens.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// Runs [motion] for [milliseconds] at [hz], and calls [each] after every frame.
void _run(
  StrobeMotion motion,
  int milliseconds, {
  double level = 0,
  int hz = 60,
  void Function()? each,
}) {
  for (var i = 0; i < milliseconds * hz ~/ 1000; i++) {
    motion.step(1 / hz, level: level);
    each?.call();
  }
}

/// How far the string is from its place at [along], from 0 at its lower end to 1 at its upper.
double _shape(StrobeMotion motion, double along) {
  var sum = 0.0;
  for (var mode = 0; mode < StrobeMotion.modes; mode++) {
    sum += motion.displacement(mode) * math.sin((mode + 1) * math.pi * along);
  }
  return sum;
}

/// Where along the string it is farthest from its place.
double _bend(StrobeMotion motion) {
  var most = 0.0;
  for (var along = 0.0; along <= 1; along += 0.01) {
    if (_shape(motion, along).abs() > _shape(motion, most).abs()) most = along;
  }
  return most;
}

void main() {
  test('a note coils the string within its time, at any frame rate, and never past the strobe', () {
    for (final hz in [60, 90, 120]) {
      final motion = StrobeMotion(StrobeLook.listening)..look = StrobeLook.turning;
      var last = 0.0;
      _run(
        motion,
        DiapasonMotion.coil + 20,
        hz: hz,
        each: () {
          expect(motion.coil, inInclusiveRange(last, 1));
          last = motion.coil;
        },
      );
      expect(motion.coil, greaterThan(0.985), reason: '$hz Hz');
      expect(motion.lit, greaterThan(0.99));
    }
  });

  test('a coil turns back half-way without a jump', () {
    final motion = StrobeMotion(StrobeLook.listening)..look = StrobeLook.turning;
    _run(motion, 100);
    var last = motion.coil;
    expect(last, inExclusiveRange(0.2, 0.95));
    motion.look = StrobeLook.listening;
    _run(
      motion,
      1500,
      each: () {
        expect((motion.coil - last).abs(), lessThan(0.12));
        last = motion.coil;
      },
    );
    expect(motion.coil, lessThan(1e-3));
  });

  test('the string trembles with the sound, and lies still without', () {
    double swing(double level) {
      final motion = StrobeMotion(StrobeLook.listening);
      _run(motion, 1000, level: level);
      return motion.swing;
    }

    expect(swing(0), lessThan(1e-3));
    expect(swing(0.0005), lessThan(1e-3), reason: 'a silent room, -66 dBFS');
    expect(swing(0.003), inExclusiveRange(0.05, 0.4), reason: 'a real one, -50 dBFS');
    expect(swing(0.03), greaterThan(swing(0.003)));
    expect(swing(1), closeTo(1, 1e-3));
  });

  test('a struck string answers at once, and goes on from where it is', () {
    final motion = StrobeMotion(StrobeLook.listening);
    _run(motion, 700, level: 0.01);
    final before = [for (var i = 0; i <= 10; i++) _shape(motion, i / 10)];
    motion.look = StrobeLook.struck;
    expect(motion.swing, greaterThan(0.5), reason: 'before anyone has measured it');
    for (var i = 0; i <= 10; i++) {
      expect(_shape(motion, i / 10), before[i], reason: 'no jump');
    }
  });

  test('a stroke is never lost on a string that swings the other way', () {
    for (var ago = 0; ago < DiapasonMotion.swing; ago += 20) {
      final motion = StrobeMotion(StrobeLook.listening);
      _run(motion, 700 + ago, hz: 100, level: 0.006);
      motion.look = StrobeLook.struck;
      expect(motion.extent(0), greaterThanOrEqualTo(0.5 - 1e-9), reason: 'struck $ago ms on');
    }
  });

  test('the bend of a stroke runs up the string, and comes back on the other side', () {
    final motion = StrobeMotion(StrobeLook.waiting)..look = StrobeLook.listening;
    final bends = <double>[];
    _run(motion, DiapasonMotion.swing ~/ 2, hz: 120, each: () => bends.add(_bend(motion)));
    expect(bends.first, lessThan(0.3), reason: 'where it was struck');
    expect(bends.last, greaterThan(0.7));
    expect(_shape(motion, 0.8), greaterThan(0));
    _run(motion, DiapasonMotion.swing ~/ 2, hz: 120);
    expect(_shape(motion, 0.3), lessThan(0), reason: 'an end turns it over');
  });

  test('a string let go rings on, and its higher modes die first', () {
    final motion = StrobeMotion(StrobeLook.waiting)..look = StrobeLook.listening;
    double left(int mode) => motion.extent(mode);
    final struck = [for (var mode = 0; mode < StrobeMotion.modes; mode++) left(mode)];
    _run(motion, 300);
    for (var mode = 1; mode < StrobeMotion.modes; mode++) {
      expect(left(mode) / struck[mode], lessThan(left(mode - 1) / struck[mode - 1] * 0.8));
    }
    _run(motion, 6000);
    expect(motion.swing, lessThan(1e-2));
  });

  test('a stroke looks the same at any frame rate', () {
    double after(int hz) {
      final motion = StrobeMotion(StrobeLook.waiting)..look = StrobeLook.listening;
      _run(motion, 500, hz: hz);
      return _shape(motion, 0.4);
    }

    expect(after(90), closeTo(after(60), 1e-9));
    expect(after(120), closeTo(after(60), 1e-9));
  });

  test('however it is struck and however loud it is, the string stays clear of the note', () {
    final motion = StrobeMotion(StrobeLook.listening);
    for (var i = 0; i < 40; i++) {
      motion.look = i.isEven ? StrobeLook.struck : StrobeLook.listening;
      _run(
        motion,
        110,
        level: i % 3 == 0 ? 1 : 0.02,
        each: () => expect(_shape(motion, _bend(motion)).abs(), lessThan(1)),
      );
    }
  });

  test(
    'a string that hears nothing sways, slowly and by less than two pixels, and no other does',
    () {
      final motion = StrobeMotion(StrobeLook.listening);
      final most = StrobeGeometry.fit(const Size(393, 851)).swing;
      var (last, far, fastest) = (0.0, 0.0, 0.0);
      _run(
        motion,
        2 * DiapasonMotion.sway,
        each: () {
          final at = _shape(motion, 0.5) * most;
          far = math.max(far, at.abs());
          fastest = math.max(fastest, (at - last).abs() * 60);
          last = at;
        },
      );
      expect(far, inInclusiveRange(1, 2));
      expect(fastest, lessThan(2.5), reason: 'pixels a second');
      expect(motion.swing, 0);
      for (final look in StrobeLook.values.where((l) => l != StrobeLook.listening)) {
        final other = StrobeMotion(look);
        _run(other, 3000);
        expect(other.displacement(0).abs(), look == StrobeLook.struck ? greaterThan(0) : 0);
      }
    },
  );

  test('the string comes in from the side, light runs down it, and it rings once', () {
    final motion = StrobeMotion(StrobeLook.off)..look = StrobeLook.listening;
    expect(motion.swing, greaterThan(0.5));
    var (place, glint) = (0.0, 1.0);
    _run(
      motion,
      DiapasonMotion.arrive + 20,
      each: () {
        expect(motion.place, inInclusiveRange(place, 1));
        expect(motion.glint, lessThan(glint));
        (place, glint) = (motion.place, motion.glint);
      },
    );
    expect(place, greaterThan(0.985));
    motion.look = StrobeLook.off;
    _run(motion, 3000);
    expect(motion.place, lessThan(1e-3));
    expect(motion.still, isTrue);
  });

  test('the lock closes in its time, sends one wave of light, and is lost at once', () {
    final motion = StrobeMotion(StrobeLook.turning)..look = StrobeLook.locked;
    _run(motion, DiapasonMotion.lock ~/ 2);
    expect(motion.lock, inExclusiveRange(0.5, 1));
    expect(motion.waveLight, greaterThan(0));
    _run(motion, DiapasonMotion.wave);
    expect((motion.lock, motion.waveLight), (1, 0));
    _run(motion, 5000, each: () => expect(motion.waveLight, 0, reason: 'once'));
    motion.look = StrobeLook.turning;
    expect(motion.lock, 0);
    motion.look = StrobeLook.locked;
    _run(motion, 100);
    expect(motion.waveLight, greaterThan(0), reason: 'and again with the next lock');
  });

  test('what has nothing left to move asks for no frame', () {
    for (final look in [StrobeLook.off, StrobeLook.resting, StrobeLook.waiting]) {
      expect(StrobeMotion(look).still, isTrue, reason: look.name);
      final motion = StrobeMotion(StrobeLook.turning)..look = look;
      expect(motion.still, isFalse);
      _run(motion, 5000, level: 0.01);
      expect(motion.still, isTrue, reason: 'after a note, $look');
    }
    for (final look in [StrobeLook.listening, StrobeLook.struck, StrobeLook.turning]) {
      final motion = StrobeMotion(look);
      _run(motion, 5000);
      expect(motion.still, isFalse, reason: look.name);
    }
  });

  test('a glint runs the whole string, and is gone in between', () {
    final motion = StrobeMotion(StrobeLook.listening);
    final lit = <double>[];
    _run(
      motion,
      DiapasonMotion.glintEvery,
      each: () {
        if (motion.glintLight > 0) lit.add(motion.glint);
      },
    );
    expect(lit.first, lessThan(0.05));
    expect(lit.any((at) => at > 0.95), isTrue);
    expect(lit.length / 60, closeTo(DiapasonMotion.glint / 1000, 0.1));
  });

  test('with motion reduced nothing bends or trembles: one shape gives way to the other', () {
    final motion = StrobeMotion(StrobeLook.listening, reduced: true);
    _run(motion, 1000, level: 0.5);
    expect(motion.swing, 0);
    expect(motion.glintLight, 0);
    expect(motion.still, isTrue);
    motion.look = StrobeLook.turning;
    _run(
      motion,
      400,
      each: () {
        expect(motion.coil, anyOf(0, 1));
        expect(motion.swing, 0);
      },
    );
    expect(motion.coil, 1);
    expect(motion.shown, 1);
  });

  test('with motion reduced a string struck, arriving or let go does not swing either', () {
    for (final (from, to) in const [
      (StrobeLook.listening, StrobeLook.struck),
      (StrobeLook.off, StrobeLook.listening),
      (StrobeLook.waiting, StrobeLook.listening),
    ]) {
      final motion = StrobeMotion(from, reduced: true)..look = to;
      expect(motion.swing, 0, reason: '$from → $to');
      _run(motion, 500, level: 0.5, each: () => expect(motion.swing, 0, reason: '$from → $to'));
    }
  });
}
