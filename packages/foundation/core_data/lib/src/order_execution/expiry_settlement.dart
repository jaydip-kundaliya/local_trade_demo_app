import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../orderbook/models/order_dto.dart';
import '../positions/models/position_inventory.dart';
import '../trading/models/fund_dto.dart';
import 'demo_expiry_history.dart';
import 'demo_expiry_policy.dart';
import 'demo_market_rules.dart';

/// Full-cash long settlement only. All mutations are committed by OrderStore.
abstract final class ExpirySettlement {
  static Future<List<OrderDto>> plan(List<OrderDto> orders,
      Map<String, FundDto> funds, DateTime now, {AssetBundle? bundle,
      void Function(Object error)? onReferenceError}) async {
    final inventory = PositionInventory.replay(orders);
    final next = orders.toList();
    final keys = inventory.positions.keys.toList()
      ..sort((a, b) => a.encoded.compareTo(b.encoded));
    for (final key in keys) {
      final contract = funds[key.fundId];
      final expiry = contract?.expiryDate;
      if (!key.productScoped || contract == null || expiry == null ||
          !DemoMarketRules.contractExpired(expiry, now)) continue;
      final quantity = inventory.positions[key]!.quantity;
      if (quantity <= 0 || contract.lotSize <= 0 || quantity % contract.lotSize != 0) continue;
      final type = contract.instrumentType.toUpperCase();
      if (type != 'FUTURE' && type != 'OPTION') continue;
      final close = DemoMarketRules.contractExpiryClose(expiry);
      // Never retroactively settle inventory acquired after the closing mark.
      if (orders.where((o) => PositionIdentity.forOrder(o) == key)
          .expand((o) => o.executionFills).any((f) => f.executedAt.isAfter(close))) continue;
      DemoExpiryReference? reference;
      try {
        reference = await DemoExpiryHistory.resolve(contract: contract,
            catalogue: funds.values, exchange: key.exchange, now: now, bundle: bundle);
      } on Exception catch (error) {
        onReferenceError?.call(error);
        continue;
      } on FlutterError catch (error) {
        onReferenceError?.call(error);
        continue;
      }
      if (reference == null) continue;
      final underlying = funds[reference.underlyingId];
      if (underlying == null || underlying.symbol != contract.underlyingSymbol ||
          underlying.instrumentType.toUpperCase() != 'EQUITY') continue;
      final unit = DemoExpiryPolicy.settlementUnitPaise(instrumentType: type,
          expiry: expiry, now: now, underlyingId: underlying.id,
          exchange: key.exchange.code, reference: reference,
          strikePaise: contract.strikePrice == null ? null : (contract.strikePrice! * 100).round(),
          optionType: contract.optionType);
      if (unit == null) continue;
      final id = 'expiry_${base64Url.encode(utf8.encode(key.encoded))}_${close.millisecondsSinceEpoch}';
      if (next.any((o) => o.id == id)) continue;
      final gross = DemoExpiryPolicy.grossValuePaise(units: quantity,
          lotSize: contract.lotSize, unitPricePaise: unit);
      final policy = DemoChargePolicy.forProduct(key.product!);
      final fee = policy.total(gross);
      if (fee > gross) continue;
      // Cancel all conflicting remainders and settle in the same commit.
      for (var i = 0; i < next.length; i++) {
        final o = next[i];
        if (PositionIdentity.forOrder(o) == key && PositionInventory.active(o)) {
          next[i] = o.copyWith(status: 'cancelled', pendingQuantity: 0,
              updatedAt: now, history: [...o.history,
                OrderHistoryEntry('Expiry settlement: remainder cancelled', now)]);
        }
      }
      final price = unit / 100;
      next.add(OrderDto(id: id, fundId: contract.id, symbol: contract.symbol,
          companyName: contract.companyName, exchange: key.exchange.code,
          instrumentType: type.toLowerCase(), side: 'sell',
          orderType: 'expirySettlement', productType: key.product!, productScoped: true,
          status: 'executed', quantity: quantity, filledQuantity: quantity,
          pendingQuantity: 0, ltp: price, averagePrice: price, orderValue: gross / 100,
          validity: 'DAY', createdAt: now, updatedAt: now,
          submittedFeeEstimatePaise: fee,
          fills: [OrderFill(quantity: quantity, price: price, executedAt: now,
            brokeragePaise: policy.brokerage(gross), taxPaise: policy.tax(gross),
            feePolicyVersion: policy.version)],
          history: [OrderHistoryEntry('Simulated expiry settlement: ${reference.sourceId}', now)]));
    }
    return next;
  }
}
