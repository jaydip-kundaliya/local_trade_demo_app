import 'package:flutter_test/flutter_test.dart';
import 'package:core_data/core_data.dart';
import 'package:reports/src/domain/report.dart';
OrderDto order(String id,String side,int qty,double price,DateTime time,int fees)=>OrderDto(id:id,fundId:'x',symbol:'TEST',companyName:'Test',exchange:'NSE',instrumentType:'EQUITY',side:side,orderType:'market',productType:'delivery',status:'executed',quantity:qty,filledQuantity:qty,pendingQuantity:0,ltp:price,validity:'day',createdAt:time,updatedAt:time,fills:[OrderFill(quantity:qty,price:price,executedAt:time,brokeragePaise:fees)]);
OrderDto scopedOrder(String id,String product,String side,int qty,double price,DateTime time,int fees)=>
  OrderDto.fromJson(order(id,side,qty,price,time,fees).toJson()
    ..['productType']=product..['productScoped']=true);
void main(){
  final a=DateTime.utc(2026,12,1,5),b=DateTime.utc(2026,12,2,5);
  test('Opening inventory before filter, partial exit, fee allocation',(){
    final rows=replayReports([order('sell','sell',5,120,b,50),order('buy','buy',10,100,a,100)]);
    final r=TradingReport(rows,AccountFundsStorageDto.empty(),reportDay(b),reportDay(b));
    expect(r.gross,10000);expect(r.net,9950);expect(r.exits.single.exitNet,9900);expect(r.winRate,100);expect(r.daily.values.single,9950);
  });
  test('shared cost basis conserves paise across partial exits', () {
    final rows=replayReports([order('1','buy',2,.01,a,1),
      order('2','buy',1,.02,a.add(const Duration(seconds:1)),1),
      order('3','sell',1,.03,b,0),
      order('4','sell',2,.03,b.add(const Duration(seconds:1)),0)]);
    final exits=rows.where((r)=>!r.buy).toList();
    expect(exits.first.cost,1);
    expect(exits.last.cost,3);
    expect(exits.fold<int>(0,(sum,r)=>sum+r.gross),5);
    expect(exits.fold<int>(0,(sum,r)=>sum+r.entryFees),2);
  });
  test('product exits use their own cost basis and entry fees',(){
    final rows=replayReports([scopedOrder('1','delivery','buy',5,100,a,50),
      scopedOrder('2','intraday','buy',5,200,a.add(const Duration(seconds:1)),100),
      scopedOrder('3','intraday','sell',2,220,b,20)]);
    final exit=rows.last;
    expect(exit.cost,40000);expect(exit.entryFees,40);expect(exit.gross,4000);
    expect(exit.exitNet,3940);
    final report=TradingReport(rows,AccountFundsStorageDto.empty(),reportDay(a),reportDay(b));
    expect(report.gross,4000);expect(report.csv(),contains('"Product","Inventory scope"'));
  });
  test('Round trip includes earlier opening fees and excludes reopened inventory', () {
    final rows=replayReports([order('a','buy',2,100,a,10),order('b','sell',1,110,b,5),order('c','sell',1,120,b.add(const Duration(seconds:1)),5),order('d','buy',1,90,b.add(const Duration(seconds:2)),5)]);
    final r=TradingReport(rows,AccountFundsStorageDto.empty(),reportDay(b),reportDay(b));
    final m=CycleMetrics(r);
    expect(m.cycles.length,1);
    expect(m.expectancy,2980);
    expect(m.winRate,100);
    expect(m.profitFactor,isNull);
  });
  test('IST day boundary' ,(){expect(reportDay(DateTime.utc(2026,12,1,19)),DateTime.utc(2026,12,2));});
  test('Oversold data fails closed',(){expect(()=>replayReports([order('sell','sell',1,1,b,0)]),throwsStateError);});
  test('Empty history and CSV escaping',(){
    final r=TradingReport(replayReports([order('buy','buy',1,1,a,0)]),AccountFundsStorageDto.empty(),reportDay(a),reportDay(b));
    expect(r.winRate,isNull);expect(r.csv(notes:{'buy:0':'=1+1'}),contains("'=1+1"));
  });
}
