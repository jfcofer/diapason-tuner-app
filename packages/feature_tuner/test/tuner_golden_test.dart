@Tags(['golden'])
library;

import 'package:core_domain/core_domain.dart';
import 'package:core_platform/core_platform.dart';
import 'package:core_ui/core_ui.dart';
import 'package:feature_tuner/feature_tuner.dart';
import 'package:feature_tuner/testing.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// What each screen of the sheet has heard, from its first launch to a note in tune.
const List<double?> _cents = [null, null, -14, 0.2];

TunerReading _reading(int i, double? cents) => TunerReading(
  epoch: 1,
  end: 48000 + i * 960,
  sampleRate: 48000,
  playing: cents != null,
  needleHz: cents == null ? null : 92.4986 * (1 + cents * 0.00057779),
  locked: cents != null && cents.abs() < 1 && i > 20,
);

void main() {
  for (final brightness in Brightness.values) {
    for (final (name, size) in const [
      ('narrow', Size(320, 568)),
      ('phone', Size(393, 851)),
      ('wide', Size(851, 393)),
    ]) {
      testWidgets('$name, ${brightness.name}', (tester) async {
        final wide = size.width > size.height;
        tester.view
          ..physicalSize = wide
              ? Size(size.width * 2, size.height * 2)
              : Size(size.width * 4, size.height)
          ..devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final launches = [
          for (var i = 0; i < _cents.length; i++)
            TunerFakes(
              permission: FakeMicrophonePermission(
                initial: i == 0
                    ? MicrophonePermissionStatus.notDetermined
                    : MicrophonePermissionStatus.granted,
              ),
              settings: FakeSettingsStore(consent: i > 0),
            ),
        ];
        await tester.pumpWidget(
          MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: brightness == Brightness.dark ? DiapasonTheme.dark() : DiapasonTheme.light(),
            home: Wrap(
              children: [
                for (final fakes in launches)
                  SizedBox.fromSize(
                    size: size,
                    child: ProviderScope(overrides: fakes.overrides, child: const TunerScreen()),
                  ),
              ],
            ),
          ),
        );
        await tester.pump();
        for (var i = 0; i < 40; i++) {
          for (final (screen, fakes) in launches.indexed) {
            fakes.engine.emitReading(_reading(i, _cents[screen]));
          }
          await tester.pump(const Duration(milliseconds: 20));
        }
        await expectLater(
          find.byType(Wrap).first,
          matchesGoldenFile('goldens/tuner_${name}_${brightness.name}.png'),
        );
      });
    }
  }
}
