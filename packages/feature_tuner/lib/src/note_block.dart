import 'package:feature_tuner/src/heard.dart';
import 'package:feature_tuner/src/tuner_signal.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// The note, its cents and what they mean, as text. Deliberately bare: it proves the path from the
/// microphone, and the strobe replaces it (`T-032`, `T-033`).
class NoteReadout extends ConsumerWidget {
  /// Creates the readout.
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final heard = ref.watch(heardNowProvider);
    final textTheme = Theme.of(context).textTheme;
    final note = heard.note;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Text(
          note == null ? '–' : '${note.name}${note.octave ?? ''}',
          key: const Key('tuner.note'),
          style: textTheme.displayLarge,
        ),
        const _Cents(),
        Text(_status(heard), key: const Key('tuner.status'), style: textTheme.titleMedium),
      ],
    );
  }
}

/// The cents, repainted with every reading and nothing else with it. Out of the semantics tree: a
/// screen reader has no use for a number that changes faster than it can be said.
class _Cents extends ConsumerWidget {
  const new();

  @override
  Widget build(BuildContext context, WidgetRef ref) => ExcludeSemantics(
    child: RepaintBoundary(
      child: ValueListenableBuilder(
        valueListenable: ref.watch(tunerSignalProvider).cents,
        builder: (context, cents, _) => Text(
          centsText(cents),
          key: const Key('tuner.cents'),
          style: Theme.of(context).textTheme.headlineMedium
              ?.copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
        ),
      ),
    ),
  );
}

/// [cents] with its sign, to a tenth. Empty without a note, and never a negative zero.
@visibleForTesting
String centsText(double? cents) {
  if (cents == null) return '';
  final digits = cents.abs().toStringAsFixed(1);
  final sign = switch (cents) {
    _ when digits == '0.0' => '',
    < 0 => '−',
    _ => '+',
  };
  return '$sign$digits cents';
}

String _status(Heard heard) => switch (heard) {
  Heard(microphone: Microphone.closed) => 'Not listening',
  Heard(microphone: Microphone.reopening) => 'Reconnecting the microphone…',
  Heard(microphone: Microphone.unusable) => 'The tuner cannot use this device’s microphone.',
  Heard(note: HeardNote(locked: true)) => 'In tune, steady',
  Heard(note: HeardNote(:final intonation)) => switch (intonation) {
    Intonation.flat => 'Flat',
    Intonation.inTune => 'In tune',
    Intonation.sharp => 'Sharp',
  },
  Heard(playing: true) => 'Finding the note…',
  Heard() => 'Listening. Play a string.',
};
