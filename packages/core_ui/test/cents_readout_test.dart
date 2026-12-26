import 'package:core_ui/core_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('cents carry their sign, zero has none, and one is one', () {
    expect(centsText(null), '');
    expect(centsText(4), '+4 cents');
    expect(centsText(-4), '−4 cents');
    expect(centsText(0), '0 cents');
    expect(centsText(-1), '−1 cent');
  });

  testWidgets('a value between two whole cents does not show both in turn', (tester) async {
    final cents = ValueNotifier<double?>(2.4);
    addTearDown(cents.dispose);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: CentsReadout(cents: cents, color: DiapasonColors.dark.ink),
      ),
    );
    Future<String> at(double value) async {
      cents.value = value;
      await tester.pump();
      return tester.widget<Text>(find.byType(Text)).data!;
    }

    expect(await at(2.4), '+2 cents');
    expect(await at(2.6), '+2 cents');
    expect(await at(2.8), '+3 cents');
    expect(await at(2.4), '+3 cents');
    expect(await at(-0.2), '0 cents');
  });

  testWidgets('the last cents stay for the fade, and nothing under them says them', (tester) async {
    final cents = ValueNotifier<double?>(null);
    addTearDown(cents.dispose);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: CentsReadout(cents: cents, color: DiapasonColors.dark.ink),
      ),
    );
    String shown() => tester.widget<Text>(find.byType(Text)).data!;
    expect(shown(), '');
    cents.value = -2;
    await tester.pump();
    cents.value = null;
    await tester.pump();
    expect(shown(), '−2 cents');
  });
}
