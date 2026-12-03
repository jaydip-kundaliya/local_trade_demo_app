import 'package:core_data/core_data.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final expiry = DateTime(2027, 1, 28);
  final close = DateTime.utc(2027, 1, 28, 10);
  DemoExpiryReference ref({int price = 11000, DateTime? at,
      String underlying = 'RELIANCE_EQ', String exchange = 'NSE'}) =>
      DemoExpiryReference(underlyingId: underlying, exchange: exchange,
          closedAt: at ?? close, pricePaise: price, sourceId: 'demo-close-1');
  int? settle(String type, {String? side, int? strike = 10000,
      DemoExpiryReference? reference, DateTime? now}) =>
      DemoExpiryPolicy.settlementUnitPaise(instrumentType: type,
          expiry: expiry, now: now ?? close, underlyingId: 'RELIANCE_EQ',
          exchange: 'NSE', reference: reference, strikePaise: strike,
          optionType: side);
  test('expiry is IST close, and missing derivative expiry is blocked', () {
    expect(DemoMarketRules.contractExpiryClose(expiry), close);
    expect(DemoMarketRules.contractUnavailable('FUTURE', null, close), true);
    expect(DemoMarketRules.contractUnavailable('OPTION', null, close), true);
    expect(DemoMarketRules.contractUnavailable('equity', null, close), false);
    expect(DemoMarketRules.contractUnavailable('OPTION', expiry,
        close.subtract(const Duration(microseconds: 1))), false);
    expect(DemoMarketRules.contractUnavailable('OPTION', expiry, close), true);
  });
  test('exact closing reference required, even after restart time', () {
    expect(settle('FUTURE', reference: ref()), 11000);
    expect(settle('FUTURE', reference: ref(), now: close.add(const Duration(days: 2))), 11000);
    expect(settle('FUTURE'), isNull);
    expect(settle('FUTURE', reference: ref(), now: close.subtract(const Duration(seconds: 1))), isNull);
    expect(settle('FUTURE', reference: ref(at: close.add(const Duration(seconds: 1)))), isNull);
    expect(settle('FUTURE', reference: ref(underlying: 'TCS_EQ')), isNull);
    expect(settle('FUTURE', reference: ref(exchange: 'BSE')), isNull);
    expect(settle('FUTURE', reference: ref(price: 0)), isNull);
  });
  test('call and put intrinsic values and zero expiry in integer paise', () {
    expect(settle('OPTION', side: 'CE', reference: ref()), 1000);
    expect(settle('OPTION', side: 'PE', reference: ref()), 0);
    expect(settle('OPTION', side: 'CE', reference: ref(price: 9000)), 0);
    expect(settle('OPTION', side: 'PE', reference: ref(price: 9000)), 1000);
    expect(settle('OPTION', side: 'PE', reference: ref(price: 10000)), 0);
    expect(() => settle('OPTION', side: 'unknown', reference: ref()), throwsArgumentError);
    expect(() => settle('OPTION', side: 'CE', strike: null, reference: ref()), throwsArgumentError);
  });
  test('gross settlement value validates lots and allows zero', () {
    expect(DemoExpiryPolicy.grossValuePaise(units: 250, lotSize: 250, unitPricePaise: 1000), 250000);
    expect(DemoExpiryPolicy.grossValuePaise(units: 250, lotSize: 250, unitPricePaise: 0), 0);
    expect(() => DemoExpiryPolicy.grossValuePaise(units: 251, lotSize: 250, unitPricePaise: 1000), throwsArgumentError);
    expect(() => DemoExpiryPolicy.grossValuePaise(units: 2, lotSize: 1, unitPricePaise: DemoExpiryPolicy.maxPaise), throwsRangeError);
  });
}
