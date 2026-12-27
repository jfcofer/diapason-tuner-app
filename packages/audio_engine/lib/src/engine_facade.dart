import 'dart:async';

import 'package:audio_engine/src/latest.dart';
import 'package:audio_engine/src/rust/api/session.dart' as ffi;
import 'package:audio_engine/src/rust/api/simple.dart' as ffi;
import 'package:audio_engine/src/rust/frb_generated.dart';
import 'package:core_domain/core_domain.dart';

/// Talks to the Rust engine: commands in, [SessionSnapshot]s and [TunerReading]s out
/// (`docs/ARCHITECTURE.md` §4).
///
/// Implementations: [AudioEngine] over the real bridge, and `FakeAudioEngine` in memory. Both
/// must pass `verifyEngineContract` (`package:audio_engine/testing.dart`). Features and widget
/// tests depend on this interface, never on the generated bindings, so a UI test never loads a
/// native library.
///
/// Every command returns at once; its effect shows up in a later snapshot.
abstract interface class EngineHandle {
  /// Prepare the engine. Must complete before any other call.
  Future<void> initialize();

  /// Which builds are running.
  EngineStatus status();

  /// The session: about 30 times a second while a stream runs or is being reopened, and otherwise once
  /// after each command, or after several that come together (`docs/adr/0050`). Broadcast: a new listener
  /// gets the latest at once.
  Stream<SessionSnapshot> get snapshots;

  /// What the tuner hears, up to 120 times a second while the microphone is open and there is
  /// something new, silence included. None without the microphone, and none once it is closed.
  /// Broadcast. Nothing crosses the bridge while nobody listens, so listen only while it is shown.
  Stream<TunerReading> get readings;

  /// Run the stream, with the microphone if [input]. Asking for the microphone again retries it
  /// after an input fault.
  void start({required bool input});

  /// Tell the engine whether the microphone permission is [granted]. Call it whenever the
  /// permission is read or requested. A refused microphone is never opened: the stream runs without
  /// it, and [SessionSnapshot.inputFault] is [AudioFault.permissionDenied]. Granting it later brings
  /// the microphone back to a running stream.
  void setMicrophoneAccess({required bool granted});

  /// Close the stream.
  void stop();

  /// Play a test tone at [frequencyHz] with peak [amplitude] in 0 to 1, kept across rebuilds.
  void startTone({required double frequencyHz, required double amplitude});

  /// Stop the test tone.
  void stopTone();
}

/// The real engine, over the flutter_rust_bridge boundary.
class AudioEngine implements EngineHandle {
  /// Creates a handle for a device with [capabilities], from which the engine chooses the
  /// microphone's input preset (`docs/adr/0024`). Call [initialize] before anything else.
  new({this.capabilities = AudioDeviceCapabilities.unknown});

  /// What the platform reported about the device.
  final AudioDeviceCapabilities capabilities;

  ffi.AudioSession? _session;
  final Latest<SessionSnapshot> _snapshots = Latest();

  /// Rust keeps one subscriber, so every listener shares it. It is there only while they are: a
  /// bridge stream nobody listens to would queue every reading for good.
  late final StreamController<TunerReading> _readings = StreamController.broadcast(
    onListen: () => _bridged = _live.readings().map(_toReading).listen(_readings.add),
    onCancel: () => _bridged?.cancel(),
  );
  StreamSubscription<TunerReading>? _bridged;

  ffi.AudioSession get _live {
    final session = _session;
    if (session == null) throw StateError('call initialize() before using the engine');
    return session;
  }

  @override
  Future<void> initialize() async {
    if (_session != null) return;
    await RustLib.init();
    final session = ffi.AudioSession.spawn(
      capabilities: ffi.DeviceCapabilitiesDto(
        unprocessedSource: capabilities.unprocessedSource,
        lowLatency: capabilities.lowLatency,
      ),
    );
    _session = session;
    // Subscribe once, for the life of the app, and share it: Rust keeps one subscriber.
    session.snapshots().map(_toDomain).listen(_snapshots.add);
  }

  @override
  EngineStatus status() {
    final status = ffi.engineStatus();
    // Map the generated type into the domain type here, at the boundary, so nothing above this
    // layer holds a bridge-generated object.
    return EngineStatus(dspBuild: status.dspBuild, engineBuild: status.engineBuild);
  }

