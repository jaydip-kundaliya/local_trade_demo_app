import 'package:core_data/core_data.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  tearDown(() => DemoMarketRules.sessionMode.value = DemoSessionMode.automatic);
  test('manual open and closed override the session clock', () {
    final weekend = DateTime.utc(2026, 12, 5, 6);
    final weekday = DateTime.utc(2026, 12, 3, 6);
    DemoMarketRules.sessionMode.value = DemoSessionMode.open;
    expect(DemoMarketRules.isOpen(weekend), isTrue);
    expect(DemoMarketRules.canSubmit('DAY', weekend), isTrue);
    expect(DemoMarketRules.regularSession(weekend), isFalse);
    DemoMarketRules.sessionMode.value = DemoSessionMode.closed;
    expect(DemoMarketRules.isOpen(weekday), isFalse);
    expect(DemoMarketRules.canSubmit('DAY', weekday), isFalse);
    expect(DemoMarketRules.canSubmit('AMO', weekday), isTrue);
    DemoMarketRules.sessionMode.value = DemoSessionMode.automatic;
    expect(DemoMarketRules.isOpen(weekday), isTrue);
  });
}
