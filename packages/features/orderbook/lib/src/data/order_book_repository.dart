import 'package:core_data/core_data.dart';

class OrderBookRepository {
  OrderBookRepository(this.store, this.funds, this.positions, this.market, this.prices);
  final OrderStore store;
  final AccountFundsLocalApi funds;
  final PositionService positions;
  final TradingLocalApi market;
  final LivePriceStreamManager prices;
  Stream<OrderBookChange> get changes => store.changes;
  Future<List<OrderDto>> load() => store.getOrders();
  Future<int> cancel(Set<String> ids) => store.cancelAll(ids);

  static bool canAmend(OrderDto order) => OrderStore.isActive(order.status) &&
    order.validity.toUpperCase() != 'IOC' && order.orderType != 'market' &&
    (order.orderType != 'stopLossMarket' || order.status == 'triggerPending');

  Future<void> amend(OrderDto expected, {required int quantity, double? limit, double? trigger}) async {
    final catalog = await market.getFunds();
    final fund = catalog.where((f) => f.id == expected.fundId).firstOrNull;
    final exchange = TradeExchange.parse(expected.exchange);
    final listing = fund?.listingFor(exchange);
    if (fund == null || listing == null) throw StateError('Instrument is unavailable.');
    await store.mutate((orders) async {
      final current = orders.where((o) => o.id == expected.id).firstOrNull;
      if (current == null || !identical(current, expected) || !canAmend(current)) {
        throw StateError('Order changed. Refresh and try again.');
      }
      if (DemoMarketRules.expired(current.validity, current.createdAt, DateTime.now())) {
        throw StateError('Order has expired.');
      }
      final lot = fund.instrumentType.toUpperCase() == 'EQUITY' ? 1 : fund.lotSize;
      if (quantity <= current.filledQuantity || lot <= 0 || quantity % lot != 0) throw StateError('Quantity must exceed completed fills and respect lot size ($lot).');
      final needsLimit = current.orderType == 'limit' || current.orderType == 'stopLoss';
      final needsTrigger = current.status == 'triggerPending';
      bool validPrice(double? p) => p != null && p.isFinite && p > 0 && listing.tickSize > 0 && (p / listing.tickSize - (p / listing.tickSize).round()).abs() < 0.00001;
      if (needsLimit && !validPrice(limit)) throw StateError('Enter a valid tick-aligned limit price.');
      if (needsTrigger && !validPrice(trigger)) throw StateError('Enter a valid tick-aligned trigger price.');
      if (needsTrigger) {
        final quote = prices.latestFor(MarketInstrumentKey(fundId: fund.id, exchange: exchange).value)?.ltp ?? listing.ltp;
        if (current.side == 'buy' ? trigger! <= quote : trigger! >= quote) throw StateError('Trigger must be on the correct side of the current price.');
        if (needsLimit && (current.side == 'buy' ? limit! < trigger! : limit! > trigger!)) throw StateError('Limit price must respect trigger price.');
      }
      final next = current.copyWith(quantity: quantity, pendingQuantity: quantity-current.filledQuantity,
        limitPrice: needsLimit ? limit : null, triggerPrice: needsTrigger ? trigger : null,
        updatedAt: DateTime.now());
      if (current.side == 'buy') {
        final available = OrderCashLedger.paise((await funds.read()).availableBalance);
        final extra = OrderCashLedger([next]).reservedPaise - OrderCashLedger([current]).reservedPaise;
        if (extra > available) throw StateError('Insufficient funds for amendment.');
      } else {
        final available = positions.availableSellQuantityFromOrders(orders, fundId: current.fundId, exchange: exchange) + current.pendingQuantity;
        if (next.pendingQuantity > available) throw StateError('Insufficient sellable quantity.');
      }
      return orders.map((o) => o.id == current.id ? next : o).toList();
    });
  }
}
