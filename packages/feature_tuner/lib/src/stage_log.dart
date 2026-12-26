import 'dart:developer';
import 'dart:ui' show FramePhase;

import 'package:core_domain/core_domain.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// Prints one line for each note shown: what it was, and how long each stage of
/// `docs/AUDIO_ENGINE.md` §1 took on this device. For the dev flavour only, and only to the device's
/// own log.
///
/// Three stages, each on one clock:
/// - **needle**: from the gate opening to the first needle, on the stream's clock. Unknown for a note
///   that began with the gate already open, as in a room that hums;
/// - **way**: from the callback that delivered a reading's newest sample to its arrival here, on the
///   host's monotonic clock: the analysis thread, the reading interval and the bridge;
/// - **screen**: from that arrival to the end of the next frame rasterised. Only readings with a needle
///   count, since each of those changes the screen.
///
/// The microphone's own latency is in none of them (`T-002f`).
///
/// And a line for every [framesPerLine] frames, of a note or of a string at rest: how long the UI thread and the
/// raster thread took over each.
class StageLog {
  /// Creates the log. [now] is the host's monotonic clock in microseconds, and [print] takes each line.
  new({int Function()? now, void Function(String line)? print})
    : _now = now ?? (() => Timeline.now),
      _print = print ?? debugPrint;

  /// A note shown for less than this, in seconds, prints nothing.
  static const double _shortest = 0.3;

  /// Frames to a line: some seconds of them.
  @visibleForTesting
  static const int framesPerLine = 600;

  final int Function() _now;
  final void Function(String line) _print;

  /// The gate opened at this reading, and no needle has followed yet.
  TunerReading? _opened;
  TunerReading? _last;
  _Shown? _note;

  /// Notes that are over, and may have frames not timed yet.
  final _over = <_Shown>[];
  var _timing = false;

  /// What each thread took over the frames not printed yet.
  final _built = <int>[];
  final _rastered = <int>[];

  /// Take [reading] as it arrives.
  void hear(TunerReading reading) {
    final arrived = _now();
    if (!_timing) {
      _timing = true;
      WidgetsBinding.instance.addTimingsCallback(frames);
    }
    final last = _last;
    _last = reading;
    if (!reading.playing) {
      _opened = null;
    } else if (last == null || !last.playing || last.epoch != reading.epoch) {
      _opened = reading;
    }

    final nearest = switch (reading.needleHz) {
      final hz? => nearestNote(hz),
      null => null,
    };
    if (_note case final note?
        when nearest?.number != note.nearest.number || reading.epoch != note.first.epoch) {
      _over.add(note);
      _note = null;
    }
    if (nearest == null) return;
    (_note ??= _Shown(nearest, reading, _opened))
      ..last = reading
      ..cents.add(nearest.cents)
      ..way.add(arrived - reading.calledNs ~/ 1000)
      ..unseen.add(arrived);
    _opened = null;
  }

  /// Take the [timings] of frames that were drawn. The binding calls it up to a second after them.
  @visibleForTesting
  void frames(List<FrameTiming> timings) {
    for (final frame in timings) {
      final built = frame.timestampInMicroseconds(FramePhase.buildStart);
      final shown = frame.timestampInMicroseconds(FramePhase.rasterFinish);
      for (final note in [..._over, ?_note]) {
        note.showed(built: built, shown: shown);
      }
      _built.add(frame.buildDuration.inMicroseconds);
      _rastered.add(frame.rasterDuration.inMicroseconds);
      if (_built.length == framesPerLine) {
        _print('frames: build ${_spread(_built)}; raster ${_spread(_rastered)}');
        _built.clear();
        _rastered.clear();
      }
    }
    _over.removeWhere((note) {
      if (note.unseen.isNotEmpty) return false;
      if (note.seconds >= _shortest) _print(note.line);
      return true;
    });
  }
}

/// One note, for as long as it was the one shown.
class _Shown {
  new(this.nearest, this.first, this.opened) : last = first;

  final NearestNote nearest;
  final TunerReading first;
  final TunerReading? opened;
  TunerReading last;
  final List<double> cents = [];
  final List<int> way = [];
  final List<int> screen = [];

  /// Arrivals no frame has shown yet.
  final List<int> unseen = [];

  /// A frame that began to build at [built] was on the screen at [shown]. It shows what had arrived when
  /// it began.
  void showed({required int built, required int shown}) {
    screen.addAll(unseen.where((at) => at <= built).map((at) => shown - at));
    unseen.removeWhere((at) => at <= built);
  }

  double get seconds => (last.end - first.end) / first.sampleRate;

  String get line {
    final needle = switch (opened) {
      final opened? =>
        '${((first.end - opened.end) * 1000 / first.sampleRate).toStringAsFixed(1)} ms',
      null => 'unknown',
    };
    final middle = ([...cents]..sort())[cents.length ~/ 2];
    return 'stages: ${nearest.englishName}${nearest.octave} ${middle.toStringAsFixed(1)} cents, '
        '${seconds.toStringAsFixed(1)} s; needle $needle; way ${_spread(way)}; '
        'screen ${_spread(screen)}';
  }
}

/// The median, the 99th percentile and the worst of [micros], in milliseconds.
String _spread(List<int> micros) {
  if (micros.isEmpty) return 'none';
  final sorted = [...micros]..sort();
  String at(double share) =>
      (sorted[((sorted.length - 1) * share).round()] / 1000).toStringAsFixed(1);
  return '${at(0.5)} / ${at(0.99)} / ${at(1)} ms (${sorted.length})';
}
