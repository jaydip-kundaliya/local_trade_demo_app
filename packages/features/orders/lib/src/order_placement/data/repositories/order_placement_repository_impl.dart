import 'dart:math' as math;
import 'dart:convert';

import 'package:core_data/core_data.dart';
import 'package:injectable/injectable.dart';
import 'package:uuid/uuid.dart';

import '../../domain/entities/order_draft.dart';
import '../../domain/entities/order_instrument.dart';
import '../../domain/entities/placed_order.dart';
import '../../domain/enums/order_enums.dart';
import '../../domain/exceptions/order_placement_exception.dart';
import '../../domain/repositories/order_placement_repository.dart';
import '../mappers/order_instrument_mapper.dart';
import '../mappers/placed_order_mapper.dart';

@LazySingleton(as: OrderPlacementRepository)
final class OrderPlacementRepositoryImpl implements OrderPlacementRepository {
  OrderPlacementRepositoryImpl(
    this._tradingLocalApi,
    this._orderStore,
    this._positions,
    this._accountFundsLocalApi,
    this._prices,
  );

  final TradingLocalApi _tradingLocalApi;
  final OrderStore _orderStore;
  final PositionService _positions;
  final AccountFundsLocalApi _accountFundsLocalApi;
  final LivePriceStreamManager _prices;
  static const _uuid = Uuid();

  @override
  Future<OrderInstrument> getInstrument(String fundId) async {
    final funds = await _tradingLocalApi.getFunds();
    for (final fund in funds) {
      if (fund.id == fundId) return OrderInstrumentMapper.toDomain(fund);
    }
    throw OrderInstrumentNotFoundException(fundId);
  }

  @override
  Stream<void> get positionChanges =>
      _positions.positionChanges.map<void>((_) {});

  @override
  Future<int> getAvailableSellQuantity({
    required String fundId,
    required TradeExchange exchange,
    String? product,
  }) => _positions.getAvailableSellQuantity(fundId: fundId, exchange: exchange, product: product);

  @override
  Future<double> getAvailableFunds() async =>
      (await _accountFundsLocalApi.read()).availableBalance;

  @override
  Future<double> addFunds(double amount) async {
    final preferredBank = (await _accountFundsLocalApi.read()).primaryBankId;
    final bank = _accountFundsLocalApi.linkedBanks.firstWhere(
      (item) => preferredBank == null ? item.isPrimary : item.id == preferredBank,
      orElse: () => _accountFundsLocalApi.linkedBanks.first,
    );
    var remainingPaise = (amount * 100).round();
    final credits = <Future<AccountFundsStorageDto>>[];
    while (remainingPaise > 0) {
      final partPaise = math.min(remainingPaise, 1000000);
      remainingPaise -= partPaise;
      credits.add(
        _accountFundsLocalApi.addFunds(
          depositId: 'deposit_${_uuid.v4()}',
          amount: partPaise / 100,
          bankId: bank.id,
        ),
      );
    }
    final updated = await Future.wait(credits);
    if (updated.isEmpty) {
      return getAvailableFunds();
    }
    return updated.last.availableBalance;
  }

  bool _placing = false;

