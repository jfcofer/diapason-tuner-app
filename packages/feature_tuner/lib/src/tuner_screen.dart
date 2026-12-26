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
    return Stack(
      children: [
        Positioned.fill(
          child: StrobeArc(
            look: look,
            feed: ref.watch(tunerSignalProvider).strobe,
            below: wide ? 0 : NoteWords.roomIn(context),
            child: explains ? null : NoteBlock(words: !wide),
          ),
        ),
        Positioned.fill(
          left: 24 + (explains ? space.aside : (wide ? space.sweep.right : space.listening)),
          right: 24,
          child: SafeArea(child: _Controls(words: wide && !explains)),
        ),
        if (ref.watch(showEngineDiagnosticsProvider))
          const Positioned(top: 0, right: 8, child: SafeArea(child: SessionPanelButton())),
      ],
    );
  }
}

/// Beside the string: what the microphone needs, or how to pause it, with the note's [words] over it where
/// the sweep leaves no room for them.
class _Controls extends ConsumerWidget {
  const new({required this.words});

  final bool words;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Align(
    alignment: Alignment.bottomLeft,
    // It scrolls once the text is larger than the space, instead of losing its end.
    child: SingleChildScrollView(
      padding: const EdgeInsets.symmetric(vertical: 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (words) ...[
            const NoteWords(align: CrossAxisAlignment.start),
            const SizedBox(height: 24),
          ],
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
