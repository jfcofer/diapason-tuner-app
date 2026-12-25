import 'dart:developer';
import 'dart:ui' show FramePhase;

import 'package:core_domain/core_domain.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// Prints how long each stage of `docs/AUDIO_ENGINE.md` §1 took on this device, once per note. For the
/// dev flavour only, and only to the device's own log.
///
/// Three stages, each on one clock:
/// - **needle**: from the first reading of the note to the first with a needle, on the stream's clock;
/// - **way**: from the callback that delivered a reading's newest sample to its arrival here, on the
///   host's monotonic clock: the analysis thread, the reading interval and the bridge;
/// - **screen**: from that arrival to the end of the next frame rasterised.
///
/// The microphone's own latency is in none of them (`T-002f`).
class StageLog {
  /// Creates the log. [now] is the host's monotonic clock in microseconds, and [print] takes each line.
  new({int Function()? now, void Function(String line)? print})
    : _now = now ?? (() => Timeline.now),
      _print = print ?? debugPrint;

  final int Function() _now;
  final void Function(String line) _print;

  TunerReading? _onset;
  int? _needleAt;
  final _way = <int>[];
  final _screen = <int>[];

  /// Arrivals no frame has shown yet.
  final _unseen = <int>[];
  var _timing = false;

  /// Take [reading] as it arrives.
  void hear(TunerReading reading) {
    final onset = _onset;
    if (!reading.playing || (onset != null && onset.epoch != reading.epoch)) {
      if (onset != null) _report(onset);
      _onset = null;
      return;
    }
    if (onset == null) {
      _onset = reading;
      _needleAt = null;
      _way.clear();
      _screen.clear();
      _unseen.clear();
    }
    if (reading.needleHz != null) _needleAt ??= reading.end;
    final arrived = _now();
    _way.add(arrived - reading.calledNs ~/ 1000);
    _unseen.add(arrived);
    if (!_timing) {
      _timing = true;
      WidgetsBinding.instance.addTimingsCallback(frames);
    }
  }

  /// Take the [timings] of frames that were drawn. Called by the binding, about once a second.
  @visibleForTesting
  void frames(List<FrameTiming> timings) {
    for (final frame in timings) {
      final built = frame.timestampInMicroseconds(FramePhase.buildStart);
      final shown = frame.timestampInMicroseconds(FramePhase.rasterFinish);
      // A frame shows what had arrived when it began to build.
      _screen.addAll(_unseen.where((at) => at <= built).map((at) => shown - at));
      _unseen.removeWhere((at) => at <= built);
    }
  }

  void _report(TunerReading onset) {
    final needle = switch (_needleAt) {
      final at? => '${((at - onset.end) * 1000 / onset.sampleRate).toStringAsFixed(1)} ms',
      null => 'none',
    };
    _print('stages: needle $needle; way ${_spread(_way)}; screen ${_spread(_screen)}');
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
