import 'dart:async';

import 'package:audio_engine/audio_engine.dart';
import 'package:core_domain/core_domain.dart';
import 'package:core_platform/core_platform.dart';
import 'package:core_ui/core_ui.dart';
import 'package:feature_tuner/src/heard.dart';
import 'package:feature_tuner/src/platform_providers.dart';
import 'package:flutter/foundation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'tuner_signal.g.dart';

// How long things last, in seconds of the audio clock.

/// How long nothing may be played before the screen may sleep (`docs/PLATFORM_AUDIO.md` §6) and the string
/// lies still.
const int quietSeconds = 60;

/// How long a note is young: a blank in that time is its attack's, and is not shown, as the needle can lose
/// a note for a few frames in its first tenth of a second (`docs/AUDIO_ENGINE.md` §1). A later one is
/// shown at once: it may be the next note coming, and the old one must not stand in for it
/// (`docs/adr/0032`).
const double attackSeconds = 0.15;

/// How long after a note the strobe waits for another, so that tuning one string does not coil and uncoil
/// it with every pluck.
const double waitSeconds = 3;

/// How long a note must have been shown before a screen reader hears of it, and the least time between two
/// things it hears.
const double settledSeconds = 0.4;

/// See [settledSeconds].
const double saidEverySeconds = 2;

/// Snapshots without a reading, about a second of them, after which the microphone counts as stalled.
/// An open one gives readings of silence too.
const int stalledSnapshots = 30;

/// The one listener to the engine's readings: it splits them into what is continuous ([cents] and
/// [strobe]), what is discrete ([heard]) and what is said aloud ([said]), and keeps the screen on while
/// somebody plays.
///
/// It holds plain subscriptions rather than watching providers, because Riverpod pauses those under a
/// covering screen, and that is when the note and the lit screen have to go.
class TunerSignal {
  /// Listens to [engine] until [dispose], keeping the screen on through [keepAwake]. Every reading also
  /// goes to [onReading], as it arrives.
  new(EngineHandle engine, this._keepAwake, {this.onReading}) {
    _readings = engine.readings.listen(_hear);
    _snapshots = engine.snapshots.listen(_follow);
  }

  final KeepAwake _keepAwake;

  /// Called with every reading.
  final void Function(TunerReading reading)? onReading;

  late final StreamSubscription<TunerReading> _readings;
  late final StreamSubscription<SessionSnapshot> _snapshots;
  final ValueNotifier<double?> _cents = ValueNotifier(null);
  final ValueNotifier<Heard> _heard = ValueNotifier(const Heard());
  final ValueNotifier<SaidNote?> _said = ValueNotifier(null);
  final _TunerStrobe _strobe = _TunerStrobe();

  /// How far the note is from its target, with every reading. `null` without a note.
  ValueListenable<double?> get cents => _cents;

  /// Everything else. It notifies only when something in it changes.
  ValueListenable<Heard> get heard => _heard;

  /// The note as a screen reader says it, or `null` while there is none to speak of.
  ValueListenable<SaidNote?> get said => _said;

  /// The strobe's motion and the sound's level, asked for with every frame drawn.
  StrobeFeed get strobe => _strobe;

  int? _epoch;

  /// The stream frame up to which there was a note; at first, where the stream was joined.
  var _noteUntil = 0;

  /// The note shown, on the MIDI scale, and the stream frame it was first shown at.
  int? _number;
  var _noteFrom = 0;

  /// There has been a note on this stream.
  var _played = false;

  /// The stream frame at which something was last said.
  var _saidAt = 0;

  /// Snapshots since the last reading.
  var _unheard = 0;
  var _awake = false;

  void _hear(TunerReading reading) {
    _unheard = 0;
    if (reading.epoch != _epoch) {
      _epoch = reading.epoch;
      _noteUntil = reading.end;
      _forget();
      _played = false;
    }
    final nearest = switch (reading.needleHz) {
      final hz? => nearestNote(hz, keep: _number),
      null => null,
    };
    if (nearest != null) {
      if (_number != nearest.number) {
        _number = nearest.number;
        _noteFrom = reading.end;
        _said.value = null;
      }
      _noteUntil = reading.end;
      _played = true;
      _cents.value = _strobe.cents = nearest.cents;
    } else if (!reading.playing || _since(_noteFrom, reading) > attackSeconds) {
      _forget();
    }
    _strobe.clock.hear(
      reading,
      targetHz: switch (_number) {
        final number? => noteHz(number),
        null => null,
      },
    );

    final silent = _since(_noteUntil, reading);
    final last = _heard.value.note;
    _heard.value = Heard(
      microphone: Microphone.open,
      playing: reading.playing,
      note: nearest != null
          ? HeardNote.from(reading, nearest, last: last)
          : _number == null
          ? null
          : last,
      silence: switch (silent) {
        >= quietSeconds => Silence.long,
        < waitSeconds when _played && _number == null => Silence.brief,
        _ => Silence.usual,
      },
    );
    _say(reading);
    _stayAwake(on: silent < quietSeconds);
    onReading?.call(reading);
  }

  static double _since(int frame, TunerReading reading) =>
      (reading.end - frame) / reading.sampleRate;

  /// Says the note once it has settled, and again when it has changed, but never in a stream of numbers.
  void _say(TunerReading reading) {
    final note = _heard.value.note;
    final cents = _cents.value;
    if (note == null || cents == null) return;
    if (_since(_noteFrom, reading) < settledSeconds) return;
    final now = SaidNote(note, cents.round());
    if (now == _said.value) return;
    if (_said.value != null && _since(_saidAt, reading) < saidEverySeconds) return;
    _said.value = now;
    _saidAt = reading.end;
  }

  /// No note is shown.
  void _forget() {
    _number = null;
    _cents.value = null;
    _said.value = null;
  }

  void _follow(SessionSnapshot snapshot) {
    final microphone = switch (snapshot) {
      SessionSnapshot(state: SessionState.recovering) => Microphone.reopening,
      SessionSnapshot(inputActive: false) => Microphone.closed,
      // Only once the callback has run does the engine know whether it can analyse the input.
      SessionSnapshot(diagnostics: StreamDiagnostics(analysing: false, framesPlayed: > 0)) =>
        Microphone.unusable,
      _ => Microphone.open,
    };
    _strobe.level = snapshot.inputActive ? snapshot.inputRms : 0;
    if (microphone == Microphone.open && _unheard < stalledSnapshots) {
      _unheard++;
      if (_heard.value.microphone != Microphone.open) _heard.value = Heard(microphone: microphone);
    } else {
      _silence(microphone);
    }
  }

  /// Nothing is heard: no note outlives the microphone, and the screen may sleep.
  void _silence(Microphone microphone) {
    _epoch = null;
    _forget();
    _heard.value = Heard(microphone: microphone);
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
    _said.dispose();
  }
}

/// The readings as the strobe draws them: how far it has turned on the audio clock, and how loud it is.
class _TunerStrobe implements StrobeFeed {
  final StrobeClock clock = StrobeClock();

  @override
  double cents = 0;

  @override
  double level = 0;

  @override
  double get turns => clock.turns;

  @override
  void advance(double seconds) => clock.advance(seconds);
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
