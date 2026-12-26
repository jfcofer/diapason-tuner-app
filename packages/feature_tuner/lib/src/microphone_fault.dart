import 'package:audio_engine/audio_engine.dart';
import 'package:core_domain/core_domain.dart';
import 'package:core_platform/core_platform.dart';
import 'package:feature_tuner/src/tuner_controller.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'microphone_fault.g.dart';

/// Why the tuner hears nothing although the microphone is allowed, and whether it is the microphone's
/// doing. `null` while all is well, or while the permission is what is missing: that is
/// `MicrophonePrompt`'s to explain.
@riverpod
({AudioFault fault, bool input})? microphoneFault(Ref ref) {
  final granted = ref.watch(
    tunerControllerProvider.select((t) => t.permission == MicrophonePermissionStatus.granted),
  );
  // Only the two faults, or this would run with every snapshot.
  final (input, stream) = ref.watch(
    sessionSnapshotProvider.select((s) => (s.value?.inputFault, s.value?.fault)),
  );
  final fault = input ?? stream;
  return granted && fault != null ? (fault: fault, input: input != null) : null;
}

/// Says why the tuner hears nothing, and offers the way back.
class MicrophoneFault extends ConsumerWidget {
  /// Creates the notice.
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final fault = ref.watch(microphoneFaultProvider);
    if (fault == null) return const SizedBox.shrink();
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          switch (fault.fault) {
            AudioFault.configurationUnsupported =>
              'This device refused the audio settings the tuner needs.',
            AudioFault.internal => 'Something went wrong in the audio engine.',
            _ when fault.input => 'The microphone is not available. Another app may be using it.',
            _ => 'The audio stopped and did not come back.',
          },
          key: const Key('tuner.fault'),
          style: Theme.of(context).textTheme.bodyLarge,
        ),
        const SizedBox(height: 12),
        FilledButton(
          key: const Key('tuner.retryMic'),
          onPressed: ref.read(tunerControllerProvider.notifier).retry,
          child: const Text('Try again'),
        ),
        const SizedBox(height: 12),
      ],
    );
  }
}
