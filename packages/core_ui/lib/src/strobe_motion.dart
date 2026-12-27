import 'dart:math' as math;

import 'package:core_ui/src/tokens.dart';

/// What the string is doing.
enum StrobeLook {
  /// Nobody listens: dark, still, and out of the way.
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

/// A critically damped spring, solved and not stepped: it can turn back at any moment, and cannot
/// overshoot or blow up at any frame rate.
class _Spring {
  new(this.value);

  double value;
  double _speed = 0;

  /// Moves on by [dt] seconds towards [goal], 0 or 1, to be within a hundredth of it in [milliseconds].
  void step(double dt, {required double goal, required int milliseconds}) {
    final pull = 6640 / milliseconds;
    final off = value - goal;
    final push = (_speed + pull * off) * dt;
    final decay = math.exp(-pull * dt);
    value = (goal + (off + push) * decay).clamp(0.0, 1.0);
    _speed = (_speed - pull * push) * decay;
  }

  void jump(double goal) {
    value = goal;
    _speed = 0;
  }

  bool isAt(double goal) => (value - goal).abs() < 1e-3 && _speed.abs() < 1e-2;
}

/// The string's movements, stepped by how much time has passed: no clock and no canvas, so that a test
/// can run them. Everything may turn back half-way, and nothing here is a measurement: what the strobe
/// says comes from [StrobeFeed].
class StrobeMotion {
  /// A string that is already as [look] has it.
  new(this._look, {this.reduced = false})
    : _coil = _Spring(_look.coiled ? 1 : 0),
      _place = _Spring(_look == StrobeLook.off ? 0 : 1),
      _lit = _look.lit ? 1 : 0,
      _alive = _look == StrobeLook.off ? 0 : 1,
      _locking = _look == StrobeLook.locked ? 1 : 0;

  /// The sound level, as a share of full scale, at which the string starts to tremble, in dB.
  static const double _faintDb = -62;

  /// And the one at which it swings as far as it goes.
  static const double _loudDb = -18;

  /// How far a struck string swings before its level has been measured.
  static const double _struck = 0.55;

  /// A swing of a fraction of a pixel.
  static const double _unseen = 0.01;

  /// Without movement: one still picture is swapped for another behind a fade, and nothing trembles.
  bool reduced;

  StrobeLook _look;
  final _Spring _coil;
  final _Spring _place;
  double _lit;
  double _alive;
  double _locking;
  double _wave = 1;
  double _swing = 0;
  double _overtone = 0;
  double _first = 0;
  double _third = 0;
  double _glint = 0;
  bool _arriving = false;
  double _shown = 1;

  /// 0 for a straight string, 1 for the strobe.
  double get coil => _coil.value;

  /// Where the string stands: 0 aside, 1 in its place.
  double get place => _place.value;

  /// How bright the segments are.
  double get lit => _lit;

  /// How bright the string is.
  double get alive => _alive;

  /// How far the lock's change has come.
  double get lock => 1 - math.pow(1 - _locking, 3).toDouble();

  /// Where the wave of light that a lock sends along the strobe is, from 0 at its lower end to 1 at its
  /// upper.
  double get wave => _wave;

  /// How bright that wave is.
  double get waveLight =>
      _look == StrobeLook.locked && !reduced && _wave < 1 ? math.sin(math.pi * _wave) : 0;

  /// How far the string swings either way in its first mode, from 0 to 1.
  double get swing => _swing;

  /// And in its third, which dies away first.
  double get overtone => _overtone;

  /// Where it is in its first mode, from -1 to 1.
  double get first => math.sin(_first);

  /// And in its third.
  double get third => math.sin(_third);

  /// Where the glint is, from 0 at the string's lower end to 1 at its upper. The first runs down, as the
  /// string arrives.
  double get glint {
    final along = _glint * DiapasonMotion.glintEvery / DiapasonMotion.glint;
    return _arriving ? 1 - along : along;
  }

