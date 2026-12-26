@Tags(['golden'])
library;

import 'package:core_ui/core_ui.dart';
import 'package:core_ui/testing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// Every shape the string takes, side by side, with what a feature puts inside it.
const List<(StrobeLook, StrobeLook, int, FakeFeedOf)> _shapes = [
  (StrobeLook.off, StrobeLook.off, 0, _silent),
  (StrobeLook.listening, StrobeLook.listening, 1200, _room),
  (StrobeLook.listening, StrobeLook.turning, 90, _sharp),
  (StrobeLook.turning, StrobeLook.turning, 0, _sharp),
  (StrobeLook.locked, StrobeLook.locked, 0, _silent),
  (StrobeLook.waiting, StrobeLook.waiting, 0, _silent),
];

typedef FakeFeedOf = FakeStrobeFeed Function();
FakeStrobeFeed _silent() => FakeStrobeFeed();
FakeStrobeFeed _room() => FakeStrobeFeed(level: 0.01);
FakeStrobeFeed _sharp() => FakeStrobeFeed(cents: 12, turns: 0.3);

Widget _sheet(Brightness brightness, Size cell, {required bool reduced}) => MaterialApp(
  debugShowCheckedModeBanner: false,
  theme: brightness == Brightness.dark ? DiapasonTheme.dark() : DiapasonTheme.light(),
  home: Builder(
    builder: (context) => MediaQuery(
      data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
      child: Material(
        child: Wrap(
          children: [
            for (final (start, look, _, feed) in _shapes)
              SizedBox.fromSize(
                size: cell,
                child: _Shape(start: start, look: look, feed: feed()),
              ),
          ],
        ),
      ),
    ),
  ),
);

/// A string that starts as [start] and is told [look] by the second build.
class _Shape extends StatelessWidget {
  const new({required this.start, required this.look, required this.feed});

  final StrobeLook start;
  final StrobeLook look;
  final FakeStrobeFeed feed;

  static final ValueNotifier<bool> begun = ValueNotifier(false);

  @override
  Widget build(BuildContext context) => ClipRect(
    child: ValueListenableBuilder(
      valueListenable: begun,
      builder: (context, begun, _) => StrobeArc(
        look: begun ? look : start,
        feed: feed,
        below: 72,
        foot: 96,
        child: look.lit
            ? NoteGlyph(
                letter: 'F',
                sharp: true,
                octave: 2,
                color: look == StrobeLook.locked ? context.colors.resolved : context.colors.ink,
              )
            : null,
      ),
    ),
  );
}

void main() {
  for (final brightness in Brightness.values) {
    for (final (name, cell, reduced) in const [
      ('narrow', Size(320, 480), false),
      ('phone', Size(393, 640), false),
      ('wide', Size(640, 360), false),
      ('phone_reduced', Size(393, 640), true),
    ]) {
      testWidgets('$name, ${brightness.name}', (tester) async {
        tester.view
          ..physicalSize = Size(cell.width * 3, cell.height * 2)
          ..devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        _Shape.begun.value = false;
        await tester.pumpWidget(_sheet(brightness, cell, reduced: reduced));
        for (var i = 0; i < 70; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        _Shape.begun.value = true;
        await tester.pump();
        for (var i = 0; i < 8; i++) {
          await tester.pump(const Duration(milliseconds: 12));
        }
        await expectLater(
          find.byType(Wrap),
          matchesGoldenFile('goldens/strobe_${name}_${brightness.name}.png'),
        );
      });
    }
  }
}
