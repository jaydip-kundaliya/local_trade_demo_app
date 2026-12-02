import 'dart:async';
import 'dart:math' as math;

import 'package:core_data/core_data.dart';
import 'package:core_ui/core_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:injectable/injectable.dart';
import 'package:navigation_contract/navigation_contract.dart';

import '../../domain/enums/order_enums.dart';
import '../../domain/exceptions/order_placement_exception.dart';
import '../../domain/entities/order_draft.dart';
import '../../domain/entities/order_instrument.dart';
import '../../domain/repositories/order_placement_repository.dart';
import 'order_placement_event.dart';
import 'order_placement_state.dart';

@injectable
class OrderPlacementBloc
    extends Bloc<OrderPlacementEvent, OrderPlacementState> {
  OrderPlacementBloc(this._repository, [this._livePrices, this._preferences])
    : super(const OrderPlacementState()) {
    on<OrderPlacementStarted>(_start);
    on<OrderSideChanged>(
      (event, emit) => _edit(emit, state.copyWith(side: event.side)),
    );
    on<OrderExchangeChanged>(_exchangeChanged);
    on<OrderQuantityIncremented>(
      (_, emit) => _changeQuantity(
        emit,
        state.quantity + (state.instrument?.quantityStep ?? 1),
      ),
    );
    on<OrderQuantityDecremented>(
      (_, emit) => _changeQuantity(
        emit,
        math.max(
          state.instrument?.quantityStep ?? 1,
          state.quantity - (state.instrument?.quantityStep ?? 1),
        ),
      ),
    );
    on<OrderQuantityChanged>(
      (event, emit) => _changeQuantity(emit, int.tryParse(event.value) ?? 0),
    );
    on<OrderTypeChanged>(
      (event, emit) => _edit(emit, state.copyWith(orderType: event.orderType)),
    );
    on<OrderLimitPriceChanged>((event, emit) {
      final value = double.tryParse(event.value);
      _edit(
        emit,
        state.copyWith(limitPrice: value, clearLimitPrice: value == null),
      );
    });
    on<OrderTriggerPriceChanged>((event, emit) {
      final value = double.tryParse(event.value);
      _edit(
        emit,
        state.copyWith(triggerPrice: value, clearTriggerPrice: value == null),
      );
    });
    on<OrderProductChanged>(_productChanged);
    on<OrderValidityChanged>(
      (event, emit) => _edit(emit, state.copyWith(validity: event.validity)),
    );
    on<OrderReviewPreferenceChanged>((event, emit) => _edit(emit, state.copyWith(reviewBeforeSubmit: event.enabled)));
    on<OrderReviewRequested>(_review);
    on<OrderReviewCancelled>(
      (_, emit) => emit(
        state.copyWith(status: OrderPlacementStatus.ready, clearError: true),
      ),
    );
    on<OrderPlacementConfirmed>(_confirm);
    on<OrderPlacementRetryRequested>(_confirm);
    on<OrderFundsAddedAndRetryRequested>(_addFundsAndRetry);
    on<OrderSellAvailableRequested>(_sellAvailable);
    on<OrderLivePricesReceived>(_onLivePrices);
    on<OrderPositionAvailabilityChanged>(_refreshAvailability);
  }

  final AppPreferencesRepository? _preferences;
  AppPreferences _settings = const AppPreferences();
  final OrderPlacementRepository _repository;
  final LivePriceStreamManager? _livePrices;
  LivePriceLease? _lease;
  StreamSubscription<LivePriceBatch>? _liveSubscription;
  StreamSubscription<void>? _positionSubscription;

  @override
  Future<void> close() async {
    await _liveSubscription?.cancel();
    await _positionSubscription?.cancel();
    await _lease?.dispose();
    return super.close();
  }

  Future<void> _start(
    OrderPlacementStarted event,
    Emitter<OrderPlacementState> emit,
  ) async {
    emit(
      OrderPlacementState(
        status: OrderPlacementStatus.loading,
        side: event.side == TradeSide.sell ? OrderSide.sell : OrderSide.buy,
      ),
    );
    try {
      _settings = await _preferences?.getPreferences() ?? const AppPreferences();
      final loaded = await _repository.getInstrument(event.fundId);
      final exchange = loaded.availableExchanges.contains(event.exchange)
          ? event.exchange
          : loaded.defaultExchange;
      var instrument = loaded.forExchange(exchange);
      final cached = _livePrices?.latestFor(instrument.marketKey);
      if (cached != null) instrument = instrument.withLivePrice(cached);
      _watch(instrument);
      _positionSubscription ??= _repository.positionChanges.listen(
        (_) => add(const OrderPositionAvailabilityChanged()),
      );
      final available = await _repository.getAvailableSellQuantity(
        fundId: instrument.id,
        exchange: exchange,
      );
      emit(
        OrderPlacementState(
          status: OrderPlacementStatus.ready,
          instrument: instrument,
          side: event.side == TradeSide.sell || (event.side == null && _settings.defaultOrderSide == DefaultOrderSide.sell) ? OrderSide.sell : OrderSide.buy,
          exchange: exchange,
          quantity: instrument.quantityStep,
          product: _settings.defaultProductType == DefaultProductType.intraday && instrument.allowedProducts.contains(TradeProduct.intraday) ? TradeProduct.intraday : instrument.allowedProducts.first,
          orderType: _settings.defaultOrderType == DefaultOrderType.limit ? TradeOrderType.limit : TradeOrderType.market,
          availableFunds: await _repository.getAvailableFunds(),
          limitPrice: instrument.ltp,
          triggerPrice: instrument.ltp,
          availableSellQuantity: available,
        ),
      );
    } on Object {
      emit(
        OrderPlacementState(
          status: OrderPlacementStatus.error,
          errorMessage: 'Unable to load instrument.',
        ),
      );
    }
  }

  void _exchangeChanged(
    OrderExchangeChanged event,
    Emitter<OrderPlacementState> emit,
  ) {
    if (state.instrument?.availableExchanges.contains(event.exchange) ??
        false) {
      var instrument = state.instrument!.forExchange(event.exchange);
      final cached = _livePrices?.latestFor(instrument.marketKey);
      if (cached != null) instrument = instrument.withLivePrice(cached);
      _edit(
        emit,
        state.copyWith(
          exchange: event.exchange,
          instrument: instrument,
          clearLiveTick: true,
        ),
      );
      _watch(instrument);
      add(const OrderPositionAvailabilityChanged());
    }
  }

  void _productChanged(
    OrderProductChanged event,
    Emitter<OrderPlacementState> emit,
  ) {
    if (state.instrument?.allowedProducts.contains(event.product) ?? false) {
      _edit(emit, state.copyWith(product: event.product));
    }
  }

  void _changeQuantity(Emitter<OrderPlacementState> emit, int quantity) {
    _edit(emit, state.copyWith(quantity: quantity));
  }

  void _edit(Emitter<OrderPlacementState> emit, OrderPlacementState next) {
    if (state.isPlacingOrder || state.isAddingFunds) return;
    emit(
      next.copyWith(
        status: OrderPlacementStatus.ready,
        clearFieldErrors: true,
        clearError: true,
      ),
    );
  }

  void _review(OrderReviewRequested event, Emitter<OrderPlacementState> emit) {
    if (state.status != OrderPlacementStatus.ready) return;
    final errors = _validate(state);
    if (errors.isNotEmpty) {
      emit(
        state.copyWith(status: OrderPlacementStatus.ready, fieldErrors: errors),
      );
      return;
    }
    emit(state.copyWith(status: OrderPlacementStatus.review, clearError: true));
    if (!state.reviewBeforeSubmit) add(const OrderPlacementConfirmed());
  }

  Future<void> _confirm(
    OrderPlacementEvent event,
    Emitter<OrderPlacementState> emit,
  ) async {
    if (state.isPlacingOrder || state.isAddingFunds ||
        (state.status != OrderPlacementStatus.review &&
            state.status != OrderPlacementStatus.error &&
            state.status != OrderPlacementStatus.failed)) {
      return;
    }
    var draft = state.draft;
    final errors = _validate(state);
    if (draft == null || errors.isNotEmpty) {
      emit(
        state.copyWith(status: OrderPlacementStatus.ready, fieldErrors: errors),
      );
      return;
    }
    final latest = _livePrices?.latestFor(draft.instrument.marketKey);
    if (latest != null) {
      draft = OrderDraft(
        instrument: draft.instrument.withLivePrice(latest),
        side: draft.side,
        exchange: draft.exchange,
        quantity: draft.quantity,
        orderType: draft.orderType,
        product: draft.product,
        validity: draft.validity,
        limitPrice: draft.limitPrice,
        triggerPrice: draft.triggerPrice,
      );
    }
    emit(
      state.copyWith(status: OrderPlacementStatus.placing, clearError: true),
    );
    try {
      if (draft.side == OrderSide.buy) {
        final availableFunds = await _repository.getAvailableFunds();
        final requiredFunds = _bufferedBuyFunds(draft);
        if (draft.validity != OrderValidity.ioc && requiredFunds > availableFunds) {
          emit(
            state.copyWith(
              status: OrderPlacementStatus.failed,
              instrument: draft.instrument,
              availableFunds: availableFunds,
              requiredFunds: requiredFunds,
              errorMessage: 'Insufficient funds to place this buy order.',
            ),
          );
          return;
        }
      } else {
        final available = await _repository.getAvailableSellQuantity(
          fundId: draft.instrument.id,
          exchange: draft.exchange,
        );
        if (draft.validity != OrderValidity.ioc && draft.quantity > available) {
          emit(
            state.copyWith(
              status: OrderPlacementStatus.failed,
              availableSellQuantity: available,
              errorMessage: available <= 0
                  ? 'No holdings available to sell.'
                  : 'Only $available quantity available to sell.',
            ),
          );
          return;
        }
      }
      final placed = await _repository.placeOrder(draft);
      emit(
        state.copyWith(
          status: OrderPlacementStatus.success,
          placedOrder: placed,
        ),
      );
    } on OrderPlacementException catch (error) {
      emit(state.copyWith(status: OrderPlacementStatus.ready, fieldErrors: {'form': error.message}));
    } on AccountFundsException catch (error) {
      final available = await _repository.getAvailableFunds();
      emit(state.copyWith(status: OrderPlacementStatus.failed, errorMessage: error.message,
        availableFunds: available, requiredFunds: _bufferedBuyFunds(draft)));
    } on InsufficientPositionException catch (error) {
      emit(
        state.copyWith(
          status: OrderPlacementStatus.failed,
          errorMessage: error.message,
        ),
      );
      add(const OrderPositionAvailabilityChanged());
    } on Object {
      emit(
        state.copyWith(
          status: OrderPlacementStatus.failed,
          errorMessage: 'Unable to place order.',
        ),
      );
    }
  }

  Future<void> _addFundsAndRetry(
    OrderFundsAddedAndRetryRequested event,
    Emitter<OrderPlacementState> emit,
  ) async {
    if (state.status != OrderPlacementStatus.failed ||
        state.side != OrderSide.buy ||
        state.isAddingFunds) {
      return;
    }
    if (!event.amount.isFinite || event.amount <= 0) {
      emit(state.copyWith(addFundsError: 'Enter an amount greater than ₹0.'));
      return;
    }
    emit(state.copyWith(isAddingFunds: true, clearAddFundsError: true));
    try {
      var instrument = state.instrument!;
      final latest = _livePrices?.latestFor(instrument.marketKey);
      if (latest != null) instrument = instrument.withLivePrice(latest);
      final availableBeforeAdd = await _repository.getAvailableFunds();
      final requiredFunds = _bufferedBuyFunds(state.copyWith(instrument: instrument).draft!);
      final amountToAdd = event.amount;
      final available = amountToAdd == 0
          ? availableBeforeAdd
          : await _repository.addFunds(amountToAdd);
      emit(
        state.copyWith(
          status: OrderPlacementStatus.review,
          instrument: instrument,
          availableFunds: available,
          requiredFunds: requiredFunds,
          isAddingFunds: false,
          clearError: true,
          clearAddFundsError: true,
        ),
      );
      add(const OrderPlacementConfirmed());
    } on Object {
      emit(
        state.copyWith(
          isAddingFunds: false,
          addFundsError: 'Unable to add funds. Try again.',
        ),
      );
    }
  }

  void _sellAvailable(
    OrderSellAvailableRequested event,
    Emitter<OrderPlacementState> emit,
  ) {
    final available = state.availableSellQuantity;
    if (state.status != OrderPlacementStatus.failed ||
        state.side != OrderSide.sell ||
        available <= 0 ||
        available >= state.quantity) {
      return;
    }
    emit(
      state.copyWith(
        status: OrderPlacementStatus.review,
        quantity: available,
        clearError: true,
      ),
    );
    add(const OrderPlacementConfirmed());
  }

  Map<String, String> _validate(OrderPlacementState value) {
    final errors = <String, String>{};
    final instrument = value.instrument;
    if (instrument == null) {
      return {'form': 'Instrument is unavailable.'};
    }
    if (!(switch (instrument.instrumentType) { OrderInstrumentType.equity => _settings.equityEnabled, OrderInstrumentType.future => _settings.futuresEnabled, OrderInstrumentType.option => _settings.optionsEnabled })) {
      errors['form'] = 'This trading segment is disabled in Profile.';
    }
    if (value.exchange == null ||
        !instrument.availableExchanges.contains(value.exchange)) {
      errors['exchange'] = 'Select a valid exchange.';
    }
    if (value.quantity <= 0) {
      errors['quantity'] = 'Quantity must be greater than 0.';
    } else if (instrument.isDerivative &&
        value.quantity % instrument.lotSize != 0) {
      errors['quantity'] =
          'Quantity must be in multiples of ${instrument.lotSize}.';
    }
    if (!instrument.allowedProducts.contains(value.product)) {
      errors['product'] = 'Select a valid product.';
    }
    if (!instrument.allowedOrderTypes.contains(value.orderType)) {
      errors['orderType'] = 'Select a valid order type.';
    }
    if (value.showsLimitPrice) {
      _validatePrice(
        'limitPrice',
        'Limit price',
        value.limitPrice,
        instrument.tickSize,
        errors,
      );
    }
    if (value.showsTriggerPrice) {
      _validatePrice(
        'triggerPrice',
        'Trigger price',
        value.triggerPrice,
        instrument.tickSize,
        errors,
      );
    }
    if (value.validity == OrderValidity.gtt && !value.showsTriggerPrice) {
      errors['form'] = 'GTT requires SL or SL-M.';
    }
    if (errors.isEmpty && value.showsTriggerPrice) {
      final trigger = value.triggerPrice!;
      if (value.side == OrderSide.buy && trigger < instrument.ltp) {
        errors['triggerPrice'] = 'Buy trigger must be at or above LTP.';
      }
      if (value.side == OrderSide.sell && trigger > instrument.ltp) {
        errors['triggerPrice'] = 'Sell trigger must be at or below LTP.';
      }
      if (value.orderType == TradeOrderType.stopLoss) {
        final limit = value.limitPrice!;
        if (value.side == OrderSide.buy && limit < trigger) {
          errors['limitPrice'] = 'Buy limit must be at or above trigger.';
        }
        if (value.side == OrderSide.sell && limit > trigger) {
          errors['limitPrice'] = 'Sell limit must be at or below trigger.';
        }
      }
    }
    return errors;
  }

  Future<void> _refreshAvailability(
    OrderPositionAvailabilityChanged event,
    Emitter<OrderPlacementState> emit,
  ) async {
    final instrument = state.instrument;
    final exchange = state.exchange;
    if (instrument == null || exchange == null) return;
    final available = await _repository.getAvailableSellQuantity(
      fundId: instrument.id,
      exchange: exchange,
    );
    if (state.instrument?.id != instrument.id || state.exchange != exchange) return;
    emit(state.copyWith(availableSellQuantity: available, availableFunds: await _repository.getAvailableFunds()));
  }

  void _validatePrice(
    String key,
    String label,
    double? value,
    double tick,
    Map<String, String> errors,
  ) {
    if (value == null || !value.isFinite || value <= 0) {
      errors[key] = '$label must be greater than 0.';
      return;
    }
    if (tick > 0) {
      final units = value / tick;
      if ((units - units.round()).abs() > 0.000001) {
        errors[key] =
            '$label must follow the ${FinancialFormatter.decimals(tick)} tick size.';
      }
    }
  }

  void _watch(OrderInstrument instrument) {
    final manager = _livePrices;
    if (manager == null) return;
    final seed = LiveInstrumentSeed.fromPrices(
      marketKey: instrument.marketKey,
      fundId: instrument.id,
      exchange: instrument.exchange,
      assetType: switch (instrument.instrumentType) {
        OrderInstrumentType.equity => LiveMarketAssetType.equity,
        OrderInstrumentType.future => LiveMarketAssetType.future,
        OrderInstrumentType.option => LiveMarketAssetType.option,
      },
      symbol: instrument.symbol,
      ltp: instrument.ltp,
      previousClose: instrument.previousClose,
      tickSize: instrument.tickSize,
    );
    final lease = _lease;
    if (lease == null) {
      final acquired = manager.acquire(instruments: [seed]);
      _lease = acquired;
      _liveSubscription = acquired.stream.listen(
        (batch) => add(OrderLivePricesReceived(batch)),
      );
    } else {
      unawaited(lease.update([seed]));
    }
  }

  void _onLivePrices(
    OrderLivePricesReceived event,
    Emitter<OrderPlacementState> emit,
  ) {
    final instrument = state.instrument;
    if (instrument == null) return;
    for (final tick in event.batch.updates) {
      if (tick.instrumentId == instrument.marketKey) {
        final updated = instrument.withLivePrice(tick);
        emit(
          state.copyWith(
            instrument: updated,
            liveTick: tick,
            requiredFunds:
                state.status == OrderPlacementStatus.failed &&
                    state.side == OrderSide.buy
                ? _bufferedBuyFunds(state.copyWith(instrument: updated).draft!)
                : null,
          ),
        );
        return;
      }
    }
  }

  double _bufferedBuyFunds(OrderDraft draft) =>
      draft.quantity * (draft.orderType.requiresLimitPrice ? (draft.limitPrice ?? draft.instrument.ltp) : (draft.triggerPrice ?? draft.instrument.ltp) + draft.instrument.tickSize);
}
