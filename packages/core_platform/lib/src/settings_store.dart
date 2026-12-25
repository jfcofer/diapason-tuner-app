/// What the app remembers between runs.
///
/// Implementations: `PlatformSettingsStore` on a device, [FakeSettingsStore] in tests. It is read once
/// at start-up (`docs/ARCHITECTURE.md` §5), stays on this device, and is never backed up
/// (`docs/adr/0044`).
abstract interface class SettingsStore {
  /// Whether the user has ever asked the tuner to listen (`docs/adr/0036`). Never throws: a store that
  /// cannot be read has no consent in it, so the tuner explains itself again.
  Future<bool> listeningConsent();

  /// Remember that the user asked the tuner to listen. Never throws: at worst it is asked again on the
  /// next launch.
  Future<void> saveListeningConsent();
}

/// In-memory [SettingsStore] for tests. Handing one to two launches plays a restart.
class FakeSettingsStore implements SettingsStore {
  /// Creates a store that holds [consent].
  new({this.consent = false});

  /// Whether the consent is stored.
  bool consent;

  @override
  Future<bool> listeningConsent() async => consent;

  @override
  Future<void> saveListeningConsent() async => consent = true;
}
