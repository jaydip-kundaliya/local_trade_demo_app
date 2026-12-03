import 'package:core_data/core_data.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fund/src/fund_details/domain/entities/derivative_analytics.dart';
import 'package:fund/src/fund_details/domain/entities/option_chain.dart';

OptionContract contract(int strike, OptionSide side,{int lot=50,DateTime? expiry})=>OptionContract(fundId:'$strike-$side',exchange:TradeExchange.nse,marketKey:'$strike-$side:NSE',symbol:'$strike-$side',underlyingSymbol:'TEST',expiry:expiry??DateTime(2027,1,28),strikeMinor:strike,side:side,ltpMinor:500,previousCloseMinor:500,tickSizeMinor:5,lotSize:lot);
StrategyLeg leg(int strike,OptionSide side,bool buy,int premium)=>StrategyLeg(contract:contract(strike,side),buy:buy,lots:1,premiumMinor:premium);
void main(){
  test('Black Scholes reference values and put call parity',(){
    final c=DerivativeAnalytics.greeks(spot:100,strike:100,volatilityPercent:20,years:1,side:OptionSide.call,rate:.05)!;
    final p=DerivativeAnalytics.greeks(spot:100,strike:100,volatilityPercent:20,years:1,side:OptionSide.put,rate:.05)!;
    expect(c.theoretical,closeTo(10.45058357,.0001));expect(p.theoretical,closeTo(5.57352602,.0001));
    expect(c.delta,closeTo(.63683065,.0001));expect(c.delta-p.delta,closeTo(1,1e-10));
    expect(c.gamma,closeTo(.01876202,.000001));expect(c.vega,closeTo(.37524035,.00001));
    expect(c.theta,closeTo(-.01757268,.00001));expect(c.rho,closeTo(.5323248,.00001));
    expect(p.gamma,c.gamma);expect(p.vega,c.vega);
  });
  test('invalid model inputs unavailable, expiry at 15:30 IST',(){
    expect(DerivativeAnalytics.greeks(spot:100,strike:100,volatilityPercent:0,years:1,side:OptionSide.call),isNull);
    expect(DerivativeAnalytics.greeks(spot:100,strike:100,volatilityPercent:20,years:0,side:OptionSide.call),isNull);
    final expiry=DateTime(2027,1,28);expect(DerivativeAnalytics.expiryInstant(expiry),DateTime.utc(2027,1,28,10));
    expect(DerivativeAnalytics.years(expiry,DateTime.utc(2027,1,28,11)),0);
  });
  test('long call, short call and debit spread exact payoffs',(){
    final long=StrategyPayoff([leg(10000,OptionSide.call,true,500)]);
    expect(long.netDebitMinor,25000);expect(long.payoffMinor(11000),25000);expect(long.maxLossMinor,25000);expect(long.maxProfitMinor,isNull);expect(long.breakevensMinor,[10500.0]);
    final short=StrategyPayoff([leg(10000,OptionSide.call,false,500)]);
    expect(short.maxLossMinor,isNull);expect(short.maxProfitMinor,25000);expect(short.fullCashRequirementMinor,isNull);
    final spread=StrategyPayoff([leg(10000,OptionSide.call,true,500),leg(11000,OptionSide.call,false,200)]);
    expect(spread.maxLossMinor,15000);expect(spread.maxProfitMinor,35000);expect(spread.breakevensMinor,[10300.0]);
  });
  test('straddle roots, long put and zero-payoff interval',(){
    final s=StrategyPayoff([leg(10000,OptionSide.call,true,500),leg(10000,OptionSide.put,true,500)]);
    expect(s.breakevensMinor,[9000.0,11000.0]);expect(s.maxLossMinor,50000);
    final put=StrategyPayoff([leg(10000,OptionSide.put,true,500)]);expect(put.maxProfitMinor,475000);expect(put.breakevensMinor,[9500.0]);
    final flat=StrategyPayoff([leg(10000,OptionSide.call,true,500),leg(10000,OptionSide.call,false,500)]);expect(flat.hasZeroInterval,isTrue);
  });
  test('max pain over listed strikes and missing OI',(){
    final c=contract(10000,OptionSide.call),p=contract(11000,OptionSide.put),p2=contract(10000,OptionSide.put);
    expect(DerivativeAnalytics.maxPain([(contract:c,oi:100),(contract:p,oi:50),(contract:p2,oi:50)]),10000);
    expect(DerivativeAnalytics.maxPain([(contract:c,oi:null)]),isNull);
  });
  test('reject mixed expiry and negative scenario',(){
    final l=leg(10000,OptionSide.call,true,500);
    expect(()=>StrategyPayoff([l,StrategyLeg(contract:contract(10000,OptionSide.put,expiry:DateTime(2027,2,25)),buy:true,lots:1,premiumMinor:500)]),throwsArgumentError);
    expect(()=>StrategyPayoff([l]).payoffMinor(-1),throwsArgumentError);
  });
}