  /// How bright the glint is.
  double get glintLight => _look == StrobeLook.listening && !reduced && glint > 0 && glint < 1
      ? math.sin(math.pi * glint) * (1 - coil)
      : 0;

  /// What is left of everything while one picture is swapped for another. 1 unless [reduced].
  double get shown => _shown;

  /// What it is doing.
  StrobeLook get look => _look;
  set look(StrobeLook next) {
    if (next == _look) return;
    // Losing it must not feel gentle.
    if (next == StrobeLook.locked) {
      _wave = 0;
    } else {
      _locking = 0;
    }
    // A string let go rings on, one that has just arrived rings once, and one that is struck answers at
    // once.
    if (!reduced &&
        (next == StrobeLook.struck || (next == StrobeLook.listening && !_isQuiet(_look)))) {
      _swing = math.max(_swing, _struck);
      _overtone = math.max(_overtone, _struck);
    }
    if (next == StrobeLook.listening) {
      _glint = 0;
      _arriving = _look == StrobeLook.off;
    }
    _look = next;
  }

  static bool _isQuiet(StrobeLook look) => look == StrobeLook.resting || look == StrobeLook.struck;

  double get _coilGoal => _look.coiled ? 1 : 0;
  double get _placeGoal => _look == StrobeLook.off ? 0 : 1;

  /// Whether another step would change nothing, so that no frame need be drawn.
  bool get still {
    if (_look.lit || (!reduced && (_look == StrobeLook.listening || _look == StrobeLook.struck))) {
      return false;
    }
    return _coil.isAt(_coilGoal) &&
        _place.isAt(_placeGoal) &&
        _lit < 1e-3 &&
        _swing < _unseen &&
        _overtone < _unseen &&
        _shown > 0.999 &&
        (_alive - (_look == StrobeLook.off ? 0 : 1)).abs() < 1e-3;
  }

  /// Move on by [seconds], with a sound of [level], its RMS from 0 to 1.
  void step(double seconds, {double level = 0}) {
    // After a stall the string goes on from where it was: a jump would look like a fault.
    final dt = seconds.clamp(0.0, 0.05);
    if (reduced) {
      _swap(dt);
    } else {
      _shown = 1;
      _coil.step(
        dt,
        goal: _coilGoal,
        milliseconds: _look.coiled ? DiapasonMotion.coil : DiapasonMotion.uncoil,
      );
      _place.step(dt, goal: _placeGoal, milliseconds: DiapasonMotion.arrive);
    }
    _lit = _towards(_lit, _look.lit ? 1 : 0, dt, _look.lit ? 40 : DiapasonMotion.fade / 3);
    _alive = _towards(_alive, _look == StrobeLook.off ? 0 : 1, dt, 120);
    if (_look == StrobeLook.locked) {
      _locking = math.min(1, _locking + dt * 1000 / DiapasonMotion.lock);
      _wave = math.min(1, _wave + dt * 1000 / DiapasonMotion.wave);
    }
    _shake(dt, level);
    if (_look == StrobeLook.listening) {
      final next = _glint + dt * 1000 / DiapasonMotion.glintEvery;
      if (next >= 1) _arriving = false;
      _glint = next % 1;
    }
  }

  void _swap(double dt) {
    final step = dt * 2000 / DiapasonMotion.fade;
    if (coil == _coilGoal && place == _placeGoal) {
      _shown = math.min(1, _shown + step);
      return;
    }
    _shown = math.max(0, _shown - step);
    if (_shown > 0) return;
    _coil.jump(_coilGoal);
    _place.jump(_placeGoal);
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
    // It answers at once and dies away as a string does, the higher mode first. One nobody listens to is
    // damped, as by a hand.
    final ringing = _look == StrobeLook.off ? 90.0 : 380.0;
    _swing = _towards(_swing, goal, dt, goal > _swing ? 35 : ringing);
    _overtone = _towards(_overtone, goal, dt, goal > _overtone ? 25 : 130);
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
