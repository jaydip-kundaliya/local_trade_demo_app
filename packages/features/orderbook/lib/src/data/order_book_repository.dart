import 'dart:convert';
import 'dart:math';
import 'package:core_data/core_data.dart';

class OrderBookRepository {
  OrderBookRepository(this.store, this.funds, this.positions, this.market, this.prices, this.storage);
  final KeyValueStorage storage;
  static const pendingKey = 'order_pending_modification_v1';
  bool _requestBusy = false;
  final OrderStore store;
  final AccountFundsLocalApi funds;
  final PositionService positions;
  final TradingLocalApi market;
  final LivePriceStreamManager prices;
  Stream<OrderBookChange> get changes => store.changes;
  Future<List<OrderDto>> load() => store.getOrders();

  Future<List<FundDto>>? _quoteCatalogue;

  /// Resolve public quotes using the same catalogue and shared native streamer.
  Future<LiveInstrumentSeed?> publicQuoteSeed(OrderDto order) async {
    final List<FundDto> funds;
    try {
      funds = await (_quoteCatalogue ??= market.getFunds());
    } catch (_) {
      _quoteCatalogue = null;
      rethrow;
    }
    final exchange = TradeExchange.parse(order.exchange);
    final fund = funds.where((item) => item.id == order.fundId).firstOrNull;
    final listing = fund?.listingFor(exchange);
    if (fund == null || listing == null || listing.ltp <= 0 ||
        listing.previousClose <= 0 || listing.tickSize <= 0) return null;
    return LiveInstrumentSeed.fromPrices(
      marketKey: MarketInstrumentKey(fundId: fund.id, exchange: exchange).value,
      fundId: fund.id,
      exchange: exchange,
      symbol: fund.symbol,
      ltp: listing.ltp,
      previousClose: listing.previousClose,
      tickSize: listing.tickSize,
      assetType: switch (fund.instrumentType.toUpperCase()) {
        'EQUITY' => LiveMarketAssetType.equity,
        'FUTURE' => LiveMarketAssetType.future,
        _ => LiveMarketAssetType.option,
      },
    );
  }
  Future<PendingOrderModification?> pendingModification() async {
    final raw = await storage.getString(pendingKey);
    if (raw == null) return null;
    return PendingOrderModification.fromJson(jsonDecode(raw) as Map<String, dynamic>);
  }

  Future<bool> isCommitted(PendingOrderModification request) async =>
      await store.readMutationReceipt(requestId: request.id, fingerprint: request.fingerprint) != null;

  Future<T> _exclusive<T>(Future<T> Function() action) async {
    if (_requestBusy) throw StateError('Another order modification is in progress.');
    _requestBusy = true;
    try { return await action(); } finally { _requestBusy = false; }
  }

