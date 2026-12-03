class OrderHistoryEntry {
  const OrderHistoryEntry(this.label, this.at);
  final String label;
  final DateTime at;
  factory OrderHistoryEntry.fromJson(Map<String,dynamic> json) => OrderHistoryEntry(json['label'] as String, DateTime.parse(json['at'] as String));
  Map<String,dynamic> toJson() => {'label': label, 'at': at.toIso8601String()};
}

/// Versioned fictional fee schedule. Rates intentionally remain identical across
/// products in v1 to preserve existing demo cash reservations and balances.
class DemoChargePolicy {
  const DemoChargePolicy._(this.version, this.brokerageDivisor, this.taxDivisor);
  final String version;
  final int brokerageDivisor;
  final int taxDivisor;
  static const delivery = DemoChargePolicy._('demo-fees-v1', 2000, 2000);
  static const intraday = DemoChargePolicy._('demo-fees-v1', 2000, 2000);
  static const overnight = DemoChargePolicy._('demo-fees-v1', 2000, 2000);

  static DemoChargePolicy forProduct(String product) => switch (product.trim().toLowerCase()) {
    'delivery' => delivery,
    'intraday' => intraday,
    'overnight' => overnight,
    // Legacy orders may use other product labels. Keep their existing rate.
    _ => delivery,
  };

  static int _roundedComponent(int valuePaise, int divisor) {
    if (valuePaise < 0) throw ArgumentError.value(valuePaise, 'valuePaise');
    return valuePaise ~/ divisor + (valuePaise % divisor == 0 ? 0 : 1);
  }
  int brokerage(int valuePaise) => _roundedComponent(valuePaise, brokerageDivisor);
  int tax(int valuePaise) => _roundedComponent(valuePaise, taxDivisor);
  int total(int valuePaise) => brokerage(valuePaise) + tax(valuePaise);
}

class OrderFill {
  const OrderFill({required this.quantity, required this.price, required this.executedAt, this.liquidityKey, this.brokeragePaise = 0, this.taxPaise = 0, this.feePolicyVersion});
  final int quantity;
  final double price;
  final DateTime executedAt;
  final String? liquidityKey;
  final int brokeragePaise;
  final int taxPaise;
  /// Null means historical/unversioned; never infer or reprice it.
  final String? feePolicyVersion;
  int get chargesPaise => brokeragePaise + taxPaise;
  static int brokerageFor(int valuePaise, {String product = 'delivery'}) =>
      DemoChargePolicy.forProduct(product).brokerage(valuePaise);
  static int taxFor(int valuePaise, {String product = 'delivery'}) =>
      DemoChargePolicy.forProduct(product).tax(valuePaise);
  static int chargesFor(int valuePaise, {String product = 'delivery'}) =>
      DemoChargePolicy.forProduct(product).total(valuePaise);
  int get valuePaise => quantity * (price * 100).round();
  factory OrderFill.fromJson(Map<String, dynamic> json) => OrderFill(
    quantity: json['quantity'] as int, price: (json['price'] as num).toDouble(),
    executedAt: DateTime.parse(json['executedAt'] as String), liquidityKey: json['liquidityKey'] as String?, brokeragePaise: json['brokeragePaise'] as int? ?? 0, taxPaise: json['taxPaise'] as int? ?? 0, feePolicyVersion: json['feePolicyVersion'] as String?);
  Map<String, dynamic> toJson() => {'quantity':quantity,'price':price,'executedAt':executedAt.toIso8601String(),'liquidityKey':liquidityKey,'brokeragePaise':brokeragePaise,'taxPaise':taxPaise, if (feePolicyVersion != null) 'feePolicyVersion':feePolicyVersion};
}

class OrderDto {
  OrderDto({
    required this.id,
    required this.fundId,
    required this.symbol,
    required this.companyName,
    required this.exchange,
    required this.instrumentType,
    required this.side,
    required this.orderType,
    required this.productType,
    required this.status,
    required this.quantity,
    required this.filledQuantity,
    required this.pendingQuantity,
    required this.ltp,
    required this.validity,
    required this.createdAt,
    required this.updatedAt,
    this.exchangeOrderId,
    this.requestFingerprint,
    this.submittedFeeEstimatePaise,
    this.productScoped = false,
    this.averagePrice,
    this.limitPrice,
    this.triggerPrice,
    this.orderValue,
    this.rejectionReason,
    this.fills = const [],
    this.history = const [],
  });

