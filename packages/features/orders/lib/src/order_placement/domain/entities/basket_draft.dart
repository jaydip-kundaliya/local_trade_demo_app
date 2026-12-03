import 'dart:convert';
import '../enums/order_enums.dart';

final class BasketLegDraft {
  const BasketLegDraft({required this.id, required this.fundId,
    required this.exchange, required this.product, required this.quantity,
    this.side = OrderSide.buy, this.orderType = TradeOrderType.market,
    this.limitPrice, this.acknowledged = false});
  final String id, fundId;
  final TradeExchange exchange;
  final TradeProduct product;
  final OrderSide side;
  final TradeOrderType orderType;
  final int quantity;
  final double? limitPrice;
  final bool acknowledged;
  BasketLegDraft acknowledge() => BasketLegDraft(id: id, fundId: fundId,
    exchange: exchange, product: product, quantity: quantity, side: side,
    orderType: orderType, limitPrice: limitPrice, acknowledged: true);
  Map<String, Object?> toJson() => {'id': id, 'fundId': fundId,
    'exchange': exchange.name, 'product': product.name, 'side': side.name,
    'orderType': orderType.name, 'quantity': quantity, 'limitPrice': limitPrice,
    'acknowledged': acknowledged};
  factory BasketLegDraft.fromJson(Map<String, dynamic> json) => BasketLegDraft(
    id: json['id'] as String, fundId: json['fundId'] as String,
    exchange: TradeExchange.values.byName(json['exchange'] as String),
    product: TradeProduct.values.byName(json['product'] as String),
    side: OrderSide.values.byName(json['side'] as String),
    orderType: TradeOrderType.values.byName(json['orderType'] as String),
    quantity: json['quantity'] as int,
    limitPrice: (json['limitPrice'] as num?)?.toDouble(),
    acknowledged: json['acknowledged'] as bool);
}

final class BasketDraft {
  BasketDraft({required this.id, required Iterable<BasketLegDraft> legs,
      this.started = false}) : legs = List.unmodifiable(legs) {
    if (id.isEmpty || id.length > 80 || this.legs.length > 8 ||
        this.legs.map((l) => l.id).toSet().length != this.legs.length ||
        this.legs.any((l) => l.id.isEmpty || l.id.length > 80 ||
          l.fundId.isEmpty || l.quantity <= 0 ||
          (l.orderType != TradeOrderType.market && l.orderType != TradeOrderType.limit) ||
          (l.orderType == TradeOrderType.limit &&
            (l.limitPrice == null || !l.limitPrice!.isFinite || l.limitPrice! <= 0)) ||
          (l.orderType == TradeOrderType.market && l.limitPrice != null) ||
          (!started && l.acknowledged)) || (started && this.legs.isEmpty)) {
      throw const FormatException('Invalid basket draft.');
    }
  }
  final String id;
  final List<BasketLegDraft> legs;
  final bool started;
  bool get complete => started && legs.every((l) => l.acknowledged);
  String requestId(BasketLegDraft leg) => 'basket_${id}_${leg.id}';
  BasketDraft begin() => BasketDraft(id: id, legs: legs, started: true);
  BasketDraft acknowledge(String legId) => BasketDraft(id: id, started: true,
    legs: legs.map((l) => l.id == legId ? l.acknowledge() : l));
  String encode() => jsonEncode({'version': 1, 'id': id, 'started': started,
    'legs': legs.map((l) => l.toJson()).toList()});
  factory BasketDraft.decode(String raw) {
    final json = jsonDecode(raw) as Map<String, dynamic>;
    if (json['version'] != 1) throw const FormatException('Unknown basket version.');
    return BasketDraft(id: json['id'] as String, started: json['started'] as bool,
      legs: (json['legs'] as List).map((l) => BasketLegDraft.fromJson(
        Map<String, dynamic>.from(l as Map))));
  }
}
