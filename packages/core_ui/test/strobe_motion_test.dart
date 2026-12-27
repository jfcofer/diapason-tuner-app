import 'package:core_ui/src/strobe_motion.dart';
import 'package:core_ui/src/tokens.dart';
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

  test('a struck string swings before anyone has measured it, and one let go rings on', () {
    final struck = StrobeMotion(StrobeLook.listening)..look = StrobeLook.struck;
    expect(struck.swing, greaterThan(0.5));

    final released = StrobeMotion(StrobeLook.waiting)..look = StrobeLook.listening;
    expect(released.swing, greaterThan(0.5));
    _run(released, 300);
    expect(released.overtone, lessThan(released.swing / 2), reason: 'the higher mode dies first');
    _run(released, 3000);
    expect(released.swing, lessThan(1e-2));
  });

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
