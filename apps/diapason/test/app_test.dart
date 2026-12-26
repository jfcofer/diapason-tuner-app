import 'package:audio_engine/audio_engine.dart';
import 'package:core_domain/core_domain.dart';
import 'package:diapason/app.dart';
import 'package:diapason/flavor.dart';
import 'package:diapason/router.dart';
import 'package:feature_tuner/feature_tuner.dart';
import 'package:feature_tuner/testing.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show MaterialLocalizations, MaterialPage;

void main() {
  testWidgets('starts on the tuner with the engine value rendered', (tester) async {
    final fake = FakeAudioEngine(
      status: const EngineStatus(
        dspBuild: 'diapason_dsp 0.1.0',
        engineBuild: 'diapason_engine 0.1.0',
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: TunerFakes(engine: fake, diagnostics: true).overrides,
        child: const DiapasonApp(),
      ),
    );
    await tester.pumpAndSettle();

    // The router's initial location is the tuner, and the value it shows came from the engine.
    expect(find.byType(TunerScreen), findsOneWidget);
    await tester.tap(find.byKey(const Key('tuner.diagnostics')));
    await tester.pumpAndSettle();
    expect(find.text('diapason_dsp 0.1.0'), findsOneWidget);
  });

  // go_router asks whether the app is a `MaterialApp`, and gives its pages no transition if not. The SDK's
  // class of that name and `material_ui`'s are two classes, so a mix of them passed unnoticed (T-038).
  testWidgets('the router builds Material pages', (tester) async {
    await tester.pumpWidget(
      ProviderScope(overrides: TunerFakes().overrides, child: const DiapasonApp()),
    );
    await tester.pump();

    final page = ModalRoute.of(tester.element(find.byType(TunerScreen)))?.settings;
    expect(page, isA<MaterialPage<void>>());
  });

  testWidgets("Material's own strings come in both launch languages", (tester) async {
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    for (final (language, cancel) in [('en', 'Cancel'), ('es', 'Cancelar')]) {
      tester.platformDispatcher.localesTestValue = [Locale(language)];
      await tester.pumpWidget(
        ProviderScope(overrides: TunerFakes().overrides, child: const DiapasonApp()),
      );
      await tester.pump();

      final context = tester.element(find.byType(TunerScreen));
      expect(MaterialLocalizations.of(context).cancelButtonLabel, cancel);
    }
  });

  testWidgets('leaving the tuner by the router and coming back listens again (L11)', (
    tester,
  ) async {
    final fakes = TunerFakes();
    addTearDown(() => appRouter.go(const TunerRoute().location));
    await tester.pumpWidget(ProviderScope(overrides: fakes.overrides, child: const DiapasonApp()));
    await tester.pump();
    await tester.tap(find.byKey(const Key('tuner.micAction')));
    await tester.pump();
    await tester.pump();
    expect(fakes.engine.current.inputActive, isTrue);

    Future<void> until(bool Function() done) async {
      for (var i = 0; i < 200 && !done(); i++) {
        await tester.pump(const Duration(milliseconds: 10));
      }
    }

    // Back at once, before the old page is hidden; on the frame that hides it; and once it has gone.
    for (final wait in <Future<void> Function()>[
      tester.pump,
      () => until(() => !fakes.engine.current.inputActive),
      tester.pumpAndSettle,
    ]) {
      appRouter.go(const MetronomeRoute().location);
      await wait();
      appRouter.go(const TunerRoute().location);
      await tester.pump();
      await until(() => false); // whatever the transitions do, they are over
      expect(fakes.engine.current.inputActive, isTrue);
    }
    appRouter.go(const MetronomeRoute().location);
    await tester.pumpAndSettle();
    expect(fakes.engine.current.state, SessionState.stopped);
  });

  test('flavour defaults to dev when no --dart-define-from-file is supplied', () {
    // Tests run without the flavour defines, so this documents the fallback rather than the
    // configured value - the configured values are exercised by the flavour builds themselves.
    expect(Flavor.current, Flavor.dev);
    expect(Flavor.appTitle, 'Diapason (Dev)');
  });
}
