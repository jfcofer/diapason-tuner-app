@Tags(['golden'])
library;

import 'package:core_ui/core_ui.dart';
import 'package:core_ui/testing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// How long before the picture the last string that changes does so.
const int _lead = 456;

/// Every shape the string takes, side by side: what it did, what it does since so many milliseconds before
/// the picture, and what it measures.
const List<(StrobeLook, StrobeLook, int, FakeFeedOf)> _shapes = [
  (StrobeLook.off, StrobeLook.off, 0, _silent),
  (StrobeLook.listening, StrobeLook.listening, 0, _room),
  (StrobeLook.listening, StrobeLook.struck, 96, _silent),
  (StrobeLook.listening, StrobeLook.turning, 96, _sharp),
  (StrobeLook.turning, StrobeLook.turning, 0, _sharp),
  (StrobeLook.turning, StrobeLook.locked, _lead, _silent),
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
            for (final (start, look, since, feed) in _shapes)
              SizedBox.fromSize(
                size: cell,
                child: _Shape(start: start, look: look, since: since, feed: feed()),
              ),
          ],
        ),
      ),
    ),
  ),
);

/// A string that is as [start] says, until [since] milliseconds before the picture.
class _Shape extends StatelessWidget {
  const new({required this.start, required this.look, required this.since, required this.feed});

  final StrobeLook start;
  final StrobeLook look;
  final int since;
  final FakeStrobeFeed feed;

  /// Milliseconds until the picture.
  static final ValueNotifier<int> left = ValueNotifier(_lead);

  @override
  Widget build(BuildContext context) => ClipRect(
    child: ValueListenableBuilder(
      valueListenable: left,
      builder: (context, left, _) => StrobeArc(
        look: left <= since ? look : start,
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
          ..physicalSize = Size(cell.width * 4, cell.height * 2)
          ..devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        _Shape.left.value = _lead + 1;
        await tester.pumpWidget(_sheet(brightness, cell, reduced: reduced));
        for (var i = 0; i < 70; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        for (var left = _lead; left > 0; left -= 12) {
          _Shape.left.value = left;
          await tester.pump();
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
