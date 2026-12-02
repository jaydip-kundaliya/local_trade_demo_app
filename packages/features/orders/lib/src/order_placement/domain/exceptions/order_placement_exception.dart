class OrderInstrumentNotFoundException implements Exception {
  const OrderInstrumentNotFoundException(this.fundId);
  final String fundId;

  @override
  String toString() => 'No instrument found for $fundId.';
}

class OrderPlacementException implements Exception {
  const OrderPlacementException(this.message);
  final String message;
  @override
  String toString() => message;
}
