import 'package:core_data/core_data.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('long and short gross P&L', () {
    expect(PositionValuation.unrealised(10, 100000, 12000), 20000);
    expect(PositionValuation.unrealised(-10, 100000, 8000), 20000);
    expect(PositionValuation.unrealised(-10, 100000, 12000), -20000);
    expect(PositionValuation.unrealised(10, 100000, 0), -100000);
  });
  test('equity does not deduct reservations twice', () {
    final result = PositionValuation.account(settledPaise: 900000,
        reservedPaise: 50000, positions: {'f': (10, 100000)}, marks: {'f': 12000});
    expect(result.equityPaise, 1020000);
    expect(result.availablePaise, 850000);
    expect(result.unrealisedPaise, 20000);
  });
  test('missing mark invalidates totals, cash deficit remains known', () {
    final result = PositionValuation.account(settledPaise: 10,
        reservedPaise: 20, positions: {'f': (1, 100)}, marks: {});
    expect(result.equityPaise, isNull);
    expect(result.unrealisedPaise, isNull);
    expect(result.cashDeficitPaise, 10);
    expect(result.missingMarks, ['f']);
  });
  test('freshness and instrument identity', () {
    final now = DateTime.utc(2026, 12, 3, 5);
    final tick = LivePriceTick(instrumentId: 'f:NSE', symbol: 'F',
        ltpMinor: 100, previousLtpMinor: 100, previousCloseMinor: 100,
        changeMinor: 0, changePercent: 0, direction: LivePriceDirection.flat,
        timestamp: now, sequence: 1);
    expect(PositionValuation.freshMark(tick, 'f:NSE', now), 100);
    expect(PositionValuation.freshMark(tick, 'f:BSE', now), isNull);
    expect(PositionValuation.freshMark(tick, 'f:NSE', now.add(const Duration(seconds: 11))), isNull);
    expect(PositionValuation.freshMark(tick, 'f:NSE', now.subtract(const Duration(seconds: 1))), isNull);
  });
  test('unsupported short account is rejected', () {
    expect(() => PositionValuation.account(settledPaise: 100,
        reservedPaise: 0, positions: {'f': (-1, 100)}, marks: {'f': 100}), throwsStateError);
  });
}
