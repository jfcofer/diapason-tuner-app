import 'dart:async';

import 'package:feature_tuner/src/platform_providers.dart';
import 'package:flutter/foundation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'listening_choice.g.dart';

/// What the user has chosen about listening (`docs/adr/0036`).
@immutable
final class ListeningChoice {
  /// Creates a choice.
  const new({required this.consented, this.paused = false});

  /// The user has asked the tuner to listen, in this run or an earlier one.
  final bool consented;

  /// The user has paused it since. It ends with the run: a new launch listens again.
  final bool paused;

  /// Whether the tuner should listen whenever it is in front of the user.
  bool get wanted => consented && !paused;

  @override
  bool operator ==(Object other) =>
      other is ListeningChoice && other.consented == consented && other.paused == paused;

  @override
  int get hashCode => Object.hash(consented, paused);
}

/// The [ListeningChoice], for the whole run: it outlives the tuner's screen, so a pause still holds when
/// the user comes back to it.
@Riverpod(keepAlive: true)
class Listening extends _$Listening {
  @override
  ListeningChoice build() => ListeningChoice(consented: ref.read(listeningConsentAtLaunchProvider));

  /// The user asked to listen. The first time, that is the consent, and it is stored.
  void ask() {
    if (!state.consented) unawaited(ref.read(settingsStoreProvider).saveListeningConsent());
    state = const ListeningChoice(consented: true);
  }

  /// The user asked for quiet.
  void pause() => state = ListeningChoice(consented: state.consented, paused: true);
}