  String _newId() {
    final random = Random.secure();
    final nonce = List.generate(16, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
    return 'modify_$nonce';
  }

  Future<int> cancel(Set<String> ids) => _exclusive(() async {
    final request = PendingOrderModification.fromJson({
      'id': _newId(), 'fingerprint': jsonEncode({'kind': 'cancel', 'ids': ids.toList()..sort()}),
    });
    return (await _persistAndSubmit(request)).changedCount;
  });

  Future<OrderMutationReceipt> _persistAndSubmit(PendingOrderModification request) async {
    if (await pendingModification() != null) throw StateError('Resolve the previous order modification first.');
    await storage.setString(pendingKey, jsonEncode(request.toJson()));
    return _submit(request);
  }

  Future<void> retryPendingModification() => _exclusive(() async {
    final request = await pendingModification();
    if (request != null) await _submit(request);
  });

  // Explicitly abandon the intent; a committed order modification is never undone.
  Future<void> dismissPendingModification() => _exclusive(() async {
    await storage.remove(pendingKey);
  });

  Future<OrderMutationReceipt> _submit(PendingOrderModification request) async {
    // Check committed receipts before any catalogue or stale-order validation.
    // Acknowledging an old receipt must not reapply a modification.
    final existing = await store.readMutationReceipt(requestId: request.id, fingerprint: request.fingerprint);
    final OrderMutationReceipt receipt;
    if (existing != null) {
      receipt = await store.mutateWithRequest((_) => throw StateError('Committed receipt is unavailable.'),
          requestId: request.id, fingerprint: request.fingerprint);
    } else if (request.kind == 'cancel') {
      final ids = request.orderIds.toSet();
      receipt = await store.mutateWithRequest((orders) {
        final now = DateTime.now();
        return orders.map((o) {
          if (!ids.contains(o.id) || !OrderStore.isActive(o.status)) return o;
          return o.copyWith(status: 'cancelled', pendingQuantity: 0, updatedAt: now);
        }).toList();
      }, requestId: request.id, fingerprint: request.fingerprint);
    } else {
      receipt = await _applyAmend(request);
    }
    await storage.remove(pendingKey);
    return receipt;
  }

  static bool canAmend(OrderDto order) => OrderStore.isActive(order.status) &&
    order.validity.toUpperCase() != 'IOC' && order.orderType != 'market' &&
    (order.orderType != 'stopLossMarket' || order.status == 'triggerPending');

  Future<void> amend(OrderDto expected, {required int quantity, double? limit, double? trigger}) => _exclusive(() async {
    if (!canAmend(expected) || quantity <= 0 || (limit != null && !limit.isFinite) ||
        (trigger != null && !trigger.isFinite)) throw StateError('Invalid order amendment.');
    final request = PendingOrderModification.fromJson({
      'id': _newId(), 'fingerprint': jsonEncode({'kind': 'amend', 'expected': expected.toJson(),
        'quantity': quantity, 'limit': limit, 'trigger': trigger}),
    });
    await _persistAndSubmit(request);
  });

  Future<OrderMutationReceipt> _applyAmend(PendingOrderModification request) async {
    final expected = request.expected!;
    final quantity = request.quantity!;
    final limit = request.limit, trigger = request.trigger;
    final catalog = await market.getFunds();
    final fund = catalog.where((f) => f.id == expected.fundId).firstOrNull;
    final exchange = TradeExchange.parse(expected.exchange);
    final listing = fund?.listingFor(exchange);
    if (fund == null || listing == null) throw StateError('Instrument is unavailable.');
    return store.mutateWithRequest((orders) async {
      final current = orders.where((o) => o.id == expected.id).firstOrNull;
      if (current == null || jsonEncode(current.toJson()) != jsonEncode(expected.toJson()) || !canAmend(current)) {
        throw StateError('Order changed. Refresh and try again.');
      }
      final now = DateTime.now();
      if (!IntradaySquareOff.entryAllowed(orders, current, now)) {
        throw StateError('Intraday entry is unavailable until the next eligible session and any missed exit is resolved.');
      }
      if (DemoMarketRules.contractUnavailable(fund.instrumentType, fund.expiryDate, now) ||
          DemoMarketRules.expired(current.validity, current.createdAt, now)) {
        throw StateError('Order has expired.');
      }
      final lot = fund.instrumentType.toUpperCase() == 'EQUITY' ? 1 : fund.lotSize;
      if (quantity <= current.filledQuantity || !DemoMarketRules.validQuantity(quantity, lot) || !DemoMarketRules.validQuantity(quantity-current.filledQuantity, lot)) throw StateError('Quantity must exceed completed fills and respect lot size ($lot).');
      final needsLimit = current.orderType == 'limit' || current.orderType == 'stopLoss';
      final needsTrigger = current.status == 'triggerPending';
      bool validPrice(double? p) => DemoMarketRules.validPrice(p, listing.tickSize) &&
          DemoMarketRules.withinCircuit(fund.instrumentType, p!, listing.previousClose, listing.tickSize);
      if (needsLimit && !validPrice(limit)) throw StateError('Enter a valid tick-aligned limit price within the simulated circuit band.');
      if (needsTrigger && !validPrice(trigger)) throw StateError('Enter a valid tick-aligned trigger price within the simulated circuit band.');
      if (needsTrigger) {
        final tick = prices.latestFor(MarketInstrumentKey(fundId: fund.id, exchange: exchange).value);
        final quote = DemoMarketRules.placementQuote(cataloguePrice: listing.ltp,
            livePrice: tick?.ltp, liveTimestamp: tick?.timestamp, now: now);
        if (quote == null || !DemoMarketRules.withinCircuit(fund.instrumentType,
            quote, listing.previousClose, listing.tickSize)) {
          throw StateError('Market quote is stale or invalid. Refresh and retry.');
        }
        if (current.side == 'buy' ? trigger! <= quote : trigger! >= quote) throw StateError('Trigger must be on the correct side of the current price.');
        if (needsLimit && (current.side == 'buy' ? limit! < trigger! : limit! > trigger!)) throw StateError('Limit price must respect trigger price.');
      }
      final next = current.copyWith(quantity: quantity, pendingQuantity: quantity-current.filledQuantity,
        limitPrice: needsLimit ? limit : null, triggerPrice: needsTrigger ? trigger : null,
        updatedAt: DateTime.now());
      if (current.side == 'buy') {
        final funding = const DemoMarginPolicy().assessCashMutation(await funds.read(),
            before: current, after: next);
        if (!funding.funded && funding.deltaPaise <= 0) {
          throw StateError('Insufficient funds for amendment.');
        }
      } else {
        final available = positions.availableSellQuantityFromOrders(orders, fundId: current.fundId, exchange: exchange,
            product: current.productScoped ? current.productType : null) + current.pendingQuantity;
        if (next.pendingQuantity > available) throw StateError('Insufficient sellable quantity.');
      }
      return orders.map((o) => o.id == current.id ? next : o).toList();
    }, requestId: request.id, fingerprint: request.fingerprint);
  }
}

/// The original serialized payload is retained verbatim for stable retries.
final class PendingOrderModification {
  PendingOrderModification._({required this.id, required this.fingerprint, required this.kind,
      required List<String> orderIds, this.expected, this.quantity, this.limit, this.trigger})
      : orderIds = List.unmodifiable(orderIds);
  final String id, fingerprint, kind;
  final List<String> orderIds;
  final OrderDto? expected;
  final int? quantity;
  final double? limit, trigger;

