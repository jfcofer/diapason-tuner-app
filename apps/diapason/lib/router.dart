import 'package:feature_metronome/feature_metronome.dart';
import 'package:feature_settings/feature_settings.dart';
import 'package:feature_tuner/feature_tuner.dart';
import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

part 'router.g.dart';

/// The app's routes, generated from the typed classes below: go to one with its own `go` or `push`, never
/// with a path. The tuner opens first. Nothing leads to the other two until they have a screen.
final GoRouter appRouter = GoRouter(
  initialLocation: const TunerRoute().location,
  routes: $appRoutes,
);

/// The tuner destination.
@TypedGoRoute<TunerRoute>(path: '/')
class TunerRoute extends GoRouteData with $TunerRoute {
  /// Creates the route.
  const new();

  @override
  Widget build(BuildContext context, GoRouterState state) => const TunerScreen();
}

/// The metronome destination.
@TypedGoRoute<MetronomeRoute>(path: '/metronome')
class MetronomeRoute extends GoRouteData with $MetronomeRoute {
  /// Creates the route.
  const new();

  @override
  Widget build(BuildContext context, GoRouterState state) => const MetronomeScreen();
}

/// The settings destination.
@TypedGoRoute<SettingsRoute>(path: '/settings')
class SettingsRoute extends GoRouteData with $SettingsRoute {
  /// Creates the route.
  const new();

  @override
  Widget build(BuildContext context, GoRouterState state) => const SettingsScreen();
}
