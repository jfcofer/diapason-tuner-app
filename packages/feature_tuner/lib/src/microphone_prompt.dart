import 'package:core_platform/core_platform.dart';
import 'package:feature_tuner/src/tuner_controller.dart';
import 'package:material_ui/material_ui.dart';

/// The microphone, from the user's side: why the tuner wants it, how to recover a refusal, and, once
/// both are settled, the control that pauses and resumes listening (`docs/adr/0036`).
class MicrophonePrompt extends StatelessWidget {
  /// Creates the prompt for [state], acting through [controller].
  const new({required this.state, required this.controller, super.key});

  /// What the tuner knows and what the user asked of it.
  final TunerState state;

  /// Where the user's choices go.
  final TunerController controller;

  /// Whether, in [state], there is something to explain rather than only a control.
  static bool explains(TunerState state) =>
      !state.listening.consented ||
      !state.launching && state.permission != MicrophonePermissionStatus.granted;

  @override
  Widget build(BuildContext context) {
    final listening = state.listening;
    // Agreed to before, and the permission not read yet: a moment, with nothing to explain in it. Once
    // the user has been asked there is always a way on, even if the system never answers.
    if (listening.consented && state.launching) return const SizedBox.shrink();
    if (!explains(state)) {
      return FilledButton.tonal(
        key: const Key('tuner.listenToggle'),
        onPressed: listening.wanted ? controller.pause : controller.listen,
        child: Text(listening.wanted ? 'Pause listening' : 'Listen'),
      );
    }
    final (message, action, onPressed) = switch (state.permission) {
      MicrophonePermissionStatus.permanentlyDenied => (
        'The microphone is turned off for Diapason. Turn it on in Settings to tune.',
        'Open Settings',
        controller.openSettings,
      ),
      MicrophonePermissionStatus.denied => (
        'Diapason needs the microphone to hear your instrument.',
        'Try again',
        controller.listen,
      ),
      MicrophonePermissionStatus.notDetermined || MicrophonePermissionStatus.granted || null => (
        'Diapason listens to your instrument to show its pitch. '
            'Audio stays on your device: nothing is recorded or sent.',
        'Start listening',
        controller.listen,
      ),
    };
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          message,
          key: const Key('tuner.micMessage'),
          style: Theme.of(context).textTheme.bodyLarge,
        ),
        const SizedBox(height: 16),
        FilledButton(key: const Key('tuner.micAction'), onPressed: onPressed, child: Text(action)),
      ],
    );
  }
}
