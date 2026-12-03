import 'dart:convert';

import '../orderbook/models/order_dto.dart';
import '../live_price/models/live_price_tick.dart';
import '../trading/models/fund_dto.dart';
import '../positions/models/position_inventory.dart';
import '../positions/models/product_position_audit.dart';
import 'demo_market_rules.dart';

/// Only authoritative product-scoped long inventory is eligible. Pooled
/// legacy holdings are never assigned a product by an automatic exit.
abstract final class IntradaySquareOff {
  static bool scopedIntraday(OrderDto order) => order.productScoped &&
      order.productType.trim().toLowerCase() == 'intraday';

  static List<ProductPositionCandidate> due(List<OrderDto> orders, DateTime now) {
    if (!orders.any(scopedIntraday)) return const [];
    final inventory = PositionInventory.replay(orders);
    final projection = {for (final row in inventory.positions.entries)
      row.key.encoded: (row.value.quantity, row.value.costPaise)};
    final audit = ProductPositionAudit.reconcile(orders, projection);
    final candidates = audit.cutoffCandidates(now).where((p) {
      final key = PositionIdentity(fundId: p.key.fundId,
          exchange: p.key.exchange, product: p.key.product);
      return (inventory.positions[key]?.quantity ?? 0) > 0;
    }).toList();
    candidates.sort((a,b) => identity(a).encoded.compareTo(identity(b).encoded));
    return List.unmodifiable(candidates);
  }

  static PositionIdentity identity(ProductPositionCandidate candidate) =>
      PositionIdentity(fundId: candidate.key.fundId,
        exchange: candidate.key.exchange, product: candidate.key.product);

  static bool entryAllowed(List<OrderDto> orders, OrderDto order, DateTime now) {
    if (!scopedIntraday(order) || order.side != 'buy') return true;
    if (!DemoMarketRules.regularSession(now) || DemoMarketRules.squareOffDue(now)) return false;
    return !due(orders, now).any((p) => identity(p) == PositionIdentity.forOrder(order));
  }

  static List<OrderDto> cancelConflicts(List<OrderDto> orders, DateTime now) {
    final keys = due(orders, now).map(identity).toSet();
    return orders.map((o) {
      if (!scopedIntraday(o) || !PositionInventory.active(o)) return o;
      final priorDay = DemoMarketRules.sessionDate(o.createdAt)
          .isBefore(DemoMarketRules.sessionDate(now));
      if (!keys.contains(PositionIdentity.forOrder(o)) &&
          !DemoMarketRules.squareOffDue(now) && !priorDay) return o;
      return o.copyWith(status: 'cancelled', pendingQuantity: 0,
        updatedAt: now, history: [...o.history,
          OrderHistoryEntry('Intraday cutoff: pending remainder cancelled', now)]);
    }).toList(growable: false);
  }

  /// Build an actual order-book mutation from committed inventory and fresh
  /// executable quotes. The caller must commit the result in OrderStore.mutate.
  /// No catalogue fallback or financial writes outside that boundary.
  static List<OrderDto> planExits(List<OrderDto> orders,
      Map<String, LivePriceTick> quotes, Map<String, FundDto> funds,
      DateTime now) {
    final next = IntradaySquareOff.cancelConflicts(orders, now).toList();
    if (!DemoMarketRules.isOpen(now) || !DemoMarketRules.regularSession(now)) return next;
    for (final candidate in IntradaySquareOff.due(next, now)) {
      final key = IntradaySquareOff.identity(candidate);
      final tick = quotes[key.marketKey];
      final fund = funds[key.fundId];
      final listing = fund?.listingFor(key.exchange);
      if (tick == null || tick.sequence < 0 || fund == null || listing == null ||
          tick.instrumentId != key.marketKey || fund.id != key.fundId ||
          !DemoMarketRules.freshQuote(tick.timestamp, now) ||
          !DemoMarketRules.regularSession(tick.timestamp) ||
          !DemoMarketRules.validQuotePrice(tick.ltp) ||
          DemoMarketRules.contractUnavailable(fund.instrumentType, fund.expiryDate, now)) continue;
      // Do not close inventory acquired after the quote was observed.
      if (next.where((o) => PositionIdentity.forOrder(o) == key)
          .expand((o) => o.executionFills).any((f) => f.executedAt.isAfter(tick.timestamp))) continue;
      final id = IntradaySquareOff.exitId(key, tick.timestamp);
      if (next.any((o) => o.id == id)) continue;
      final step = fund.instrumentType.toUpperCase() == 'EQUITY' ? 1 : fund.lotSize;
      final capacity = DemoMarketRules.capacity(lotSize: fund.lotSize,
          derivative: fund.instrumentType.toUpperCase() != 'EQUITY');
      final liquidity = DemoMarketRules.liquidityKey(key.marketKey, tick.timestamp);
      final owned = PositionInventory.replay(next).positions[key]?.quantity ?? 0;
      if (!DemoMarketRules.validQuantity(owned, step)) continue;
      final units = DemoMarketRules.executableQuantity(next, liquidity,
          pending: owned, capacity: capacity, step: step, remainingInPass: capacity);
      if (units <= 0 || !DemoMarketRules.withinCircuit(fund.instrumentType,
          tick.ltp, listing.previousClose, listing.tickSize)) continue;
      final price = DemoMarketRules.boundExecutionPrice(fund.instrumentType,
          DemoMarketRules.marketPrice(tick.ltp, listing.tickSize, 'sell'),
          listing.previousClose, listing.tickSize);
      if (!DemoMarketRules.validPrice(price, listing.tickSize) ||
          !DemoMarketRules.withinMarketProtection(tick.ltp, price)) continue;
      final gross = BigInt.from(units) * BigInt.from((price * 100).round());
      if (gross > BigInt.from(9007199254740991)) continue;
      // A very small sale must not create a cash debit from fee rounding.
      final fee = OrderFill.chargesFor(gross.toInt(), product: 'intraday');
      if (gross < BigInt.from(fee)) continue;
      final seed = OrderDto(id: id, fundId: fund.id, symbol: fund.symbol,
        companyName: fund.companyName, exchange: key.exchange.code,
        instrumentType: fund.instrumentType.toLowerCase(), side: 'sell',
        orderType: 'market', productType: 'intraday', productScoped: true,
        status: 'open', quantity: units, filledQuantity: 0, pendingQuantity: units,
        ltp: tick.ltp, validity: 'DAY', createdAt: now, updatedAt: now,
        submittedFeeEstimatePaise: fee,
        history: [OrderHistoryEntry('Automatic intraday square-off', now)]);
      next.add(seed.fillAt(size: units, price: price, time: now, liquidityKey: liquidity));
    }
    return next;
  }

  /// Stable per-position, per-quote-second ID. A restart or repeated tick
  /// cannot execute the same slice twice. Later liquidity buckets may retry.
  static String exitId(PositionIdentity key, DateTime quoteTime) =>
      'squareoff_${base64Url.encode(utf8.encode(key.encoded))}_${quoteTime.millisecondsSinceEpoch ~/ 1000}';
}
