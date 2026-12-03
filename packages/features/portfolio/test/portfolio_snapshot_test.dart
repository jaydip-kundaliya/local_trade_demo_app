import 'package:core_data/core_data.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio/src/domain/portfolio_snapshot.dart';
OrderDto order(String id,String side,int qty,double price,DateTime at,{int fees=0,String status='executed',int pending=0})=>OrderDto(id:id,fundId:'f',symbol:'F',companyName:'F',exchange:'NSE',instrumentType:'EQUITY',side:side,orderType:'limit',productType:'delivery',status:status,quantity:qty+pending,filledQuantity:qty,pendingQuantity:pending,ltp:price,validity:'DAY',createdAt:at,updatedAt:at,fills:qty==0?[]:[OrderFill(quantity:qty,price:price,executedAt:at,brokeragePaise:fees)]);
OrderDto scopedOrder(String id,String product,String side,int qty,double price,DateTime at,{int pending=0}) =>
    OrderDto.fromJson(order(id,side,qty,price,at,status:pending>0?'open':'executed',pending:pending).toJson()
      ..['productType']=product..['productScoped']=true);
void main(){
 final t=DateTime.utc(2026,12,2,5);
 test('weighted cost, partial exit, realised P&L and fees',(){
  final s=PortfolioSnapshot.build([order('1','buy',10,100,t,fees:100),order('2','buy',10,120,t.add(const Duration(seconds:1))),order('3','sell',5,130,t.add(const Duration(seconds:2)),fees:50),order('4','sell',0,130,t.add(const Duration(seconds:3)),status:'open',pending:3)],[],t);
  final l=s.lines.single;expect(l.quantity,15);expect(l.average,110);expect(l.costPaise,165000);expect(l.realisedPaise,10000);expect(l.available,12);expect(s.fees,150);expect(s.marketValue,isNull);expect(s.net,isNull);
 });
 test('partial exits conserve rounded cost across all fills', () {
  final s=PortfolioSnapshot.build([order('1','buy',2,.01,t),
    order('2','buy',1,.02,t.add(const Duration(seconds:1))),
    order('3','sell',1,.03,t.add(const Duration(seconds:2))),
    order('4','sell',2,.03,t.add(const Duration(seconds:3)))],[],t);
  expect(s.lines.single.costPaise,0);
  expect(s.realised,5);
 });
 test('zero value expiry settlement preserves realised loss',(){final s=PortfolioSnapshot.build([order('1','buy',2,100,t),order('2','sell',2,0,t.add(const Duration(seconds:1)))],[],t);expect(s.lines.single.quantity,0);expect(s.net,-20000);});
 test('closed inventory day cash flow with same-day buy',(){final s=PortfolioSnapshot.build([order('1','buy',2,100,t),order('2','sell',2,120,t.add(const Duration(seconds:1)),fees:10)],[],t);expect(s.sumKnown(s.today),3990);});
 test('stale and future marks invalidate open position valuation',(){
  final s=PortfolioSnapshot.build([order('1','buy',2,100,t)],[],t);
  final key=s.lines.single.key;
  final tick=LivePriceTick(instrumentId:key,symbol:'F',ltpMinor:12000,previousLtpMinor:10000,previousCloseMinor:10000,changeMinor:2000,changePercent:20,direction:LivePriceDirection.up,timestamp:t,sequence:1);
  expect(s.withTicks({key:tick},now:t).marketValue,24000);
  expect(s.withTicks({key:tick},now:t.add(const Duration(seconds:11))).marketValue,isNull);
  expect(s.withTicks({key:tick},now:t.subtract(const Duration(seconds:1))).marketValue,isNull);
 });
 test('product lines keep separate cost and holds, but share the market mark',(){
  final orders=[scopedOrder('1','delivery','buy',5,100,t),
    scopedOrder('2','intraday','buy',5,200,t.add(const Duration(seconds:1))),
    scopedOrder('3','intraday','sell',2,220,t.add(const Duration(seconds:2))),
    scopedOrder('4','delivery','sell',0,100,t.add(const Duration(seconds:3)),pending:2)];
  final s=PortfolioSnapshot.build(orders,[],t);
  final delivery=s.lines.singleWhere((l)=>l.identity.product=='delivery');
  final intraday=s.lines.singleWhere((l)=>l.identity.product=='intraday');
  expect(delivery.positionKey,isNot(intraday.positionKey));
  expect(delivery.key,intraday.key);
  expect(delivery.costPaise,50000);expect(delivery.available,3);
  expect(intraday.costPaise,60000);expect(intraday.available,3);
  expect(s.realised,4000);expect(s.invested,110000);
  final tick=LivePriceTick(instrumentId:delivery.key,symbol:'F',ltpMinor:12000,previousLtpMinor:10000,previousCloseMinor:10000,changeMinor:2000,changePercent:20,direction:LivePriceDirection.up,timestamp:t,sequence:1);
  final marked=s.withTicks({delivery.key:tick},now:t);
  expect(marked.marketValue,96000);expect(marked.sumKnown(marked.unrealised),-14000);
 });
 test('oversell fails rather than inventing short positions' ,(){expect(()=>PortfolioSnapshot.build([order('1','sell',2,100,t)],[],t),throwsStateError);});
 test('closed cycles remain visible after reopening and conserve fees', () {
  final s=PortfolioSnapshot.build([
    order('a','buy',10,100,t,fees:10),
    order('b','sell',4,110,t.add(const Duration(seconds:1)),fees:4),
    order('c','sell',6,120,t.add(const Duration(seconds:2)),fees:6),
    order('d','buy',2,130,t.add(const Duration(seconds:3)),fees:2),
  ],[],t.add(const Duration(seconds:4)));
  final cycle=s.closedCycles.single;
  expect(cycle.units,10);expect(cycle.entryPaise,100000);
  expect(cycle.realisedPaise,16000);expect(cycle.feesPaise,20);
  expect(cycle.netPaise,15980);expect(s.lines.single.quantity,2);
  expect(s.periodRealised(7),15978);
  expect(s.allocation((l)=>l.productLabel),isNull);
 });
 test('holdings and positions are mutually exclusive by product', () {
  final s=PortfolioSnapshot.build([
    scopedOrder('a','delivery','buy',1,100,t),
    scopedOrder('b','intraday','buy',1,100,t.add(const Duration(seconds:1))),
  ],[],t);
  expect(s.lines.where((l)=>l.isHolding).single.identity.product,'delivery');
  expect(s.lines.where((l)=>!l.isHolding).single.identity.product,'intraday');
 });
 test('allocation reconciles marked value by product', () {
  final s=PortfolioSnapshot.build([
    scopedOrder('a','delivery','buy',2,100,t),
    scopedOrder('b','intraday','buy',3,100,t),
  ],[],t);
  final key=s.lines.first.key;
  final tick=LivePriceTick(instrumentId:key,symbol:'F',ltpMinor:12000,previousLtpMinor:10000,previousCloseMinor:10000,changeMinor:2000,changePercent:20,direction:LivePriceDirection.up,timestamp:t,sequence:1);
  final marked=s.withTicks({key:tick},now:t);
  expect(marked.allocation((l)=>l.productLabel),{'DELIVERY':24000,'INTRADAY':36000});
  expect(marked.marketValue,60000);
 });
}
