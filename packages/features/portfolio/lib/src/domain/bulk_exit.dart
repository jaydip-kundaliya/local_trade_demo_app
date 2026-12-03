import 'dart:convert';
import 'package:core_data/core_data.dart';
import 'portfolio_snapshot.dart';

/// A reviewed position cannot silently become a different position while the
/// confirmation dialog is open. Only scoped long inventory is eligible.
class BulkExitSelection {
  BulkExitSelection(PortfolioLine line)
      : identity = line.identity, quantity = line.available,
        history = signature(line.trades);
  final PositionIdentity identity;
  final int quantity;
  final String history;
  static String signature(Iterable<(OrderDto, OrderFill)> fills) => jsonEncode(
      fills.map((row) => jsonEncode([row.$1.id, row.$2.toJson()])).toList()..sort());
}

class BulkExitResult {
  const BulkExitResult(this.identity, this.requested, this.executed, this.message);
  final PositionIdentity identity;
  final int requested, executed;
  final String message;
}

/// One immediate, liquidity-limited exit per selected position. No pending
/// remainder, automatic retries, or cancellation of unrelated orders.
abstract final class BulkExit {
  static (List<OrderDto>, List<BulkExitResult>) plan(List<OrderDto> orders,
      List<BulkExitSelection> selections, Map<String, FundDto> funds,
      Map<String, LivePriceTick> quotes, DateTime now) {
    final next = orders.toList();
    final results = <BulkExitResult>[];
    final seen = <PositionIdentity>{};
    for (final selection in selections) {
      final key = selection.identity;
      if (!seen.add(key)) continue;
      BulkExitResult skipped(String reason) => BulkExitResult(key, selection.quantity, 0, reason);
      final related = next.where((o) => PositionIdentity.forOrder(o) == key).toList();
      final position = PositionInventory.replay(next).positions[key];
      if (!key.productScoped || selection.quantity <= 0 || position == null ||
          position.quantity != selection.quantity || related.any(PositionInventory.active) ||
          BulkExitSelection.signature(related.expand((o) => o.executionFills.map((f) => (o,f)))) != selection.history) {
        results.add(skipped('Inventory or pending orders changed; review again.')); continue;
      }
      final tick = quotes[key.marketKey];
      final fund = funds[key.fundId];
      final listing = fund?.listingFor(key.exchange);
      if (!DemoMarketRules.regularSession(now) || tick == null || fund == null || listing == null ||
          tick.instrumentId != key.marketKey || !DemoMarketRules.freshQuote(tick.timestamp, now) ||
          !DemoMarketRules.regularSession(tick.timestamp) || !DemoMarketRules.validQuotePrice(tick.ltp) ||
          DemoMarketRules.contractUnavailable(fund.instrumentType, fund.expiryDate, now) ||
          related.expand((o) => o.executionFills).any((f) => f.executedAt.isAfter(tick.timestamp))) {
        results.add(skipped('No eligible fresh session quote.')); continue;
      }
      final derivative = fund.instrumentType.toUpperCase() != 'EQUITY';
      final step = derivative ? fund.lotSize : 1;
      final capacity = DemoMarketRules.capacity(lotSize: fund.lotSize, derivative: derivative);
      final liquidity = DemoMarketRules.liquidityKey(key.marketKey, tick.timestamp);
      final id = 'bulk_exit_${base64Url.encode(utf8.encode(key.encoded))}_${tick.timestamp.millisecondsSinceEpoch ~/ 1000}';
      if (next.any((o) => o.id == id) || !DemoMarketRules.validQuantity(selection.quantity, step)) {
        results.add(skipped('Already attempted this quote or invalid lot.')); continue;
      }
      final units = DemoMarketRules.executableQuantity(next, liquidity, pending: selection.quantity,
          capacity: capacity, step: step, remainingInPass: capacity);
      final price = DemoMarketRules.boundExecutionPrice(fund.instrumentType,
          DemoMarketRules.marketPrice(tick.ltp, listing.tickSize, 'sell'), listing.previousClose, listing.tickSize);
      if (units <= 0 || !DemoMarketRules.withinCircuit(fund.instrumentType, tick.ltp, listing.previousClose, listing.tickSize) ||
          !DemoMarketRules.validPrice(price, listing.tickSize) || !DemoMarketRules.withinMarketProtection(tick.ltp, price)) {
        results.add(skipped('Liquidity or price protection blocked exit.')); continue;
      }
      final gross = BigInt.from(units) * BigInt.from((price * 100).round());
      if (gross > BigInt.from(PositionCostBasis.maxExact)) { results.add(skipped('Value exceeds supported range.')); continue; }
      final fee = OrderFill.chargesFor(gross.toInt(), product: key.product!);
      if (gross < BigInt.from(fee)) { results.add(skipped('Charges exceed proceeds.')); continue; }
      final seed = OrderDto(id: id, fundId: fund.id, symbol: fund.symbol, companyName: fund.companyName,
          exchange: key.exchange.code, instrumentType: fund.instrumentType.toLowerCase(), side: 'sell',
          orderType: 'market', productType: key.product!, productScoped: true, status: 'open',
          quantity: units, filledQuantity: 0, pendingQuantity: units, ltp: tick.ltp, validity: 'DAY',
          createdAt: now, updatedAt: now, submittedFeeEstimatePaise: fee,
          history: [OrderHistoryEntry('Confirmed portfolio bulk exit', now)]);
      next.add(seed.fillAt(size: units, price: price, time: now, liquidityKey: liquidity));
      results.add(BulkExitResult(key, selection.quantity, units, units == selection.quantity ? 'Closed' : 'Partial exit; review remaining quantity.'));
    }
    return (next, results);
  }
}
