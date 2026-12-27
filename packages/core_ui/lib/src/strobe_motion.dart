import 'dart:math' as math;
import 'dart:typed_data';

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

/// A string's swing, as the sum of its first [count] modes: each swings that many times as fast as the
/// first and dies away that many times as soon. Solved and not stepped, as [_Spring] is, so that it is the
/// same at any frame rate. One is the farthest a string ever swings.
class _Modes {
  static const int count = 4;

  /// Where along the string it is struck, from its lower end, where the hand is.
  static const double _struckAt = 0.2;

  /// How far a stroke swings the first mode.
  static const double _stroke = 0.5;

  /// What a sound's level gives each mode: mostly the first.
  static const List<double> _shares = [0.78, 0.08, 0.14, 0];

  /// Each mode's displacement, and the same a quarter of its period on.
  final Float64List _at = Float64List(count);
  final Float64List _ahead = Float64List(count);

  double displacement(int mode) => _at[mode];

  double extent(int mode) => math.sqrt(_at[mode] * _at[mode] + _ahead[mode] * _ahead[mode]);

  double get sum {
    var sum = 0.0;
    for (var mode = 0; mode < count; mode++) {
      sum += extent(mode);
    }
    return sum;
  }

  double get squares {
    var sum = 0.0;
    for (var mode = 0; mode < count; mode++) {
      sum += _at[mode] * _at[mode] + _ahead[mode] * _ahead[mode];
    }
    return sum;
  }

  /// Strikes the string: every mode moves one way at once, as fast as a stroke makes it, from wherever it is.
  /// So nothing jumps, and the bend runs along it from where it was struck. A string that swings farther
  /// than a stroke would take it goes on as it was.
  void strike() {
    if (extent(0) >= _stroke) return;
    for (var mode = 0; mode < count; mode++) {
      final n = mode + 1;
      final most =
          _stroke * math.sin(n * math.pi * _struckAt) / (n * math.sin(math.pi * _struckAt));
      if (extent(mode) < most) _ahead[mode] = math.sqrt(most * most - _at[mode] * _at[mode]);
    }
  }

  /// Moves on by [dt] seconds, driven by a sound of [level] from 0 to 1. The first mode dies away in
  /// [ringing] milliseconds.
  void step(double dt, {required double level, required double ringing}) {
    for (var mode = 0; mode < count; mode++) {
      final n = mode + 1;
      final goal = level * _shares[mode];
      if (goal > 0 && extent(mode) == 0) _ahead[mode] = 1e-6;
      final now = extent(mode);
      if (now == 0) continue;
      // It answers a sound at once, and lets go of it as a string does.
      final next = _towards(now, goal, dt, goal > now ? 35 : ringing / n);
      final turned = 2 * math.pi * n * dt * 1000 / DiapasonMotion.swing;
      final (sin, cos) = (math.sin(turned) * next / now, math.cos(turned) * next / now);
      final (at, ahead) = (_at[mode], _ahead[mode]);
      _at[mode] = at * cos + ahead * sin;
      _ahead[mode] = ahead * cos - at * sin;
    }
  }

  void stop() {
    _at.fillRange(0, count, 0);
    _ahead.fillRange(0, count, 0);
  }
}

double _towards(double from, double to, double dt, double milliseconds) =>
    to + (from - to) * math.exp(-dt * 1000 / milliseconds);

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

  /// The level, from 0 to 1, that a struck string has at least until its note is known.
  static const double _struck = 0.5;

  /// How far a string that hears nothing sways: less than two pixels, and too slow to be taken for sound.
  static const double _faintest = 0.07;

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
  final _Modes _modes = _Modes();
  double _sway = 0;
  double _swayed = 0;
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

  /// How many modes the string swings in.
  static const int modes = _Modes.count;

  /// Where the string is now in [mode], from -1 to 1: its first is 0. The slow sway of one that hears
  /// nothing is in the first.
  double displacement(int mode) =>
      _modes.displacement(mode) + (mode == 0 ? _sway * math.sin(_swayed) : 0);

  /// How far it swings either way in [mode], from 0 to 1. The sway is not in it: it can be followed by eye.
  double extent(int mode) => _modes.extent(mode);

  /// How much farther it goes than its modes would if each kept its own time. A stroke starts them together,
  /// so that they add up in the bend that runs along it.
  double get together {
    final squares = _modes.squares;
    return squares > 0 ? 0.45 + 0.55 * _modes.sum / math.sqrt(squares) : 1;
  }

  /// How far it swings in all, from 0 to 1.
  double get swing => math.min(1, _modes.sum);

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
      _modes.strike();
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
        swing < _unseen &&
        _sway < _unseen &&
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
    if (reduced) {
      _modes.stop();
      _sway = 0;
      return;
    }
    final double loudness;
    if (_look == StrobeLook.listening || _look == StrobeLook.struck) {
      final db = level > 0 ? 20 * math.log(level) / math.ln10 : _faintDb;
      final heard = ((db - _faintDb) / (_loudDb - _faintDb)).clamp(0.0, 1.0);
      loudness = _look == StrobeLook.struck ? math.max(_struck, heard) : heard;
    } else {
      loudness = 0;
    }
    // One nobody listens to is damped, as by a hand.
    _modes.step(dt, level: loudness, ringing: _look == StrobeLook.off ? 90 : 700);
    _sway = _towards(_sway, _look == StrobeLook.listening ? _faintest : 0, dt, 400);
    _swayed = (_swayed + dt * 2 * math.pi * 1000 / DiapasonMotion.sway) % (2 * math.pi);
  }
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
