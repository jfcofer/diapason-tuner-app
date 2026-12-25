import 'dart:async';

import 'package:audio_engine/audio_engine.dart';
import 'package:core_domain/core_domain.dart';
import 'package:core_platform/core_platform.dart';
import 'package:feature_tuner/src/heard.dart';
import 'package:feature_tuner/src/platform_providers.dart';
import 'package:flutter/foundation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'tuner_signal.g.dart';

/// How long nothing may be played before the screen may sleep (`docs/PLATFORM_AUDIO.md` §6), in seconds
/// of the audio clock.
const int quietSeconds = 60;

/// The one listener to the engine's readings: it splits them into what is continuous ([cents]) and what
/// is discrete ([heard]), and keeps the screen on while somebody plays.
///
/// It holds plain subscriptions rather than watching providers, because Riverpod pauses those under a
/// covering screen, and that is when the note and the lit screen have to go.
class TunerSignal {
  /// Listens to [engine] until [dispose], keeping the screen on through [keepAwake]. Every reading also
  /// goes to [onReading], as it arrives.
  new(EngineHandle engine, this._keepAwake, {this.onReading}) {
    _readings = engine.readings.listen(_hear);
    _snapshots = engine.snapshots.listen((snapshot) {
      if (!snapshot.inputActive) _silence();
    });
  }

  final KeepAwake _keepAwake;

  /// Called with every reading.
  final void Function(TunerReading reading)? onReading;

  late final StreamSubscription<TunerReading> _readings;
  late final StreamSubscription<SessionSnapshot> _snapshots;
  final ValueNotifier<double?> _cents = ValueNotifier(null);
  final ValueNotifier<Heard> _heard = ValueNotifier(const Heard());

  /// How far the note is from its target, with every reading. `null` without a note.
  ValueListenable<double?> get cents => _cents;

  /// Everything else. It notifies only when something in it changes.
  ValueListenable<Heard> get heard => _heard;

  int? _epoch;

  /// The stream frame up to which something was played; at first, where the stream was joined.
  var _playedUntil = 0;
  var _awake = false;

  void _hear(TunerReading reading) {
    if (reading.epoch != _epoch || reading.playing) {
      _epoch = reading.epoch;
      _playedUntil = reading.end;
    }
    final nearest = switch (reading.needleHz) {
      final hz? => nearestNote(hz),
      null => null,
    };
    _cents.value = nearest?.cents;
    _heard.value = Heard(
      listening: true,
      playing: reading.playing,
      note: HeardNote.from(reading, nearest),
    );
    _stayAwake(on: reading.end - _playedUntil < quietSeconds * reading.sampleRate);
    onReading?.call(reading);
  }

  /// The microphone is closed: no note outlives it, and the screen may sleep.
  void _silence() {
    _epoch = null;
    _cents.value = null;
    _heard.value = const Heard();
    _stayAwake(on: false);
  }

  void _stayAwake({required bool on}) {
    if (on == _awake) return;
    _awake = on;
    unawaited(_keepAwake.set(on: on));
  }

  /// Stop listening, and let the screen sleep.
  void dispose() {
    unawaited(_readings.cancel());
    unawaited(_snapshots.cancel());
    _stayAwake(on: false);
    _cents.dispose();
    _heard.dispose();
  }
}

/// Takes every reading as it arrives, for a build that measures them. `null` unless overridden.
@Riverpod(keepAlive: true)
void Function(TunerReading reading)? readingProbe(Ref ref) => null;

/// The [TunerSignal], for as long as the tuner is on the navigator.
@riverpod
TunerSignal tunerSignal(Ref ref) {
  final signal = TunerSignal(
    ref.watch(engineHandleProvider),
    ref.watch(keepAwakeProvider),
    onReading: ref.watch(readingProbeProvider),
  );
  ref.onDispose(signal.dispose);
  return signal;
}

/// What the tuner hears: [TunerSignal.heard], as a provider.
@riverpod
class HeardNow extends _$HeardNow {
  @override
  Heard build() {
    final heard = ref.watch(tunerSignalProvider).heard;
    void follow() => state = heard.value;
    heard.addListener(follow);
    ref.onDispose(() => heard.removeListener(follow));
    return heard.value;
  }
}
