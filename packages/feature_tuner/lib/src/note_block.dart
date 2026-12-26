import 'package:core_ui/core_ui.dart';
import 'package:feature_tuner/src/heard.dart';
import 'package:feature_tuner/src/tuner_signal.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// What fills the open space inside the strobe: the note, or while there is none, what the tuner is doing.
///
/// It is also what a screen reader hears of the whole screen: the note once it has settled, and otherwise the
/// same words.
class NoteBlock extends ConsumerWidget {
  /// Creates the block. With [words], [NoteWords] go under the note; without, there is room for them elsewhere.
  const new({required this.words, super.key});

  /// Whether the cents and what they mean go under the note.
  final bool words;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final heard = ref.watch(heardNowProvider);
    final signal = ref.watch(tunerSignalProvider);
    final note = heard.note;
    return ValueListenableBuilder(
      valueListenable: signal.said,
      builder: (context, said, child) => Semantics(
        key: const Key('tuner.said'),
        container: true,
        liveRegion: true,
        label: note == null ? stateText(heard) : saidText(said),
        child: child,
      ),
      child: ExcludeSemantics(
        child: Lingering(
          otherwise: Text(
            stateText(heard),
            key: const Key('tuner.status'),
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleMedium
                ?.copyWith(color: context.colors.inkMuted),
          ),
          child: note == null
              ? null
              : Column(
                  children: [
                    Expanded(child: _Glyph(note)),
                    if (words) ...[const SizedBox(height: 8), NoteWords(note, cents: signal.cents)],
                  ],
                ),
        ),
      ),
    );
  }
}

class _Glyph extends StatelessWidget {
  const new(this.note);

  final HeardNote note;

  @override
  Widget build(BuildContext context) => NoteGlyph(
    key: const Key('tuner.note'),
    letter: note.name[0],
    sharp: note.name.length > 1,
    octave: note.octave,
    color: note.locked ? context.colors.resolved : context.colors.ink,
  );
}

/// A note's cents and what to do about them. [NoteBlock] says the same aloud.
class NoteWords extends StatelessWidget {
  /// Creates the words for [note], against [align].
  const new(this.note, {required this.cents, this.align = CrossAxisAlignment.center, super.key});

  /// The note.
  final HeardNote note;

  /// Its cents.
  final ValueListenable<double?> cents;

  /// Where they stand.
  final CrossAxisAlignment align;

  /// The room they take under a note, which grows with the system's text size.
  static double roomIn(BuildContext context) => MediaQuery.textScalerOf(context).scale(72);

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return ExcludeSemantics(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: align,
        children: [
          CentsReadout(cents: cents, color: colors.ink),
          Text(
            adviceText(note),
            key: const Key('tuner.advice'),
            textAlign: align == CrossAxisAlignment.center ? TextAlign.center : TextAlign.start,
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
              color: note.intonation == Intonation.inTune ? colors.resolved : colors.drift,
            ),
          ),
        ],
      ),
    );
  }
}

/// What the tuner is doing while it shows no note.
@visibleForTesting
String stateText(Heard heard) => switch (heard) {
  Heard(microphone: Microphone.closed) => 'Not listening',
  Heard(microphone: Microphone.reopening) => 'Reconnecting the microphone…',
  Heard(microphone: Microphone.unusable) => 'The tuner cannot use this device’s microphone.',
  Heard(playing: true) => 'Finding the note…',
  Heard() => 'Listening. Play a string.',
};

/// What to do about [note].
@visibleForTesting
String adviceText(HeardNote note) => switch (note) {
  HeardNote(locked: true) => 'In tune, steady',
  HeardNote(intonation: Intonation.flat) => 'Flat: tune up',
  HeardNote(intonation: Intonation.inTune) => 'In tune',
  HeardNote(intonation: Intonation.sharp) => 'Sharp: tune down',
};

/// The note in words: "F sharp 2, 4 cents flat". Empty while there is nothing to say yet.
@visibleForTesting
String saidText(SaidNote? said) {
  if (said == null) return '';
  final SaidNote(:note, :cents) = said;
  final name = [
    note.name[0],
    if (note.name.length > 1) 'sharp',
    if (note.octave case final octave?) '$octave',
  ].join(' ');
  return switch (note.intonation) {
    Intonation.inTune => '$name, in tune',
    Intonation.flat => '$name, ${centsCount(cents.abs())} flat',
    Intonation.sharp => '$name, ${centsCount(cents.abs())} sharp',
  };
}

/// What the string does for what is heard.
StrobeLook lookOf(Heard heard) => switch (heard) {
  Heard(microphone: != Microphone.open) => StrobeLook.off,
  Heard(note: HeardNote(locked: true)) => StrobeLook.locked,
  Heard(note: HeardNote()) => StrobeLook.turning,
  Heard(silence: Silence.brief) => StrobeLook.waiting,
  Heard(playing: true) => StrobeLook.struck,
  Heard(silence: Silence.long) => StrobeLook.resting,
  Heard() => StrobeLook.listening,
};
