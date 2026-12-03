import 'package:core_ui/core_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('privacy masks personal values but not public prices', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: PrivacyModeScope(
      enabled: true,
      child: Column(children: [
        SensitiveValueText('personal balance'),
        SensitiveValueText('public LTP', isMasked: false),
      ]),
    )));
    expect(find.text('personal balance'), findsNothing);
    expect(find.text(PrivacyMask.number), findsOneWidget);
    expect(find.text('public LTP'), findsOneWidget);
  });

  test('sparkline painter only repaints changed data or styling', () {
    const old = MarketSparklinePainter([100, 100.05], 0.05, Colors.blue);
    const same = MarketSparklinePainter([100, 100.05], 0.05, Colors.blue);
    const changed = MarketSparklinePainter([100, 100.10], 0.05, Colors.blue);
    expect(same.shouldRepaint(old), isFalse);
    expect(changed.shouldRepaint(old), isTrue);
  });
}