  Map<String, dynamic> toJson() => {'id': id, 'fingerprint': fingerprint};

  factory PendingOrderModification.fromJson(Map<String, dynamic> json) {
    final id = json['id'], fingerprint = json['fingerprint'];
    if (id is! String || !RegExp(r'^modify_[0-9a-f]{32}$').hasMatch(id) ||
        fingerprint is! String || fingerprint.isEmpty) throw const FormatException('Invalid saved order modification.');
    final payload = jsonDecode(fingerprint);
    if (payload is! Map<String, dynamic>) throw const FormatException('Invalid saved modification payload.');
    final kind = payload['kind'];
    if (kind == 'cancel') {
      final ids = payload['ids'];
      if (ids is! List || ids.isEmpty || ids.any((v) => v is! String || v.trim().isEmpty) ||
          ids.toSet().length != ids.length) throw const FormatException('Invalid saved cancellation.');
      final normalized = ids.cast<String>().toList()..sort();
      if (jsonEncode(normalized) != jsonEncode(ids)) throw const FormatException('Noncanonical saved cancellation.');
      return PendingOrderModification._(id: id, fingerprint: fingerprint, kind: 'cancel', orderIds: normalized);
    }
    if (kind == 'amend') {
      final expected = payload['expected'], quantity = payload['quantity'];
      final limit = payload['limit'], trigger = payload['trigger'];
      if (expected is! Map<String, dynamic> || quantity is! int || quantity <= 0 ||
          (limit != null && (limit is! num || !limit.isFinite)) ||
          (trigger != null && (trigger is! num || !trigger.isFinite))) throw const FormatException('Invalid saved amendment.');
      final order = OrderDto.fromJson(expected);
      if (order.id.trim().isEmpty) throw const FormatException('Invalid saved order identity.');
      return PendingOrderModification._(id: id, fingerprint: fingerprint, kind: 'amend', orderIds: [order.id],
          expected: order, quantity: quantity, limit: (limit as num?)?.toDouble(), trigger: (trigger as num?)?.toDouble());
    }
    throw const FormatException('Unknown saved order modification.');
  }
}
