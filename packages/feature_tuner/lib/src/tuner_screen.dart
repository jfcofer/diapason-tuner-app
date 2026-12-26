import 'package:feature_tuner/src/microphone_fault.dart';
import 'package:feature_tuner/src/microphone_prompt.dart';
import 'package:feature_tuner/src/note_readout.dart';
import 'package:feature_tuner/src/platform_providers.dart';
import 'package:feature_tuner/src/session_panel.dart';
import 'package:feature_tuner/src/tuner_controller.dart';
import 'package:feature_tuner/src/tuner_visibility.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// The tuner screen: the note it hears as text, the microphone's controls and, in dev and stg, the
/// engine's diagnostics. Its looks are temporary until the strobe (`T-033`).
class TunerScreen extends ConsumerWidget {
  /// Creates the tuner screen.
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tuner = ref.watch(tunerControllerProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Diapason')),
      body: TunerVisibility(
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  const NoteReadout(),
                  const SizedBox(height: 32),
                  MicrophonePrompt(
                    state: tuner,
                    controller: ref.read(tunerControllerProvider.notifier),
                  ),
                  const SizedBox(height: 12),
                  const MicrophoneFault(),
                  if (ref.watch(showEngineDiagnosticsProvider)) ...[
                    const SizedBox(height: 32),
                    const SessionPanel(),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
