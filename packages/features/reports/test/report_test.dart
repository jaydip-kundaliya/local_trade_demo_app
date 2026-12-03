import 'package:flutter_test/flutter_test.dart';
import 'package:core_data/core_data.dart';
import 'package:reports/src/domain/report.dart';
OrderDto order(String id,String side,int qty,double price,DateTime time,int fees)=>OrderDto(id:id,fundId:'x',symbol:'TEST',companyName:'Test',exchange:'NSE',instrumentType:'EQUITY',side:side,orderType:'market',productType:'delivery',status:'executed',quantity:qty,filledQuantity:qty,pendingQuantity:0,ltp:price,validity:'day',createdAt:time,updatedAt:time,fills:[OrderFill(quantity:qty,price:price,executedAt:time,brokeragePaise:fees)]);
void main(){
  final a=DateTime.utc(2026,12,1,5),b=DateTime.utc(2026,12,2,5);
  test('Opening inventory before filter, partial exit, fee allocation',(){
    final rows=replayReports([order('sell','sell',5,120,b,50),order('buy','buy',10,100,a,100)]);
    final r=TradingReport(rows,AccountFundsStorageDto.empty(),reportDay(b),reportDay(b));
    expect(r.gross,10000);expect(r.net,9950);expect(r.exits.single.exitNet,9900);expect(r.winRate,100);expect(r.daily.values.single,9950);
  });
  test('IST day boundary',(){expect(reportDay(DateTime.utc(2026,12,1,19)),DateTime.utc(2026,12,2));});
  test('Oversold data fails closed',(){expect(()=>replayReports([order('sell','sell',1,1,b,0)]),throwsStateError);});
  test('Empty history and CSV escaping',(){
    final r=TradingReport(replayReports([order('buy','buy',1,1,a,0)]),AccountFundsStorageDto.empty(),reportDay(a),reportDay(b));
    expect(r.winRate,isNull);expect(r.csv(notes:{'buy:0':'=1+1'}),contains("'=1+1"));
  });
}