  @override
  Stream<SessionSnapshot> get snapshots {
    if (_session == null) throw StateError('call initialize() before using the engine');
    return _snapshots.stream;
  }

  @override
  Stream<TunerReading> get readings {
    if (_session == null) throw StateError('call initialize() before using the engine');
    return _readings.stream;
  }

  @override
  void start({required bool input}) => _live.start(input: input);

  @override
  void setMicrophoneAccess({required bool granted}) => _live.setMicrophoneAccess(granted: granted);

  @override
  void stop() => _live.stop();

  @override
  void startTone({required double frequencyHz, required double amplitude}) =>
      _live.startTone(frequencyHz: frequencyHz, amplitude: amplitude);

  @override
  void stopTone() => _live.stopTone();
}

SessionSnapshot _toDomain(ffi.SessionSnapshotDto dto) => SessionSnapshot(
  state: switch (dto.state) {
    ffi.SessionStateDto.stopped => SessionState.stopped,
    ffi.SessionStateDto.running => SessionState.running,
    ffi.SessionStateDto.recovering => SessionState.recovering,
    ffi.SessionStateDto.failed => SessionState.failed,
  },
  sampleRate: dto.sampleRate,
  inputActive: dto.inputActive,
  inputRms: dto.inputRms,
  toneHz: dto.toneHz,
  rebuilds: dto.rebuilds,
  fault: _fault(dto.fault),
  inputFault: _fault(dto.inputFault),
  diagnostics: StreamDiagnostics(
    backend: dto.backend,
    maxBlockFrames: dto.maxBlockFrames,
    framesPlayed: dto.frames,
    callbacks: dto.callbacks,
    worstCallback: Duration(microseconds: dto.worstCallbackNs ~/ 1000),
    inputUnderruns: dto.inputUnderruns,
    xruns: dto.xruns,
    framesPerBurst: dto.framesPerBurst,
    bufferFrames: dto.bufferFrames,
    bufferCapacityFrames: dto.bufferCapacityFrames,
    inputFramesShed: dto.inputFramesShed,
    requestedInputPreset: _preset(dto.requestedInputPreset),
    inputPreset: _preset(dto.inputPreset),
    inputPresetCode: dto.inputPresetCode,
    outputPath: _path(dto.outputLowLatency, dto.outputExclusive),
    inputPath: _path(dto.inputLowLatency, dto.inputExclusive),
    lastError: dto.lastError,
    commandsDropped: dto.commandsDropped,
    analysing: dto.analysing,
    blocksDropped: dto.blocksDropped,
  ),
);

TunerReading _toReading(ffi.TunerReadingDto dto) => TunerReading(
  epoch: dto.epoch,
  end: dto.end,
  sampleRate: dto.sampleRate,
  playing: dto.playing,
  frequencyHz: dto.frequencyHz,
  clarity: dto.clarity,
  needleHz: dto.needleHz,
  octaveKnown: dto.octaveKnown,
  held: dto.held,
  locked: dto.locked,
  phase: TurnedPhase(cycles: dto.phaseCycles, samples: dto.phaseSamples),
  needlePhase: TurnedPhase(cycles: dto.needlePhaseCycles, samples: dto.needlePhaseSamples),
  clockFrame: dto.clockFrame,
  clockHostTimeNs: dto.clockHostTimeNs,
  calledNs: dto.calledNs,
);

InputPreset? _preset(ffi.InputPresetDto? preset) => switch (preset) {
  null => null,
  ffi.InputPresetDto.unprocessed => InputPreset.unprocessed,
  ffi.InputPresetDto.voiceRecognition => InputPreset.voiceRecognition,
  ffi.InputPresetDto.other => InputPreset.other,
};

AudioFault? _fault(ffi.FaultDto? fault) => switch (fault) {
  null => null,
  ffi.FaultDto.permissionDenied => AudioFault.permissionDenied,
  ffi.FaultDto.deviceUnavailable => AudioFault.deviceUnavailable,
  ffi.FaultDto.configurationUnsupported => AudioFault.configurationUnsupported,
  ffi.FaultDto.internal => AudioFault.internal,
};

GrantedPath? _path(bool? lowLatency, bool? exclusive) => lowLatency == null || exclusive == null
    ? null
    : GrantedPath(lowLatency: lowLatency, exclusive: exclusive);
