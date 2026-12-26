import 'dart:math' as math;

import 'package:core_ui/src/tokens.dart';

/// What the string is doing.
enum StrobeLook {
  /// Nobody listens: dark and still.
  off,

  /// Heard for a long time and nothing played: lit and still.
  resting,

  /// Listening: it trembles with the sound, and now and then a glint runs along it.
  listening,

  /// Something was just struck, and its note is not known yet.
  struck,

  /// The strobe, unlit: a note has just ended and another may come.
  waiting,

  /// The strobe, turning.
  turning,

  /// The strobe of a note that has held in tune.
  locked;

  /// Whether the string is coiled into the strobe.
  bool get coiled => index >= waiting.index;

  /// Whether the strobe's segments are lit.
  bool get lit => index >= turning.index;
}

/// The string's movements, stepped by how much time has passed: no clock and no canvas, so that a test
/// can run them. Everything may turn back half-way, and nothing here is a measurement: what the strobe
/// says comes from [StrobeFeed].
class StrobeMotion {
  /// A string that is already as [look] has it.
  new(this._look, {this.reduced = false})
    : _coil = _look.coiled ? 1 : 0,
      _lit = _look.lit ? 1 : 0,
      _alive = _look == StrobeLook.off ? 0 : 1,
      _locking = _look == StrobeLook.locked ? 1 : 0;

  /// The sound level, as a share of full scale, at which the string starts to tremble, in dB.
  static const double _faintDb = -62;

  /// And the one at which it swings as far as it goes.
  static const double _loudDb = -18;

  /// How far a struck string swings before its level has been measured.
  static const double _struck = 0.55;

  /// Without movement: the string is swapped for the strobe behind a fade, and nothing trembles.
  bool reduced;

  StrobeLook _look;
  double _coil;
  double _speed = 0;
  double _lit;
  double _alive;
  double _locking;
  double _swing = 0;
  double _first = 0;
  double _third = 0;
  double _glint = 0;
  double _shown = 1;

  /// 0 for a straight string, 1 for the strobe.
  double get coil => _coil;

  /// How bright the segments are.
  double get lit => _lit;

  /// How bright the string is.
  double get alive => _alive;

  /// How far the lock's change has come.
  double get lock => 1 - math.pow(1 - _locking, 3).toDouble();

  /// How far the string swings either way, from 0 to 1.
  double get swing => _swing;

  /// Where it is in its first mode, from -1 to 1.
  double get first => math.sin(_first);

  /// And in its third.
  double get third => math.sin(_third);

  /// Where the glint is, from 0 at the string's lower end to 1 at its upper.
  double get glint => _glint * DiapasonMotion.glintEvery / DiapasonMotion.glint;

  /// How bright the glint is.
  double get glintLight => _look == StrobeLook.listening && !reduced && glint < 1
      ? math.sin(math.pi * glint) * (1 - _coil)
      : 0;

  /// What is left of everything while one shape is swapped for the other. 1 unless [reduced].
  double get shown => _shown;

  /// What it is doing.
  StrobeLook get look => _look;
  set look(StrobeLook next) {
    if (next == _look) return;
    // Losing it must not feel gentle.
    if (next != StrobeLook.locked) _locking = 0;
    // A string let go rings on, and one that is struck answers at once.
    if (next == StrobeLook.struck || (_look.coiled && next == StrobeLook.listening)) {
      _swing = math.max(_swing, _struck);
    }
    if (next == StrobeLook.listening) _glint = 0;
    _look = next;
  }

  /// Whether another step would change nothing, so that no frame need be drawn.
  bool get still {
    if (_look.lit || (!reduced && (_look == StrobeLook.listening || _look == StrobeLook.struck))) {
      return false;
    }
    return (_coil - (_look.coiled ? 1 : 0)).abs() < 1e-3 &&
        _speed.abs() < 1e-2 &&
        _lit < 1e-3 &&
        _swing < 1e-3 &&
        _shown > 0.999 &&
        (_alive - (_look == StrobeLook.off ? 0 : 1)).abs() < 1e-3;
  }

  /// Move on by [seconds], with a sound of [level], its RMS from 0 to 1.
  void step(double seconds, {double level = 0}) {
    // After a stall the string goes on from where it was: a jump would look like a fault.
    final dt = seconds.clamp(0.0, 0.05);
    _bend(dt);
    _lit = _towards(_lit, _look.lit ? 1 : 0, dt, _look.lit ? 40 : DiapasonMotion.fade / 3);
    _alive = _towards(_alive, _look == StrobeLook.off ? 0 : 1, dt, 120);
    if (_look == StrobeLook.locked) {
      _locking = math.min(1, _locking + dt * 1000 / DiapasonMotion.lock);
    }
    _shake(dt, level);
    if (_look == StrobeLook.listening) {
      _glint = (_glint + dt * 1000 / DiapasonMotion.glintEvery) % 1;
    }
  }

  void _bend(double dt) {
    final goal = _look.coiled ? 1.0 : 0.0;
    if (reduced) {
      _speed = 0;
      final step = dt * 2000 / DiapasonMotion.fade;
      if (_coil != goal) {
        _shown = math.max(0, _shown - step);
        if (_shown == 0) _coil = goal;
      } else {
        _shown = math.min(1, _shown + step);
      }
      return;
    }
    _shown = 1;
    // A critically damped spring, solved and not stepped: it cannot overshoot or blow up. It is within a
    // hundredth of its goal after 6.64 of its own time constants.
    final pull = 6640 / (_look.coiled ? DiapasonMotion.coil : DiapasonMotion.uncoil);
    final off = _coil - goal;
    final push = (_speed + pull * off) * dt;
    final decay = math.exp(-pull * dt);
    _coil = (goal + (off + push) * decay).clamp(0.0, 1.0);
    _speed = (_speed - pull * push) * decay;
  }

  void _shake(double dt, double level) {
    final double goal;
    if (reduced || _look.coiled || _look == StrobeLook.off || _look == StrobeLook.resting) {
      goal = 0;
    } else {
      final db = level > 0 ? 20 * math.log(level) / math.ln10 : _faintDb;
      final heard = ((db - _faintDb) / (_loudDb - _faintDb)).clamp(0.0, 1.0);
      goal = _look == StrobeLook.struck ? math.max(_struck, heard) : heard;
    }
    // It answers at once and dies away as a string does.
    _swing = _towards(_swing, goal, dt, goal > _swing ? 35 : 260);
    _first = (_first + dt * 2 * math.pi * 6.1) % (2 * math.pi);
    _third = (_third + dt * 2 * math.pi * 11.7) % (2 * math.pi);
  }

  static double _towards(double from, double to, double dt, double milliseconds) =>
      to + (from - to) * math.exp(-dt * 1000 / milliseconds);
}

/// Where the strobe gets what it measures.
abstract interface class StrobeFeed {
  /// Move the measurement on to the next frame, [seconds] after the last.
  void advance(double seconds);

  /// Periods of the inner band turned so far. Sharp is up.
  double get turns;

  /// How far the note is from its target, in cents; 0 without one.
  double get cents;

  /// The sound's RMS, from 0 to 1.
  double get level;
}
