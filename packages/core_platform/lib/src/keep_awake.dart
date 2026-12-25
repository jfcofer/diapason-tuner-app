/// Keeps the screen on while the app needs it (`docs/PLATFORM_AUDIO.md` §6).
///
/// Implementations: `PlatformKeepAwake` on a device, [FakeKeepAwake] in tests. It covers only this app's
/// own window: once the app is out of sight, the system's timeout applies whatever was asked.
abstract interface class KeepAwake {
  /// Keep the screen on, or let it sleep again. Never throws: a screen that sleeps is no fault.
  Future<void> set({required bool on});
}

/// In-memory [KeepAwake] for tests.
class FakeKeepAwake implements KeepAwake {
  /// Whether the screen is being kept on.
  bool on = false;

  @override
  Future<void> set({required bool on}) async => this.on = on;
}
