import 'package:core_data/src/positions/models/position_cost_basis.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('long buys accumulate exact paise and weighted average', () {
    final first = const PositionCostBasis.flat().applyFill(
        isBuy: true, units: 10, valuePaise: 100000).position;
    final next = first.applyFill(isBuy: true, units: 5, valuePaise: 65000);
    expect(next.position.quantity, 15);
    expect(next.position.costPaise, 165000);
    expect(next.position.averagePricePaise, 11000);
    expect(next.realisedGrossPaise, 0);
  });
  test('partial close conserves rounded cost and full exit clears basis', () {
    final initial = PositionCostBasis(quantity: 3, costPaise: 100);
    final partial = initial.applyFill(isBuy: false, units: 1, valuePaise: 50);
    expect(partial.position.quantity, 2);
    expect(partial.position.costPaise, 67);
    expect(partial.realisedGrossPaise, 17);
    final closed = partial.position.applyFill(isBuy: false, units: 2, valuePaise: 0);
    expect(closed.position.quantity, 0);
    expect(closed.position.costPaise, 0);
    expect(closed.realisedGrossPaise, -67);
    expect(closed.position.averagePricePaise, isNull);
  });
  test('short trades remain blocked by default', () {
    expect(() => const PositionCostBasis.flat().applyFill(
      isBuy: false, units: 1, valuePaise: 100), throwsStateError);
    expect(() => PositionCostBasis(quantity: 2, costPaise: 200).applyFill(
      isBuy: false, units: 3, valuePaise: 300), throwsStateError);
  });
  test('isolated short accounting covers partial buyback and reversal', () {
    final short = const PositionCostBasis.flat().applyFill(
      isBuy: false, units: 5, valuePaise: 500, allowShort: true).position;
    final cover = short.applyFill(isBuy: true, units: 2, valuePaise: 160, allowShort: true);
    expect(cover.position.quantity, -3);
    expect(cover.position.costPaise, 300);
    expect(cover.realisedGrossPaise, 40);
    final reverse = cover.position.applyFill(isBuy: true, units: 5, valuePaise: 400, allowShort: true);
    expect(reverse.position.quantity, 2);
    expect(reverse.position.costPaise, 160);
    expect(reverse.realisedGrossPaise, 60);
  });
  test('isolated long to short reversal allocates only excess as new basis', () {
    final reversed = PositionCostBasis(quantity: 3, costPaise: 300).applyFill(
      isBuy: false, units: 5, valuePaise: 600, allowShort: true);
    expect(reversed.position.quantity, -2);
    expect(reversed.position.costPaise, 240);
    expect(reversed.realisedGrossPaise, 60);
  });
  test('invalid fills and states rejected', () {
    expect(() => PositionCostBasis(quantity: 0, costPaise: 1), throwsArgumentError);
    expect(() => const PositionCostBasis.flat().applyFill(isBuy: true, units: 0, valuePaise: 100), throwsArgumentError);
    expect(() => const PositionCostBasis.flat().applyFill(isBuy: true, units: 1, valuePaise: -1), throwsArgumentError);
  });
}
