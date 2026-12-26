import 'package:core_ui/core_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('cents carry their sign, and zero has none', () {
    expect(centsText(null), '');
    expect(centsText(4.25), '+4.3 cents');
    expect(centsText(-4.25), '−4.3 cents');
    expect(centsText(-0.04), '0.0 cents');
    expect(centsText(49.96), '+50.0 cents');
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
    expect(shown(), '−2.0 cents');
  });
}
