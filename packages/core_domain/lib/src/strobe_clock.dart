import 'dart:math' as math;
import 'dart:typed_data';

import 'package:core_domain/src/tuner_reading.dart';

/// How fast the strobe turns for a note [cents] from its target, in periods of its inner band a second
/// (`docs/adr/0047`). Sharp is positive.
///
/// It follows the cents and not the hertz, or a low string would hardly move. It is linear near zero, so
/// that only a true zero stands still, and levels off at [strobeFastest].
double strobeRate(double cents) {
  final x = math.exp(2 * cents.clamp(-600.0, 600.0) / strobeKneeCents);
  return strobeFastest * (x - 1) / (x + 1);
}

/// The most periods of the inner band that pass a point in a second. The outer band's are half as long, so
/// three of those pass: as many as WCAG 2.3.1 lets anything flash.
const double strobeFastest = 1.5;

/// Where [strobeRate] stops being linear, in cents.
const double strobeKneeCents = 12;

/// Turns the engine's readings into a strobe's motion on the audio clock (`docs/adr/0047`).
///
/// Readings come up to 120 times a second, unevenly, and a screen draws at its own rate. So the strobe is
/// drawn a little in the past, between two readings that are both there: it never guesses ahead, and with
/// no reading it stands still. The screen's clock says only how much time passed between two frames; where
/// that is on the audio clock follows the readings' own [TunerReading.end].
class StrobeClock {
  /// How far behind the newest reading the strobe is drawn, in seconds: longer than the gap between two on
  /// any device measured, so that there is always one to move towards.
  static const double delaySeconds = 0.03;

  /// The most the strobe's time may run fast or slow while it settles to [delaySeconds].
  static const double mostSlew = 0.01;

  /// Further than this from where it should be, in seconds, the strobe starts again from there: the readings
  /// stopped for a while.
  static const double lostSeconds = 0.1;

  static const int _kept = 32;

  final Float64List _ends = Float64List(_kept);
  final Float64List _turned = Float64List(_kept);
  int _count = 0;

  TunerReading? _last;
  double? _target;
  double _position = 0;
  double _turns = 0;

  /// Periods of the inner band turned so far. Only its change means anything.
  double get turns => _turns;

  /// Take [reading], whose note should be at [targetHz], or `null` if it shows no note.
  void hear(TunerReading reading, {required double? targetHz}) {
    final last = _last;
    _last = reading;
    if (targetHz == null) {
      _target = null;
      return;
    }
    final rate = reading.sampleRate;
    if (last == null ||
        _target != targetHz ||
        last.epoch != reading.epoch ||
        reading.end - last.end > lostSeconds * rate) {
      _target = targetHz;
      _count = 0;
      _position = reading.end - delaySeconds * rate;
      _keep(reading.end.toDouble(), 0);
      return;
    }
    _keep(reading.end.toDouble(), _turned[_count - 1] + _turnedBetween(last, reading, targetHz));
  }

  /// What the strobe turned from [last] to [next]: the mean pitch of every frame between them, not only of
  /// the two that were posted.
  static double _turnedBetween(TunerReading last, TunerReading next, double targetHz) {
    // While two strings ring, the latest pitch may be of either, and the needle holds the one before them.
    final (from, to) = next.held || last.held
        ? (last.needlePhase, next.needlePhase)
        : (last.phase, next.phase);
    final samples = to.samples - from.samples;
    final cycles = to.cycles - from.cycles;
    if (samples <= 0 || cycles <= 0) return 0;
    final cents = 1200 * math.log(cycles * next.sampleRate / samples / targetHz) / math.ln2;
    // A frame in another octave says nothing of how far out of tune it is.
    final folded = cents - 1200 * (cents / 1200).roundToDouble();
    return strobeRate(folded) * samples / next.sampleRate;
  }

  void _keep(double end, double turned) {
    if (_count == _kept) {
      _ends.setRange(0, _kept - 1, _ends, 1);
      _turned.setRange(0, _kept - 1, _turned, 1);
      _count--;
    }
    _ends[_count] = end;
    _turned[_count] = turned;
    _count++;
  }

  /// Move on by [seconds] of the screen's clock. It allocates nothing.
  void advance(double seconds) {
    final rate = _last?.sampleRate ?? 0;
    if (_count == 0 || rate == 0) return;
    final newest = _ends[_count - 1];
    final wanted = newest - delaySeconds * rate;
    final before = _at(_position);
    final off = (wanted - _position) / rate;
    if (off.abs() > lostSeconds) {
      _position = wanted;
      return;
    }
    final slew = off.clamp(-mostSlew, mostSlew);
    _position = math.min(newest, _position + seconds * rate * (1 + slew));
    _turns += _at(_position) - before;
  }

  /// What had turned by [position], between the two readings around it.
  double _at(double position) {
    if (position <= _ends[0]) return _turned[0];
    for (var i = _count - 1; i > 0; i--) {
      if (position < _ends[i - 1]) continue;
      final share = (position - _ends[i - 1]) / (_ends[i] - _ends[i - 1]);
      return _turned[i - 1] + (_turned[i] - _turned[i - 1]) * math.min(1, share);
    }
    return _turned[0];
  }
}
