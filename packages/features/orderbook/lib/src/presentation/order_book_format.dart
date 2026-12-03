import 'package:core_data/core_data.dart';
String orderStatus(String value) => switch (value) {
 'triggerPending' => 'Trigger pending', 'partiallyFilled' => 'Partially filled', 'open' => 'Open', 'pending' => 'Pending', 'executed' => 'Executed', 'cancelled' => 'Cancelled', 'rejected' => 'Rejected', _ => value,
};
String orderType(String value) => switch(value) {'stopLoss'=>'SL','stopLossMarket'=>'SL-M',_=>value.toUpperCase()};
String cash(double? value) => value == null ? '—' : '₹${value.toStringAsFixed(2)}';
String timeLabel(DateTime value) => value.toLocal().toString().split('.').first;
String csvCell(Object? value) {
  var text = value?.toString() ?? '';
  if (text.isNotEmpty && '=+-@\t\r'.contains(text[0])) text = "'$text";
  return '"${text.replaceAll('"','""')}"';
}
String ordersCsv(List<OrderDto> orders, {required bool trades}) {
 final rows = <List<Object?>>[trades ? ['Order ID','Symbol','Exchange','Side','Executed at','Quantity','Price','Value'] : ['Order ID','Symbol','Company','Exchange','Side','Type','Product','Validity','Status','Quantity','Filled','Pending','Limit','Trigger','Average','Created','Updated','Rejection']];
 for (final o in orders) {
  if (trades) { for (final f in o.executionFills) { rows.add([o.id,o.symbol,o.exchange,o.side,f.executedAt.toIso8601String(),f.quantity,f.price,f.valuePaise/100]); } }
  else { rows.add([o.id,o.symbol,o.companyName,o.exchange,o.side,o.orderType,o.productType,o.validity,o.status,o.quantity,o.filledQuantity,o.pendingQuantity,o.limitPrice,o.triggerPrice,o.averagePrice,o.createdAt.toIso8601String(),o.updatedAt.toIso8601String(),o.rejectionReason]); }
 }
 return rows.map((row)=>row.map(csvCell).join(',')).join('\r\n');
}
