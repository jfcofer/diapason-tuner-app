import 'dart:math' as math;

import 'package:core_ui/core_ui.dart';
import 'package:feature_tuner/src/microphone_fault.dart';
import 'package:feature_tuner/src/microphone_prompt.dart';
import 'package:feature_tuner/src/note_block.dart';
import 'package:feature_tuner/src/platform_providers.dart';
import 'package:feature_tuner/src/session_panel.dart';
import 'package:feature_tuner/src/tuner_controller.dart';
import 'package:feature_tuner/src/tuner_signal.dart';
import 'package:feature_tuner/src/tuner_visibility.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// The tuner: one string, the strobe it coils into, the note inside it, and the microphone's controls
/// (`docs/DESIGN_SYSTEM.md` §6).
class TunerScreen extends StatelessWidget {
  /// Creates the tuner screen.
  const new({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    body: TunerVisibility(
      child: SafeArea(
        child: LayoutBuilder(builder: (context, constraints) => _Tuner(size: constraints.biggest)),
      ),
    ),
  );
}

class _Tuner extends ConsumerWidget {
  const new({required this.size});

  final Size size;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final look = ref.watch(heardNowProvider.select(lookOf));
    // The explanation takes the space of the note, as there is none to show before the microphone opens.
    final explains =
        ref.watch(tunerControllerProvider.select(MicrophonePrompt.explains)) ||
        ref.watch(microphoneFaultProvider) != null;
    final wide = size.width > size.height;
    final space = StrobeArc.spaceIn(size);
    final signal = ref.watch(tunerSignalProvider);
    final note = ref.watch(heardNowProvider.select((h) => h.note));
    return Stack(
      children: [
        Positioned.fill(
          child: StrobeArc(
            look: look,
            feed: signal.strobe,
            below: wide ? 0 : NoteWords.roomIn(context),
            foot: wide ? 0 : _Controls.roomIn(context),
            child: explains ? null : NoteBlock(words: !wide),
          ),
        ),
        if (wide)
          Positioned.fill(
            left: space.sweep.right + 24,
            right: 16,
            child: Align(
              alignment: Alignment.centerLeft,
              child: Lingering(
                child: note == null
                    ? null
                    : NoteWords(note, cents: signal.cents, align: CrossAxisAlignment.start),
              ),
            ),
          ),
        Positioned.fill(
          left: space.aside + 24,
          right: space.aside + 24,
          child: const SafeArea(child: _Controls()),
        ),
        if (ref.watch(showEngineDiagnosticsProvider))
          const Positioned(top: 0, right: 8, child: SafeArea(child: SessionPanelButton())),
      ],
    );
  }
}

/// At the bottom, in the middle, where a thumb finds it: how to start, pause and start again, always in one
/// place. What the microphone needs is explained over it.
class _Controls extends ConsumerWidget {
  const new();

  static const double _margin = 24;

  /// The height one button takes at the bottom of the screen.
  static double roomIn(BuildContext context) =>
      2 * _margin +
      math.max(kMinInteractiveDimension, MediaQuery.textScalerOf(context).scale(20) + 20) +
      MediaQuery.paddingOf(context).bottom;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Align(
    alignment: Alignment.bottomCenter,
    // It scrolls once the text is larger than the space, instead of losing its end.
    child: SingleChildScrollView(
      padding: const EdgeInsets.symmetric(vertical: _margin),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const MicrophoneFault(),
          MicrophonePrompt(
            state: ref.watch(tunerControllerProvider),
            controller: ref.read(tunerControllerProvider.notifier),
          ),
        ],
      ),
    ),
  );
}