  @override
  Future<PlacedOrder> placeOrder(OrderDraft draft) async {
    if (_placing) throw StateError('Order placement already in progress.');
    _placing = true;
    try {
      final requestId = draft.clientRequestId ?? _uuid.v4();
      if (requestId.trim().isEmpty || requestId != requestId.trim() || requestId.length > 256) {
        throw const OrderPlacementException('Invalid client request ID.');
      }
      if ((draft.orderType.requiresLimitPrice && draft.limitPrice?.isFinite == false) ||
          (draft.orderType.requiresTriggerPrice && draft.triggerPrice?.isFinite == false)) {
        throw const OrderPlacementException('Invalid order price.');
      }
      final orderId = 'order_$requestId';
      final fingerprint = jsonEncode([draft.instrument.id, draft.exchange.name, draft.side.name, draft.quantity, draft.orderType.name, draft.product.name, draft.validity.name, draft.orderType.requiresLimitPrice ? draft.limitPrice : null, draft.orderType.requiresTriggerPrice ? draft.triggerPrice : null]);
      PlacedOrder receipt(OrderDto order, OrderDraft input) {
        if (order.requestFingerprint != fingerprint) throw const OrderPlacementException('Request ID already belongs to a different order.');
        return PlacedOrder(id: order.id, draft: input, status: PlacedOrderStatus.values.byName(order.status == 'pending' ? 'open' : order.status), filledQuantity: order.filledQuantity, pendingQuantity: order.pendingQuantity, averagePrice: order.averagePrice, orderValue: order.orderValue ?? 0, createdAt: order.createdAt);
      }
      final existing = (await _orderStore.getOrders()).where((o) => o.id == orderId).firstOrNull;
      if (existing != null) return receipt(existing, draft);
      if (!DemoMarketRules.validQuantity(draft.quantity, draft.instrument.quantityStep) ||
          !draft.instrument.ltp.isFinite || draft.instrument.ltp <= 0) {
        throw ArgumentError('Invalid order quantity or market price.');
      }
      final catalog = await _tradingLocalApi.getFunds();
      final fund = catalog.where((item) => item.id == draft.instrument.id).firstOrNull;
      final listing = fund?.listingFor(draft.exchange);
      if (fund == null || listing == null) throw const OrderPlacementException('Instrument or exchange is unavailable.');
      final canonical = OrderInstrumentMapper.toDomain(fund);
      if (!canonical.allowedProducts.contains(draft.product) || !canonical.allowedOrderTypes.contains(draft.orderType) || !DemoMarketRules.validQuantity(draft.quantity, canonical.isDerivative ? fund.lotSize : 1)) {
        throw const OrderPlacementException('Invalid product, order type or lot size.');
      }
      if (draft.orderType.requiresLimitPrice && !DemoMarketRules.validPrice(draft.limitPrice, listing.tickSize)) throw const OrderPlacementException('Invalid limit price.');
      if (draft.orderType.requiresTriggerPrice && !DemoMarketRules.validPrice(draft.triggerPrice, listing.tickSize)) throw const OrderPlacementException('Invalid trigger price.');
      bool withinCircuit(double price) => DemoMarketRules.withinCircuit(
        fund.instrumentType, price, listing.previousClose, listing.tickSize);
      if ((draft.orderType.requiresLimitPrice && !withinCircuit(draft.limitPrice!)) ||
          (draft.orderType.requiresTriggerPrice && !withinCircuit(draft.triggerPrice!))) {
        throw const OrderPlacementException('Price is outside the simulated equity circuit band.');
      }
      if (draft.orderType == TradeOrderType.stopLoss && (draft.side == OrderSide.buy ? draft.limitPrice! < draft.triggerPrice! : draft.limitPrice! > draft.triggerPrice!)) throw const OrderPlacementException('Limit price must respect trigger price.');
      if (draft.validity == OrderValidity.ioc && draft.orderType.requiresTriggerPrice) throw const OrderPlacementException('IOC supports Market and Limit orders only.');
      final now = DateTime.now();
      if (DemoMarketRules.contractUnavailable(fund.instrumentType, fund.expiryDate, now)) throw const OrderPlacementException('This demo contract is expired or has no valid expiry. Select a current contract.');
      if (!DemoMarketRules.canSubmit(draft.validity.name, now) && draft.validity != OrderValidity.amo) {
        throw const OrderPlacementException('Demo market is closed. Select AMO or GTT.');
      }
      if (draft.validity == OrderValidity.amo && !DemoMarketRules.canSubmit(draft.validity.name, now)) {
        throw const OrderPlacementException('AMO is available after market hours.');
      }
      if (draft.validity == OrderValidity.gtt && !draft.orderType.requiresTriggerPrice) {
        throw ArgumentError('GTT requires SL or SL-M trigger price.');
      }
      final tick = _prices.latestFor(MarketInstrumentKey(fundId: fund.id, exchange: draft.exchange).value);
      if (tick != null && tick.sequence < 0 && DemoMarketRules.isOpen(now)) {
        throw const OrderPlacementException('Waiting for a fresh simulated quote. Refresh and retry.');
      }
      final quote = DemoMarketRules.placementQuote(cataloguePrice: listing.ltp,
        livePrice: tick?.ltp, liveTimestamp: tick?.timestamp, now: now);
      if (quote == null) {
        throw const OrderPlacementException('Live quote is stale or invalid. Refresh and retry.');
      }
      if (!withinCircuit(quote)) throw const OrderPlacementException('Quote is outside the simulated equity circuit band.');
      if (draft.orderType.requiresTriggerPrice && (draft.side == OrderSide.buy ? draft.triggerPrice! <= quote : draft.triggerPrice! >= quote)) throw const OrderPlacementException('Trigger must be on the correct side of the current price.');
      final selected = canonical.forExchange(draft.exchange);
      final effective = OrderDraft(clientRequestId: requestId, instrument: tick != null ? selected.withLivePrice(tick) : selected, side: draft.side, exchange: draft.exchange, quantity: draft.quantity, orderType: draft.orderType, product: draft.product, validity: draft.validity, limitPrice: draft.orderType.requiresLimitPrice ? draft.limitPrice : null, triggerPrice: draft.orderType.requiresTriggerPrice ? draft.triggerPrice : null);
      final placed = PlacedOrderMapper.create(
        id: orderId, draft: effective, createdAt: now,
      );
      var dto = PlacedOrderMapper.toDto(placed, requestFingerprint: fingerprint);
      await _orderStore.mutate((orders) async {
        final prior = orders.where((o) => o.id == orderId).firstOrNull;
        if (prior != null) { receipt(prior, draft); dto = prior; return orders; }
        dto = dto.copyWith(productScoped: PositionInventory.scopeForNewOrder(
            orders, dto.fundId, TradeExchange.parse(dto.exchange)));
      final executionTime = DateTime.now();
      if (!IntradaySquareOff.entryAllowed(orders, dto, executionTime)) {
        throw const OrderPlacementException('Intraday entry is unavailable outside the regular pre-cutoff session or while a missed exit is pending.');
      }
      if (!DemoMarketRules.canSubmit(draft.validity.name, executionTime)) {
        throw const OrderPlacementException('Market session changed. Review and retry.');
      }
      if (DemoMarketRules.placementQuote(cataloguePrice: listing.ltp, livePrice: tick?.ltp, liveTimestamp: tick?.timestamp, now: executionTime) == null) {
        throw const OrderPlacementException('Quote expired while submitting. Review and retry.');
      }
      if (DemoMarketRules.isOpen(executionTime) && (draft.validity != OrderValidity.amo || DemoMarketRules.forcedOpen) &&
          (draft.orderType == TradeOrderType.market || draft.validity == OrderValidity.ioc)) {
        final triggerReached = dto.triggerPrice == null ||
          (dto.side == 'buy' ? quote >= dto.triggerPrice! : quote <= dto.triggerPrice!);
        final limitReached = dto.limitPrice == null ||
          (dto.side == 'buy' ? quote <= dto.limitPrice! : quote >= dto.limitPrice!);
        if (triggerReached && limitReached) {
          final market = draft.orderType.usesEstimatedMarketPrice;
          final unbounded = market ? DemoMarketRules.marketPrice(quote, listing.tickSize, dto.side) : DemoMarketRules.limitExecutionPrice(quote, listing.tickSize, dto.side);
          final price = DemoMarketRules.boundExecutionPrice(fund.instrumentType,
              unbounded, listing.previousClose, listing.tickSize);
          if (!DemoMarketRules.validPrice(price, listing.tickSize)) {
            throw const OrderPlacementException('Invalid simulated execution tick.');
          }
          if (market && !DemoMarketRules.withinMarketProtection(quote, price)) {
            throw const OrderPlacementException('Simulated execution exceeds 3% price protection.');
          }
          final capacity = DemoMarketRules.capacity(lotSize: canonical.lotSize, derivative: canonical.isDerivative);
          final liquidityKey = DemoMarketRules.liquidityKey(
            MarketInstrumentKey(fundId: fund.id, exchange: draft.exchange).value,
            tick?.timestamp ?? executionTime);
          final size = DemoMarketRules.executableQuantity(orders, liquidityKey,
            pending: dto.quantity, capacity: capacity, step: canonical.quantityStep);
          if (size > 0 && (!market && (dto.side == 'buy' ? price > dto.limitPrice! : price < dto.limitPrice!))) {
            if (draft.validity == OrderValidity.ioc) dto = dto.copyWith(status: 'cancelled', pendingQuantity: 0);
          } else if (size > 0) {
            dto = dto.fillAt(size: size, price: price, time: executionTime, cancelRemainder: draft.validity == OrderValidity.ioc, liquidityKey: liquidityKey);
          } else if (draft.validity == OrderValidity.ioc) {
            dto = dto.copyWith(status: 'cancelled', pendingQuantity: 0);
          }
        } else if (draft.validity == OrderValidity.ioc) {
          dto = dto.copyWith(status: 'cancelled', pendingQuantity: 0);
        }
      }
        if (DemoMarketRules.contractUnavailable(fund.instrumentType, fund.expiryDate, DateTime.now())) throw const OrderPlacementException('Contract expired or unavailable before submission.');
        if (dto.validity != 'GTT' && dto.validity != 'AMO' && !DemoMarketRules.eligible(dto.validity, dto.createdAt, DateTime.now())) throw const OrderPlacementException('Demo market session ended.');
        if (draft.side == OrderSide.buy) {
          final funds = await _accountFundsLocalApi.read();
          final funding = const DemoMarginPolicy().assessCashMutation(funds, after: dto);
          if (!funding.funded) {
            throw const AccountFundsException('Insufficient available funds.');
          }
        }
        if (draft.side == OrderSide.sell && (dto.filledQuantity > 0 || dto.pendingQuantity > 0)) {
          final available = _positions.availableSellQuantityFromOrders(
            orders, fundId: draft.instrument.id, exchange: draft.exchange,
            product: dto.productScoped ? dto.productType : null,
          );
          if (dto.filledQuantity + dto.pendingQuantity > available) {
            throw InsufficientPositionException(availableQuantity: available, requestedQuantity: dto.filledQuantity + dto.pendingQuantity);
          }
        }
        return <OrderDto>[...orders, dto];
      });
      return receipt(dto, effective);
    } finally { _placing = false; }
  }
}