  factory OrderDto.fromJson(Map<String, dynamic> json) {
    final createdAt = DateTime.tryParse(json['createdAt']?.toString() ?? '');
    final updatedAt = DateTime.tryParse(json['updatedAt']?.toString() ?? '');
    final quantity = json['quantity'];
    final filledQuantity = json['filledQuantity'];
    final pendingQuantity = json['pendingQuantity'];
    final scope = json['productScoped'];
    if (scope != null && scope is! bool) {
      throw const FormatException('Invalid position scope.');
    }
    final estimate = json['submittedFeeEstimatePaise'];
    if (estimate != null && (estimate is! int || estimate < 0)) {
      throw const FormatException('Invalid submitted fee estimate.');
    }
    if (json['id'] is! String ||
        (json['id'] as String).trim().isEmpty ||
        json['fundId'] is! String ||
        json['symbol'] is! String ||
        json['companyName'] is! String ||
        json['exchange'] is! String ||
        json['instrumentType'] is! String ||
        json['side'] is! String ||
        json['orderType'] is! String ||
        json['productType'] is! String ||
        json['status'] is! String ||
        quantity is! int ||
        filledQuantity is! int ||
        pendingQuantity is! int ||
        json['ltp'] is! num ||
        json['validity'] is! String ||
        createdAt == null ||
        updatedAt == null) {
      throw const FormatException('Invalid order JSON.');
    }
    return OrderDto(
      id: json['id'] as String,
      exchangeOrderId: json['exchangeOrderId'] as String?,
      requestFingerprint: json['requestFingerprint'] as String?,
      submittedFeeEstimatePaise: estimate as int?,
      productScoped: scope == true,
      fundId: json['fundId'] as String,
      symbol: json['symbol'] as String,
      companyName: json['companyName'] as String,
      exchange: json['exchange'] as String,
      instrumentType: json['instrumentType'] as String,
      side: json['side'] as String,
      orderType: json['orderType'] as String,
      productType: json['productType'] as String,
      status: json['status'] as String,
      quantity: quantity,
      filledQuantity: filledQuantity,
      pendingQuantity: pendingQuantity,
      ltp: (json['ltp'] as num).toDouble(),
      averagePrice: (json['averagePrice'] as num?)?.toDouble(),
      limitPrice: (json['limitPrice'] as num?)?.toDouble(),
      triggerPrice: (json['triggerPrice'] as num?)?.toDouble(),
      orderValue: (json['orderValue'] as num?)?.toDouble(),
      validity: json['validity'] as String,
      rejectionReason: json['rejectionReason'] as String?,
      fills: List<OrderFill>.unmodifiable((json['fills'] as List? ?? const []).map((value) => OrderFill.fromJson(Map<String, dynamic>.from(value as Map)))),
      history: List<OrderHistoryEntry>.unmodifiable((json['history'] as List? ?? const []).map((e) => OrderHistoryEntry.fromJson(Map<String,dynamic>.from(e as Map)))),
      createdAt: createdAt,
      updatedAt: updatedAt,
    );
  }

  final String id;
  final String? exchangeOrderId;
  final String? requestFingerprint;
  /// Original accepted-order estimate; null for historical orders.
  final int? submittedFeeEstimatePaise;
  /// Immutable position-accounting scope. Missing on historical orders.
  final bool productScoped;
  final String fundId;
  final String symbol;
  final String companyName;
  final String exchange;
  final String instrumentType;
  final String side;
  final String orderType;
  final String productType;
  final String status;
  final int quantity;
  final int filledQuantity;
  final int pendingQuantity;
  final double ltp;
  final double? averagePrice;
  final double? limitPrice;
  final double? triggerPrice;
  final double? orderValue;
  final String validity;
  final String? rejectionReason;
  final DateTime createdAt;
  final DateTime updatedAt;
  final List<OrderFill> fills;
  final List<OrderHistoryEntry> history;

  List<OrderFill> get executionFills => fills.isNotEmpty ? fills :
      (filledQuantity > 0 || status == 'executed') ? [OrderFill(
        quantity: filledQuantity > 0 ? filledQuantity : quantity,
        price: averagePrice ?? ltp, executedAt: updatedAt)] : const [];

  int get actualChargesPaise => executionFills.fold<int>(0,
      (sum, fill) => sum + fill.chargesPaise);

