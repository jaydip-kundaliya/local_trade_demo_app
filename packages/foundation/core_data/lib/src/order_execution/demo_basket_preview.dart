import '../market/trade_exchange.dart';
import '../orderbook/models/order_dto.dart';
import '../trading/models/fund_dto.dart';
import 'demo_margin_policy.dart';
import 'demo_market_rules.dart';

/// Read-only draft identity. No basket submission or persistent association.
final class DemoBasketLeg {
  const DemoBasketLeg({required this.id, required this.fundId,
    required this.exchange, required this.product, required this.side,
    required this.quantity, required this.pricePaise});
  final String id, fundId, product, side;
  final TradeExchange exchange;
  final int quantity, pricePaise;
}

final class DemoBasketPreview {
  const DemoBasketPreview({required this.basketId, required this.fullCashPaise,
    required this.hypotheticalInitialPaise, required this.additionalCashPaise});
  final String basketId;
  final int fullCashPaise, hypotheticalInitialPaise, additionalCashPaise;
  bool get executionEnabled => false;
}

/// Validates a hypothetical long-entry basket against the supplied catalogue.
/// No hedge offsets, sell proceeds, margin authorization or financial writes.
final class DemoBasketPlan {
  DemoBasketPlan({required this.id, required Iterable<DemoBasketLeg> legs})
      : legs = List.unmodifiable(legs) {
    if (id.trim().isEmpty || this.legs.isEmpty || this.legs.length > 8 ||
        this.legs.any((l) => l.id.trim().isEmpty || l.fundId.trim().isEmpty) ||
        this.legs.map((l) => l.id).toSet().length != this.legs.length) {
      throw ArgumentError('Basket requires a nonempty ID and 1–8 uniquely identified legs.');
    }
  }
  final String id;
  final List<DemoBasketLeg> legs;
  static final _max = BigInt.from(9007199254740991);
  static int _checked(BigInt n) {
    if (n.abs() > _max) throw RangeError('Basket amount exceeds exact paise range.');
    return n.toInt();
  }

  DemoBasketPreview preview({required Iterable<FundDto> catalogue,
      required DateTime now, required int availableCashPaise}) {
    _checked(BigInt.from(availableCashPaise));
    final funds = <String, FundDto>{};
    for (final fund in catalogue) {
      if (funds.containsKey(fund.id)) throw ArgumentError('Duplicate catalogue ID.');
      funds[fund.id] = fund;
    }
    var cash = BigInt.zero;
    var margin = BigInt.zero;
    for (final leg in legs) {
      final fund = funds[leg.fundId];
      if (fund == null || fund.listingFor(leg.exchange) == null) {
        throw ArgumentError('Unknown instrument or exchange for ${leg.id}.');
      }
      final selected = fund.forExchange(leg.exchange);
      if (leg.side != 'buy' || DemoMarketRules.contractUnavailable(
          selected.instrumentType, selected.expiryDate, now) ||
          !DemoMarketRules.validQuantity(leg.quantity, selected.lotSize) ||
          leg.pricePaise <= 0 || BigInt.from(leg.pricePaise) > _max ||
          !DemoMarketRules.validPrice(leg.pricePaise / 100, selected.tickSize)) {
        throw ArgumentError('Unsupported or invalid basket leg ${leg.id}.');
      }
      final result = const DemoMarginPolicy().previewLongEntry(
        instrumentType: selected.instrumentType, product: leg.product,
        quantity: leg.quantity, pricePaise: leg.pricePaise,
        lotSize: selected.lotSize, availableCashPaise: 0);
      if (result == null) throw ArgumentError('Unsupported product for ${leg.id}.');
      cash += BigInt.from(result.fullCashRequiredPaise);
      margin += BigInt.from(result.requirement.initialPaise);
    }
    final shortfall = cash - BigInt.from(availableCashPaise);
    return DemoBasketPreview(basketId: id, fullCashPaise: _checked(cash),
      hypotheticalInitialPaise: _checked(margin),
      additionalCashPaise: _checked(shortfall > BigInt.zero ? shortfall : BigInt.zero));
  }

  /// Inspect explicitly associated existing order IDs. Missing orders remain
  /// unknown, never inferred to have failed or filled. No association is saved.
  Map<String, OrderDto?> inspectOrders({required Map<String, String> orderIdsByLeg,
      required Iterable<OrderDto> orders}) {
    final known = legs.map((l) => l.id).toSet();
    if (orderIdsByLeg.keys.any((id) => !known.contains(id)) ||
        orderIdsByLeg.values.any((id) => id.trim().isEmpty) ||
        orderIdsByLeg.values.toSet().length != orderIdsByLeg.length) {
      throw ArgumentError('Invalid leg/order association.');
    }
    final byId = <String, OrderDto>{};
    for (final order in orders) {
      if (byId.containsKey(order.id)) throw ArgumentError('Duplicate order ID.');
      byId[order.id] = order;
    }
    final result = <String, OrderDto?>{};
    for (final leg in legs) {
      final order = byId[orderIdsByLeg[leg.id]];
      if (order != null && (order.fundId != leg.fundId ||
          order.exchange != leg.exchange.code || order.productType != leg.product ||
          order.side != leg.side || order.quantity != leg.quantity)) {
        throw StateError('Associated order does not match leg ${leg.id}.');
      }
      result[leg.id] = order;
    }
    return Map.unmodifiable(result);
  }
}
