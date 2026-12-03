import 'package:core_data/core_data.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final expiry = DateTime(2026, 8, 25);
  final close = DateTime.utc(2026, 8, 25, 10);
  final open = DateTime.utc(2026, 8, 25, 3, 45);
  PriceCandleDto candle(DateTime at, double price) => PriceCandleDto(
    startedAt: at, open: price, high: price, low: price, close: price,
  );
  DemoExpiryReference? resolve(List<PriceCandleDto> daily, {DateTime? now}) =>
      DemoExpiryHistory.referenceFromHistory(
        history: MockChartHistory(daily: daily, minutes: const []),
        underlyingId: 'RELIANCE_EQ', exchange: TradeExchange.nse,
        expiry: expiry, now: now ?? close,
      );
  test('only the exact completed expiry session supplies a closing reference', () {
    final reference = resolve([candle(open, 1320.05)])!;
    expect(reference.pricePaise, 132005);
    expect(reference.closedAt, close);
    expect(reference.exchange, 'NSE');
    expect(resolve([candle(open, 1320.05)], now: close.subtract(const Duration(seconds: 1))), isNull);
    expect(resolve([candle(open.subtract(const Duration(days: 1)), 1300)]), isNull);
    expect(resolve([candle(open.add(const Duration(days: 1)), 1400)]), isNull);
    expect(resolve([candle(open, 1300), candle(open, 1400)]), isNull);
    expect(resolve([candle(open, 0)]), isNull);
  });
  test('historical reference feeds existing intrinsic value policy', () {
    final reference = resolve([candle(open, 1320)])!;
    int? settle(String side) => DemoExpiryPolicy.settlementUnitPaise(
        instrumentType: 'OPTION', expiry: expiry, now: close,
        underlyingId: 'RELIANCE_EQ', exchange: 'NSE', reference: reference,
        strikePaise: 130000, optionType: side);
    expect(settle('CE'), 2000);
    expect(settle('PE'), 0);
  });
}
