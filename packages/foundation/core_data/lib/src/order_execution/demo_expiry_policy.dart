import 'demo_market_rules.dart';

/// An explicitly supplied completed-session closing reference, not an LTP.
/// The caller must obtain it from a trusted simulated close record. This model
/// does not persist, capture or certify a source record.
final class DemoExpiryReference {
  const DemoExpiryReference({required this.underlyingId,
    required this.exchange, required this.closedAt, required this.pricePaise,
    required this.sourceId});
  final String underlyingId, exchange, sourceId;
  final DateTime closedAt;
  final int pricePaise;
}

/// Pure settlement preview for the current full-cash model. No ledger writes,
/// automatic liquidation, margin releases or settlement authorization.
abstract final class DemoExpiryPolicy {
  static const version = 'demo-expiry-v1';
  static const maxPaise = 9007199254740991;

  /// Returns null when the contract has not expired or its exact closing
  /// reference is unavailable. Never falls back to current LTP or seed price.
  static int? settlementUnitPaise({required String instrumentType,
      required DateTime expiry, required DateTime now,
      required String underlyingId, required String exchange,
      required DemoExpiryReference? reference, int? strikePaise,
      String? optionType}) {
    final type = instrumentType.trim().toUpperCase();
    if (type != 'FUTURE' && type != 'OPTION') {
      throw ArgumentError('Settlement requires a derivative.');
    }
    if (underlyingId.trim().isEmpty || exchange.trim().isEmpty) {
      throw ArgumentError('Missing underlying or exchange identity.');
    }
    final side = optionType?.trim().toUpperCase();
    if (type == 'OPTION' && (strikePaise == null || strikePaise <= 0 ||
        strikePaise > maxPaise || !const {'CE', 'CALL', 'PE', 'PUT'}.contains(side))) {
      throw ArgumentError('Invalid option strike or type.');
    }
    final close = DemoMarketRules.contractExpiryClose(expiry);
    if (now.toUtc().isBefore(close) || reference == null ||
        reference.underlyingId != underlyingId || reference.exchange != exchange ||
        reference.sourceId.trim().isEmpty ||
        !reference.closedAt.isAtSameMomentAs(close) ||
        reference.pricePaise <= 0 || reference.pricePaise > maxPaise) {
      return null;
    }
    final spot = reference.pricePaise;
    if (type == 'FUTURE') return spot;
    final strike = strikePaise!;
    final intrinsic = side == 'CE' || side == 'CALL' ? spot - strike : strike - spot;
    return intrinsic > 0 ? intrinsic : 0;
  }

  /// Gross closing value, not futures variation margin or net profit.
  static int grossValuePaise({required int units, required int lotSize,
      required int unitPricePaise}) {
    if (units <= 0 || lotSize <= 0 || units % lotSize != 0 ||
        unitPricePaise < 0 || unitPricePaise > maxPaise) {
      throw ArgumentError('Invalid settlement quantity or price.');
    }
    final value = BigInt.from(units) * BigInt.from(unitPricePaise);
    if (value > BigInt.from(maxPaise)) throw RangeError('Settlement value too large.');
    return value.toInt();
  }
}
