import 'dart:math' as math;

import 'package:core_data/core_data.dart' hide TradeExchange;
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
  );

  final TradingLocalApi _tradingLocalApi;
  final OrderStore _orderStore;
  final PositionService _positions;
  final AccountFundsLocalApi _accountFundsLocalApi;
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
  }) => _positions.getAvailableSellQuantity(fundId: fundId, exchange: exchange);

  @override
  Future<double> getAvailableFunds() async =>
      (await _accountFundsLocalApi.read()).availableBalance;

  @override
  Future<double> addFunds(double amount) async {
    final bank = _accountFundsLocalApi.linkedBanks.firstWhere(
      (item) => item.isPrimary,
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
      if (draft.quantity <= 0 || draft.quantity % draft.instrument.quantityStep != 0 ||
          !draft.instrument.ltp.isFinite || draft.instrument.ltp <= 0) {
        throw ArgumentError('Invalid order quantity or market price.');
      }
      final now = DateTime.now();
      if (!DemoMarketRules.isOpen(now) && draft.validity != OrderValidity.amo && draft.validity != OrderValidity.gtt) {
        throw const OrderPlacementException('Demo market is closed. Select AMO or GTT.');
      }
      if (draft.validity == OrderValidity.amo && DemoMarketRules.isOpen(now) && !DemoMarketRules.alwaysOpen) {
        throw const OrderPlacementException('AMO is available after market hours.');
      }
      if (draft.validity == OrderValidity.gtt && !draft.orderType.requiresTriggerPrice) {
        throw ArgumentError('GTT requires SL or SL-M trigger price.');
      }
      final placed = PlacedOrderMapper.create(
        id: 'order_${_uuid.v4()}', draft: draft, createdAt: now,
      );
      var dto = PlacedOrderMapper.toDto(placed);
      if (DemoMarketRules.isOpen(now) && (draft.validity != OrderValidity.amo || DemoMarketRules.alwaysOpen) &&
          (draft.orderType == TradeOrderType.market || draft.validity == OrderValidity.ioc)) {
        final quote = draft.instrument.ltp;
        final triggerReached = dto.triggerPrice == null ||
          (dto.side == 'buy' ? quote >= dto.triggerPrice! : quote <= dto.triggerPrice!);
        final limitReached = dto.limitPrice == null ||
          (dto.side == 'buy' ? quote <= dto.limitPrice! : quote >= dto.limitPrice!);
        if (triggerReached && limitReached) {
          final market = draft.orderType.usesEstimatedMarketPrice;
          final price = market ? DemoMarketRules.marketPrice(quote, draft.instrument.tickSize, dto.side) : quote;
          if (market && (price - quote).abs() / quote > 0.03) {
            throw const OrderPlacementException('Simulated execution exceeds 3% price protection.');
          }
          final size = math.min(dto.quantity, DemoMarketRules.capacity(lotSize: draft.instrument.lotSize,
            derivative: draft.instrument.isDerivative));
          dto = dto.fillAt(size: size, price: price, time: now, cancelRemainder: draft.validity == OrderValidity.ioc);
        } else if (draft.validity == OrderValidity.ioc) {
          dto = dto.copyWith(status: 'cancelled', pendingQuantity: 0);
        }
      }
      await _orderStore.mutate((orders) async {
        if (draft.side == OrderSide.buy) {
          final funds = await _accountFundsLocalApi.read();
          final ledger = OrderCashLedger([dto]);
          if (ledger.reservedPaise - ledger.settledPaise > OrderCashLedger.paise(funds.availableBalance)) {
            throw const AccountFundsException('Insufficient available funds.');
          }
        }
        if (draft.side == OrderSide.sell && (dto.filledQuantity > 0 || dto.pendingQuantity > 0)) {
          final available = _positions.availableSellQuantityFromOrders(
            orders, fundId: draft.instrument.id, exchange: draft.exchange,
          );
          if (dto.filledQuantity + dto.pendingQuantity > available) {
            throw InsufficientPositionException(availableQuantity: available, requestedQuantity: dto.filledQuantity + dto.pendingQuantity);
          }
        }
        return <OrderDto>[...orders, dto];
      });
      return PlacedOrder(id: dto.id, draft: draft,
        status: PlacedOrderStatus.values.byName(dto.status),
        filledQuantity: dto.filledQuantity, pendingQuantity: dto.pendingQuantity,
        averagePrice: dto.averagePrice, orderValue: dto.orderValue ?? 0,
        createdAt: dto.createdAt);
    } finally { _placing = false; }
  }
}
