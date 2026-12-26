import 'package:audio_engine/audio_engine.dart';
import 'package:core_domain/core_domain.dart';
import 'package:core_platform/core_platform.dart';
import 'package:feature_tuner/src/tuner_controller.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// Why the tuner hears nothing although the microphone is allowed, and the way back. Nothing while all
/// is well; a refused permission is `MicrophonePrompt`'s.
class MicrophoneFault extends ConsumerWidget {
  /// Creates the notice.
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Only the two faults, or this would rebuild with every snapshot.
    final (input, stream) = ref.watch(
      sessionSnapshotProvider.select((s) => (s.value?.inputFault, s.value?.fault)),
    );
    final granted = ref.watch(
      tunerControllerProvider.select((t) => t.permission == MicrophonePermissionStatus.granted),
    );
    if (!granted || (input == null && stream == null)) return const SizedBox.shrink();
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Text(
          switch (input ?? stream) {
            AudioFault.configurationUnsupported =>
              'This device refused the audio settings the tuner needs.',
            AudioFault.internal => 'Something went wrong in the audio engine.',
            _ when input != null => 'The microphone is not available. Another app may be using it.',
            _ => 'The audio stopped and did not come back.',
          },
          key: const Key('tuner.fault'),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 12),
        FilledButton(
          key: const Key('tuner.retryMic'),
          onPressed: ref.read(tunerControllerProvider.notifier).retry,
          child: const Text('Try again'),
        ),
      ],
    );
  }
}
