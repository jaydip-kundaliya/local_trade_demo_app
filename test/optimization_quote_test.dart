import 'package:core_ui/core_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('quote selectors compare displayed values and tick identity', () {
    const a = MarketQuoteViewData(ltp: 100, change: 1, changePercent: 1,
        liveUpdateId: 1);
    const same = MarketQuoteViewData(ltp: 100, change: 1, changePercent: 1,
        liveUpdateId: 1);
    const next = MarketQuoteViewData(ltp: 100, change: 1, changePercent: 1,
        liveUpdateId: 2);
    expect(a, same);
    expect(a.hashCode, same.hashCode);
    expect(a, isNot(next));
  });
}
