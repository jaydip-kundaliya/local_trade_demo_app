import 'package:core_data/core_data.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const policy = DemoMarginPolicy();
  test('delivery and long options are cash funded', () {
    for (final (type, product) in [('equity', 'delivery'), ('option', 'overnight')]) {
      final result = policy.calculate(instrumentType: type, product: product,
          short: false, quantity: 10, pricePaise: 10001, lotSize: 5)!;
      expect(result.initialPaise, 100010);
      expect(result.maintenancePaise, 0);
    }
  });
  test('intraday and overnight futures have distinct simulated rates', () {
    for (final (product, initial, maintenance) in [
      ('intraday', 25003, 20002), ('overnight', 35004, 30003)
    ]) {
      final result = policy.calculate(instrumentType: 'future', product: product,
          short: true, quantity: 10, pricePaise: 10001, lotSize: 5)!;
      expect(result.initialPaise, initial);
      expect(result.maintenancePaise, maintenance);
    }
  });
  test('unsupported risk cannot masquerade as zero margin', () {
    expect(policy.rates(instrumentType: 'option', product: 'intraday', short: true), isNull);
    expect(policy.rates(instrumentType: 'equity', product: 'delivery', short: true), isNull);
    expect(policy.rates(instrumentType: 'unknown', product: 'delivery', short: false), isNull);
    expect(DemoMarginPolicy.leverageExecutionEnabled, isFalse);
    expect(DemoMarginPolicy.shortExecutionEnabled, isFalse);
  });
  test('margin preview never substitutes leverage for full cash', () {
    final preview = policy.previewLongEntry(instrumentType: 'future',
        product: 'intraday', quantity: 5, pricePaise: 10000, lotSize: 5,
        availableCashPaise: 15000)!;
    expect(preview.requirement.initialPaise, 12500);
    expect(preview.fullCashRequiredPaise, 50050);
    expect(preview.fullCashShortfallPaise, 35050);
    expect(preview.leverageEnabled, isFalse);
    expect(policy.previewLongEntry(instrumentType: 'unknown', product: 'delivery',
        quantity: 1, pricePaise: 100, lotSize: 1, availableCashPaise: 0), isNull);
  });
  test('invalid lots, prices and overflow are rejected', () {
    DemoMarginRequirement? calculate(int qty, int price) => policy.calculate(
        instrumentType: 'future', product: 'intraday', short: false,
        quantity: qty, pricePaise: price, lotSize: 5);
    expect(() => calculate(6, 100), throwsArgumentError);
    expect(() => calculate(5, 0), throwsArgumentError);
    expect(() => calculate(10, 9007199254740991), throwsRangeError);
  });
  test('available margin uses settled cash less holds without double counting', () {
    final result = policy.available(const AccountFundsStorageDto(
        availableBalance: 800, settledBalance: 1000, reservedBalance: 200,
        utilisedBalance: 500, deposits: []));
    expect(result.availablePaise, 80000);
    expect(result.deficitPaise, 0);
    final deficit = policy.available(const AccountFundsStorageDto(
        availableBalance: -10, settledBalance: 20, reservedBalance: 30, deposits: []));
    expect(deficit.availablePaise, 0);
    expect(deficit.deficitPaise, 1000);
    expect(() => policy.available(const AccountFundsStorageDto(
        availableBalance: 800, settledBalance: 1000, reservedBalance: 100, deposits: [])), throwsStateError);
  });
  test('existing cash deficit is preserved separately from entry shortfall', () {
    final preview = policy.previewLongEntry(instrumentType: 'equity',
        product: 'delivery', quantity: 1, pricePaise: 10000, lotSize: 1,
        availableCashPaise: -500)!;
    expect(preview.availableCashPaise, 0);
    expect(preview.existingCashDeficitPaise, 500);
    expect(preview.fullCashShortfallPaise, 10010);
    expect(preview.totalCashRecoveryRequiredPaise, 10510);
    expect(preview.hasFundingWarning, isTrue);
    expect(preview.leverageEnabled, isFalse);
  });
  test('exactly funded entry has no warning', () {
    final preview = policy.previewLongEntry(instrumentType: 'equity',
        product: 'delivery', quantity: 1, pricePaise: 10000, lotSize: 1,
        availableCashPaise: 10010)!;
    expect(preview.hasFundingWarning, isFalse);
    expect(preview.totalCashRecoveryRequiredPaise, 0);
  });
}
