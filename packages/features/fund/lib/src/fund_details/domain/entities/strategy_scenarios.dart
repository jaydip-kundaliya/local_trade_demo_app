import 'dart:math' as math;
import 'package:core_data/core_data.dart';
import 'derivative_analytics.dart';
import 'option_chain.dart';

enum StrategyPreset { longCall, longPut, bullCallSpread, bearPutSpread, straddle, strangle, ironCondor, butterfly }

/// Select only existing strikes. Never invent a contract or premium.
List<StrategyLeg>? buildStrategyPreset(StrategyPreset preset, List<OptionContract> contracts, Map<String,int> premiums, int spotMinor) {
  final strikes=contracts.map((c)=>c.strikeMinor).toSet().toList()..sort();
  if(strikes.isEmpty || spotMinor<=0) return null;
  final atm=strikes.reduce((a,b)=>(a-spotMinor).abs()<=(b-spotMinor).abs()?a:b);
  final i=strikes.indexOf(atm);
  final specs=switch(preset){
    StrategyPreset.longCall=>[(i,OptionSide.call,true,1)],
    StrategyPreset.longPut=>[(i,OptionSide.put,true,1)],
    StrategyPreset.bullCallSpread=>[(i,OptionSide.call,true,1),(i+1,OptionSide.call,false,1)],
    StrategyPreset.bearPutSpread=>[(i,OptionSide.put,true,1),(i-1,OptionSide.put,false,1)],
    StrategyPreset.straddle=>[(i,OptionSide.call,true,1),(i,OptionSide.put,true,1)],
    StrategyPreset.strangle=>[(i-1,OptionSide.put,true,1),(i+1,OptionSide.call,true,1)],
    StrategyPreset.ironCondor=>[(i-2,OptionSide.put,true,1),(i-1,OptionSide.put,false,1),(i+1,OptionSide.call,false,1),(i+2,OptionSide.call,true,1)],
    StrategyPreset.butterfly=>[(i-1,OptionSide.call,true,1),(i,OptionSide.call,false,2),(i+1,OptionSide.call,true,1)],
  };
  final legs=<StrategyLeg>[];
  for(final (index,side,buy,lots) in specs){
    if(index<0||index>=strikes.length) return null;
    final c=contracts.where((c)=>c.strikeMinor==strikes[index]&&c.side==side).firstOrNull;
    if(c==null||c.lotSize<=0) return null;
    final premium=premiums[c.marketKey];
    if(premium==null||premium<=0) return null;
    legs.add(StrategyLeg(contract:c,buy:buy,lots:lots,premiumMinor:premium));
  }
  if(legs.any((l)=>l.contract.lotSize!=legs.first.contract.lotSize)) return null;
  if(preset==StrategyPreset.butterfly && strikes[i]-strikes[i-1]!=strikes[i+1]-strikes[i]) return null;
  try {StrategyPayoff(legs);return legs;} on ArgumentError {return null;}
}

/// IV inferred from the observed premium; no competing quote generator.
double? impliedVolatility({required double spot,required double strike,required double premium,required double years,required OptionSide side,double rate=.06}) {
  if(![spot,strike,premium,years,rate].every((v)=>v.isFinite)||spot<=0||strike<=0||years<=0||premium<=0) return null;
  final discounted=strike*math.exp(-rate*years);
  final lower=math.max(0.0,side==OptionSide.call?spot-discounted:discounted-spot);
  final upper=side==OptionSide.call?spot:discounted;
  if(premium<=lower||premium>=upper) return null;
  double lo=.01,hi=500;
  double? price(double iv)=>DerivativeAnalytics.greeks(spot:spot,strike:strike,volatilityPercent:iv,years:years,side:side,rate:rate)?.theoretical;
  final a=price(lo),b=price(hi);
  if(a==null||b==null||premium<a||premium>b) return null;
  for(var i=0;i<64;i++){final mid=(lo+hi)/2;final p=price(mid);if(p==null)return null;if(p<premium){lo=mid;}else{hi=mid;}}
  return (lo+hi)/2;
}

/// Entry charges only; exit charges and settlement policy are not predicted.
int strategyEntryFees(StrategyPayoff payoff)=>payoff.legs.fold(0,(sum,l)=>sum+OrderFill.chargesFor(l.quantity*l.premiumMinor,product:'overnight'));

/// Fixed spot/IV/time stresses are an analytical estimate, not SPAN or a hold.
class StrategyScenario {
  const StrategyScenario(this.pnlMinor,this.delta,this.gamma,this.theta,this.vega,this.rho);
  final int pnlMinor;
  final double delta,gamma,theta,vega,rho;
}
StrategyScenario? evaluateStrategy(StrategyPayoff payoff,{required double originalSpot,required double scenarioSpot,required DateTime now,required double daysForward,required double ivShift}) {
  if(![originalSpot,scenarioSpot,daysForward,ivShift].every((v)=>v.isFinite)||originalSpot<=0||scenarioSpot<=0||daysForward<0) return null;
  double value=0,delta=0,gamma=0,theta=0,vega=0,rho=0;
  for(final l in payoff.legs){
    final years=DerivativeAnalytics.years(l.contract.expiry,now);
    final remaining=math.max(0.0,years-daysForward/365);
    if(remaining==0){value+=l.payoffMinor((scenarioSpot*100).round());continue;}
    final iv=impliedVolatility(spot:originalSpot,strike:l.contract.strike,premium:l.premiumMinor/100,years:years,side:l.contract.side);
    if(iv==null||iv+ivShift<=0) return null;
    final g=DerivativeAnalytics.greeks(spot:scenarioSpot,strike:l.contract.strike,volatilityPercent:iv+ivShift,years:remaining,side:l.contract.side);
    if(g==null)return null;
    final q=l.signedQuantity;
    value+=q*(g.theoretical*100-l.premiumMinor);
    delta+=q*g.delta;gamma+=q*g.gamma;theta+=q*g.theta;vega+=q*g.vega;rho+=q*g.rho;
  }
  if(![value,delta,gamma,theta,vega,rho].every((v)=>v.isFinite))return null;
  return StrategyScenario(value.round()-strategyEntryFees(payoff),delta,gamma,theta,vega,rho);
}
