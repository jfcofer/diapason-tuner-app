import 'package:core_ui/core_ui.dart';
import 'package:feature_tuner/src/heard.dart';
import 'package:feature_tuner/src/tuner_signal.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// The note, for the open space inside the strobe. With [words] its cents and what they mean go under it;
/// without, there is room for them elsewhere ([NoteWords]).
class NoteBlock extends ConsumerWidget {
  /// Creates the block.
  const new({required this.words, super.key});

  /// Whether the cents and the state go under the note.
  final bool words;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final note = ref.watch(heardNowProvider.select((h) => h.note));
    final colors = context.colors;
    final glyph = Lingering(
      child: note == null
          ? null
          : NoteGlyph(
              key: const Key('tuner.note'),
              letter: note.name[0],
              sharp: note.name.length > 1,
              octave: note.octave,
              color: note.locked ? colors.resolved : colors.ink,
            ),
    );
    if (!words) return glyph;
    return Column(
      children: [
        Expanded(child: glyph),
        const SizedBox(height: 8),
        const NoteWords(),
      ],
    );
  }
}

/// The cents and the tuner's state in words. This is what a screen reader hears of the whole screen: the
/// note once it has settled, and the state while there is none.
class NoteWords extends ConsumerWidget {
  /// Creates the words, against [align].
  const new({this.align = CrossAxisAlignment.center, super.key});

  /// Where they stand.
  final CrossAxisAlignment align;

  /// The room they take under a note, which grows with the system's text size.
  static double roomIn(BuildContext context) => MediaQuery.textScalerOf(context).scale(72);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final heard = ref.watch(heardNowProvider);
    final signal = ref.watch(tunerSignalProvider);
    final colors = context.colors;
    final note = heard.note;
    final color = switch (note?.intonation) {
      null => colors.inkMuted,
      Intonation.inTune => colors.resolved,
      Intonation.flat || Intonation.sharp => colors.drift,
    };
    final words = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: align,
      children: [
        Lingering(
          child: note == null ? null : CentsReadout(cents: signal.cents, color: colors.ink),
        ),
        Text(
          stateText(heard),
          key: const Key('tuner.status'),
          textAlign: align == CrossAxisAlignment.center ? TextAlign.center : TextAlign.start,
          style: Theme.of(context).textTheme.titleMedium?.copyWith(color: color),
        ),
      ],
    );
    return ValueListenableBuilder(
      valueListenable: signal.said,
      builder: (context, said, child) => Semantics(
        key: const Key('tuner.said'),
        container: true,
        liveRegion: true,
        label: note == null ? stateText(heard) : saidText(said),
        child: child,
      ),
      child: ExcludeSemantics(child: words),
    );
  }
}

/// What the tuner is doing, or what to do about the note.
@visibleForTesting
String stateText(Heard heard) => switch (heard) {
  Heard(microphone: Microphone.closed) => 'Not listening',
  Heard(microphone: Microphone.reopening) => 'Reconnecting the microphone…',
  Heard(microphone: Microphone.unusable) => 'The tuner cannot use this device’s microphone.',
  Heard(note: HeardNote(locked: true)) => 'In tune, steady',
  Heard(note: HeardNote(:final intonation)) => switch (intonation) {
    Intonation.flat => 'Flat: tune up',
    Intonation.inTune => 'In tune',
    Intonation.sharp => 'Sharp: tune down',
  },
  Heard(playing: true) => 'Finding the note…',
  Heard() => 'Listening. Play a string.',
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