  /// A difference is only meaningful as a final comparison on a terminal
  /// order. Partial/cancelled orders compare against the original full order,
  /// not a hypothetical fee for the actual executed quantity.
  int? get finalFeeDifferencePaise {
    final estimate = submittedFeeEstimatePaise;
    if (estimate == null || !const {'executed', 'cancelled', 'rejected'}.contains(status)) return null;
    return actualChargesPaise - estimate;
  }

  int get executionValuePaise => executionFills.fold(0, (sum, fill) => sum + fill.valuePaise);

  OrderDto fillAt({required int size, required double price, required DateTime time, bool cancelRemainder = false, String? liquidityKey}) {
    if (size <= 0 || size > pendingQuantity || !price.isFinite || price <= 0) {
      throw ArgumentError('Invalid execution fill.');
    }
    final policy = DemoChargePolicy.forProduct(productType);
    final unitPaise = (price * 100).round();
    if (unitPaise <= 0 || size > 0x7fffffffffffffff ~/ unitPaise) {
      throw ArgumentError('Execution value outside supported range.');
    }
    final gross = size * unitPaise;
    final nextFills = List<OrderFill>.unmodifiable([
      ...executionFills,
      OrderFill(quantity: size, price: price, executedAt: time,
        liquidityKey: liquidityKey, brokeragePaise: policy.brokerage(gross),
        taxPaise: policy.tax(gross), feePolicyVersion: policy.version),
    ]);
    final filled = filledQuantity + size;
    final remaining = quantity - filled;
    final valuePaise = nextFills.fold<int>(0, (sum, fill) => sum + fill.valuePaise);
    return copyWith(status: remaining == 0 ? 'executed' : cancelRemainder ? 'cancelled' : 'partiallyFilled',
      filledQuantity: filled, pendingQuantity: cancelRemainder ? 0 : remaining,
      averagePrice: valuePaise / 100 / filled, orderValue: valuePaise / 100,
      fills: nextFills, updatedAt: time);
  }


  OrderDto copyWith({
    String? status,
    bool? productScoped,
    int? quantity,
    double? limitPrice,
    double? triggerPrice,
    List<OrderFill>? fills,
    List<OrderHistoryEntry>? history,
    int? filledQuantity,
    int? pendingQuantity,
    double? averagePrice,
    double? orderValue,
    String? rejectionReason,
    DateTime? updatedAt,
  }) => OrderDto(
    id: id,
    exchangeOrderId: exchangeOrderId,
    requestFingerprint: requestFingerprint,
    submittedFeeEstimatePaise: submittedFeeEstimatePaise,
    productScoped: productScoped ?? this.productScoped,
    fundId: fundId,
    symbol: symbol,
    companyName: companyName,
    exchange: exchange,
    instrumentType: instrumentType,
    side: side,
    orderType: orderType,
    productType: productType,
    status: status ?? this.status,
    quantity: quantity ?? this.quantity,
    filledQuantity: filledQuantity ?? this.filledQuantity,
    pendingQuantity: pendingQuantity ?? this.pendingQuantity,
    ltp: ltp,
    averagePrice: averagePrice ?? this.averagePrice,
    limitPrice: limitPrice ?? this.limitPrice,
    triggerPrice: triggerPrice ?? this.triggerPrice,
    orderValue: orderValue ?? this.orderValue,
    validity: validity,
    rejectionReason: rejectionReason ?? this.rejectionReason,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    fills: fills ?? this.fills,
    history: history ?? this.history,
  );

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'exchangeOrderId': exchangeOrderId,
    'requestFingerprint': requestFingerprint,
    if (submittedFeeEstimatePaise != null)
      'submittedFeeEstimatePaise': submittedFeeEstimatePaise,
    if (productScoped) 'productScoped': true,
    'fundId': fundId,
    'symbol': symbol,
    'companyName': companyName,
    'exchange': exchange,
    'instrumentType': instrumentType,
    'side': side,
    'orderType': orderType,
    'productType': productType,
    'status': status,
    'quantity': quantity,
    'filledQuantity': filledQuantity,
    'pendingQuantity': pendingQuantity,
    'ltp': ltp,
    'averagePrice': averagePrice,
    'limitPrice': limitPrice,
    'triggerPrice': triggerPrice,
    'orderValue': orderValue,
    'validity': validity,
    'rejectionReason': rejectionReason,
    'createdAt': createdAt.toIso8601String(),
    'updatedAt': updatedAt.toIso8601String(),
    'history': history.map((e) => e.toJson()).toList(),
    'fills': fills.map((fill) => fill.toJson()).toList(),
  };
}
