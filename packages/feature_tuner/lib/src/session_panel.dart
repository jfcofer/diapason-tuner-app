import 'dart:math' as math;

import 'package:audio_engine/audio_engine.dart';
import 'package:core_domain/core_domain.dart';
import 'package:feature_tuner/src/tuner_controller.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// Development diagnostics: the engine's builds, the live session and the test tone. The dev and stg
/// flavours show it (`docs/CI_RELEASE.md` §6), until the overlay replaces it (`T-002e`).
///
/// It rebuilds on every snapshot, about 30 times a second, because it prints the input level as text.
class SessionPanel extends ConsumerWidget {
  /// Creates the panel.
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(engineStatusProvider);
    final snapshot = ref.watch(sessionSnapshotProvider).value;
    final toneWanted = ref.watch(tunerControllerProvider.select((t) => t.toneWanted));

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Text(status.dspBuild, key: const Key('tuner.dspBuild')),
        Text(status.engineBuild),
        if (snapshot != null) ...[const SizedBox(height: 12), _Readout(snapshot: snapshot)],
        const SizedBox(height: 12),
        OutlinedButton(
          key: const Key('tuner.testTone'),
          onPressed: ref.read(tunerControllerProvider.notifier).toggleTestTone,
          child: Text(toneWanted ? 'Stop test tone' : 'Play A4 test tone'),
        ),
      ],
    );
  }
}

class _Readout extends StatelessWidget {
  const new({required this.snapshot});

  final SessionSnapshot snapshot;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final rms = snapshot.inputRms;
    final level = rms > 0
        ? '${(20 * math.log(rms) / math.ln10).toStringAsFixed(1)} dBFS'
        : 'silence';
    final lines = <String>[
      'Stream: ${snapshot.state.name} at ${snapshot.sampleRate} Hz',
      if (snapshot.inputActive) 'Microphone: $level' else 'Microphone: off',
      if (snapshot.diagnostics.requestedInputPreset case final requested?)
        'Preset: ${requested.name} requested, ${_presetName(snapshot.diagnostics)} obtained',
      if (snapshot.callbackLoad case final load?)
        _callbackLine(snapshot.diagnostics.worstCallback, load),
      if (snapshot.diagnostics.bufferFrames case final buffer?)
        _bufferLine(buffer, snapshot.diagnostics),
      if (snapshot.inputActive) _analysisLine(snapshot.diagnostics),
      if (snapshot.inputFault case final fault?) 'Microphone unavailable: ${fault.name}',
      if (snapshot.fault case final fault?) 'Audio stopped: ${fault.name}',
      if (snapshot.rebuilds > 0) 'Audio route changed ${snapshot.rebuilds}×',
    ];
    return Column(
      key: const Key('tuner.readout'),
      mainAxisSize: MainAxisSize.min,
      children: [for (final line in lines) Text(line, style: textTheme.bodyMedium)],
    );
  }
}

/// The preset obtained, by name, or the platform's own code when it is one this app never asks for.
String _presetName(StreamDiagnostics diagnostics) => switch (diagnostics.inputPreset) {
  null => 'unknown',
  InputPreset.other => 'code ${diagnostics.inputPresetCode}',
  final preset => preset.name,
};

/// The slowest callback, and its share of the time a burst allows (`docs/AUDIO_ENGINE.md` §1).
String _callbackLine(Duration worst, double load) =>
    'Callback: worst ${worst.inMicroseconds} µs, ${(load * 100).toStringAsFixed(1)} % of a burst';

/// The output buffer as grown so far (`docs/adr/0025`), and the microphone frames drained at start.
String _bufferLine(int buffer, StreamDiagnostics diagnostics) =>
    'Buffer: $buffer of ${diagnostics.bufferCapacityFrames ?? '?'} frames, '
    '${diagnostics.inputFramesShed} input frames shed';

/// Whether the tuner's analysis hears the microphone, and what it was too slow to take.
String _analysisLine(StreamDiagnostics diagnostics) => diagnostics.analysing
    ? 'Analysis: running, ${diagnostics.blocksDropped} blocks dropped'
    : 'Analysis: not at this sample rate';
