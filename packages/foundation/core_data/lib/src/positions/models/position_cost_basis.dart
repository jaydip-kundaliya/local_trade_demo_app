/// Pure fill accounting, independent of order submission and margin policy.
/// Cost is non-negative integer paise for either direction; quantity is signed.
/// Realised P&L excludes charges (the financial ledger records charges separately).
final class PositionCostBasis {
  const PositionCostBasis.flat() : quantity = 0, costPaise = 0;
  PositionCostBasis({required this.quantity, required this.costPaise}) {
    if (costPaise < 0 || (quantity == 0 && costPaise != 0)) {
      throw ArgumentError('Invalid position cost basis.');
    }
    checked(BigInt.from(quantity));
    checked(BigInt.from(costPaise));
  }

  // Native SQLite uses signed 64-bit integers, but exact cross-platform
  // monetary and quantity values are intentionally limited to 53 bits.
  static const maxExact = 9007199254740991;
  static int checked(BigInt value) {
    if (value.abs() > BigInt.from(maxExact)) {
      throw RangeError('Position amount or quantity exceeds supported exact range.');
    }
    return value.toInt();
  }

  final int quantity;
  final int costPaise;

  double? get averagePricePaise =>
      quantity == 0 ? null : costPaise / quantity.abs();

  /// [allowShort] is for isolated accounting calculations only. The existing
  /// production simulation must leave it false until margin/risk integration.
  PositionFillResult applyFill({
    required bool isBuy,
    required int units,
    required int valuePaise,
    bool allowShort = false,
  }) {
    if (units <= 0 || valuePaise < 0) {
      throw ArgumentError('Invalid fill quantity or value.');
    }
    checked(BigInt.from(units));
    checked(BigInt.from(valuePaise));
    if (!allowShort && (quantity < 0 || (!isBuy && units > quantity))) {
      throw StateError('Fill would create a short position.');
    }
    final delta = isBuy ? units : -units;
    final nextQuantity = checked(BigInt.from(quantity) + BigInt.from(delta));
    if (quantity == 0 || (quantity > 0) == isBuy) {
      return PositionFillResult(
        PositionCostBasis(quantity: nextQuantity,
            costPaise: checked(BigInt.from(costPaise) + BigInt.from(valuePaise))),
        0, openedUnits: units, openedValuePaise: valuePaise);
    }
    final oldUnits = quantity.abs();
    final closed = units < oldUnits ? units : oldUnits;
    final remaining = oldUnits - closed;
    // Round remaining basis, rather than independently rounding both parts.
    // This preserves the existing ledger rounding and exact cost conservation.
    final remainingCost = _portion(costPaise, remaining, oldUnits);
    final closedCost = costPaise - remainingCost;
    final closingValue = _portion(valuePaise, closed, units);
    final realised = checked(quantity > 0
        ? BigInt.from(closingValue) - BigInt.from(closedCost)
        : BigInt.from(closedCost) - BigInt.from(closingValue));
    final nextCost = remaining > 0 ? remainingCost : valuePaise - closingValue;
    return PositionFillResult(
      PositionCostBasis(quantity: nextQuantity, costPaise: nextCost), realised,
      closedUnits: closed, closedCostPaise: closedCost,
      closingValuePaise: closingValue, openedUnits: units - closed,
      openedValuePaise: valuePaise - closingValue);
  }

  static int _portion(int amount, int part, int whole) {
    // BigInt prevents intermediate multiplication overflow. The quotient is
    // bounded by the original non-negative amount.
    return ((BigInt.from(amount) * BigInt.from(part) +
            BigInt.from(whole ~/ 2)) ~/ BigInt.from(whole)).toInt();
  }
}

final class PositionFillResult {
  const PositionFillResult(this.position, this.realisedGrossPaise, {
    this.closedUnits = 0, this.closedCostPaise = 0,
    this.closingValuePaise = 0, this.openedUnits = 0,
    this.openedValuePaise = 0,
  });
  final PositionCostBasis position;
  final int realisedGrossPaise;
  final int closedUnits, closedCostPaise, closingValuePaise;
  final int openedUnits, openedValuePaise;
  bool get isReversal => closedUnits > 0 && openedUnits > 0;
}
