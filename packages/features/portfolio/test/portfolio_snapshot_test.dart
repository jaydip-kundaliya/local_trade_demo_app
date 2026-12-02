import 'package:core_data/core_data.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio/src/domain/portfolio_snapshot.dart';
OrderDto order(String id,String side,int qty,double price,DateTime at,{int fees=0,String status='executed',int pending=0})=>OrderDto(id:id,fundId:'f',symbol:'F',companyName:'F',exchange:'NSE',instrumentType:'EQUITY',side:side,orderType:'limit',productType:'delivery',status:status,quantity:qty+pending,filledQuantity:qty,pendingQuantity:pending,ltp:price,validity:'DAY',createdAt:at,updatedAt:at,fills:qty==0?[]:[OrderFill(quantity:qty,price:price,executedAt:at,brokeragePaise:fees)]);
void main(){
 final t=DateTime.utc(2026,12,2,5);
 test('weighted cost, partial exit, realised P&L and fees',(){
  final s=PortfolioSnapshot.build([order('1','buy',10,100,t,fees:100),order('2','buy',10,120,t.add(const Duration(seconds:1))),order('3','sell',5,130,t.add(const Duration(seconds:2)),fees:50),order('4','sell',0,130,t.add(const Duration(seconds:3)),status:'open',pending:3)],[],t);
  final l=s.lines.single;expect(l.quantity,15);expect(l.average,110);expect(l.costPaise,165000);expect(l.realisedPaise,10000);expect(l.available,12);expect(s.fees,150);expect(s.marketValue,isNull);expect(s.net,isNull);
 });
 test('zero value expiry settlement preserves realised loss',(){final s=PortfolioSnapshot.build([order('1','buy',2,100,t),order('2','sell',2,0,t.add(const Duration(seconds:1)))],[],t);expect(s.lines.single.quantity,0);expect(s.net,-20000);});
 test('closed inventory day cash flow with same-day buy',(){final s=PortfolioSnapshot.build([order('1','buy',2,100,t),order('2','sell',2,120,t.add(const Duration(seconds:1)),fees:10)],[],t);expect(s.sumKnown(s.today),3990);});
 test('oversell fails rather than inventing short positions',(){expect(()=>PortfolioSnapshot.build([order('1','sell',2,100,t)],[],t),throwsStateError);});
}
