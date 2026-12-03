import 'package:core_data/core_data.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orderbook/src/presentation/order_book_format.dart';
import 'package:orderbook/src/data/order_book_repository.dart';
class MemoryApi implements OrderBookLocalApi {
 List<OrderDto> orders=[];
 @override Future<List<OrderDto>> getOrders() async=>orders;
 @override Future<void> saveOrders(List<OrderDto> value) async {orders=value.map((o)=>OrderDto.fromJson(o.toJson())).toList();}
}
OrderDto sample(String id)=>OrderDto(id:id,fundId:'F',symbol:'F',companyName:'Demo',exchange:'NSE',instrumentType:'equity',side:'buy',orderType:'limit',productType:'delivery',status:'open',quantity:10,filledQuantity:0,pendingQuantity:10,ltp:100,limitPrice:100,validity:'DAY',createdAt:DateTime.utc(2026,12,2),updatedAt:DateTime.utc(2026,12,2));
void main(){
 test('bulk cancellation preserves fills and writes history',() async {
  final api=MemoryApi();final store=OrderStore(api);
  await store.append(sample('A').fillAt(size:4,price:95,time:DateTime.utc(2026,12,2,1)));
  await store.append(sample('B'));
  expect(await store.cancelAll({'A','B'}),2);
  expect(await store.cancelAll({'A','B'}),0);
  final restored=await OrderStore(api).getOrders();
  expect(restored.first.filledQuantity,4);expect(restored.first.pendingQuantity,0);
  expect(restored.first.history.last.label,'cancelled');expect(OrderCashLedger(restored).reservedPaise,0);
  expect(OrderCashLedger(restored).settledPaise,-38000);
  expect(OrderBookRepository.canAmend(restored.first),false);
 });
 test('CSV escapes formulas and quotes',(){expect(csvCell('=1+1'), "\"'=1+1\"");expect(csvCell('a"b'),'"a""b"');});
 test('trade CSV includes fills of cancelled orders',(){final o=sample('A').fillAt(size:2,price:100,time:DateTime.utc(2026,12,2)).copyWith(status:'cancelled',pendingQuantity:0);expect(ordersCsv([o],trades:true),contains('"200.0"'));});
}
