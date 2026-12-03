import 'dart:math' as math;
import 'option_chain.dart';

/// European Black-Scholes, no dividends, annual continuously compounded rate.
/// Theta is per calendar day; vega and rho are per percentage point.
abstract final class DerivativeAnalytics {
  static double cdf(double x) {
    final z = x.abs();
    final t = 1 / (1 + .2316419 * z);
    final p = 1 - density(z) * t * (.319381530 + t * (-.356563782 + t * (1.781477937 + t * (-1.821255978 + t * 1.330274429))));
    return x < 0 ? 1 - p : p;
  }
  static double density(double x) => math.exp(-x*x/2)/math.sqrt(2*math.pi);
  static DateTime expiryInstant(DateTime expiry) => DateTime.utc(expiry.year, expiry.month, expiry.day, 10);
  static double years(DateTime expiry, DateTime now) => math.max(0.0, expiryInstant(expiry).difference(now.toUtc()).inMilliseconds / (365*86400000));
  static OptionGreeks? greeks({required double spot, required double strike, required double volatilityPercent, required double years, required OptionSide side, double rate = .06}) {
    if (![spot,strike,volatilityPercent,years,rate].every((v)=>v.isFinite) || spot<=0 || strike<=0 || volatilityPercent<=0 || years<=0) return null;
    final sigma=volatilityPercent/100, root=math.sqrt(years);
    final d1=(math.log(spot/strike)+(rate+sigma*sigma/2)*years)/(sigma*root);
    final d2=d1-sigma*root;
    final discount=math.exp(-rate*years), pdf=density(d1);
    final call=side==OptionSide.call;
    final delta=call?cdf(d1):cdf(d1)-1;
    final gamma=pdf/(spot*sigma*root);
    final vega=spot*pdf*root/100;
    final common=-spot*pdf*sigma/(2*root);
    final theta=(call?common-rate*strike*discount*cdf(d2):common+rate*strike*discount*cdf(-d2))/365;
    final rho=(call?strike*years*discount*cdf(d2):-strike*years*discount*cdf(-d2))/100;
    final theoretical=call?spot*cdf(d1)-strike*discount*cdf(d2):strike*discount*cdf(-d2)-spot*cdf(-d1);
    if (![delta,gamma,vega,theta,rho,theoretical].every((v)=>v.isFinite)) return null;
    return OptionGreeks(delta,gamma,theta,vega,rho,math.max(0.0,theoretical));
  }
  /// Max pain over listed strikes only. OI must be complete for the given chain.
  static int? maxPain(Iterable<({OptionContract contract,int? oi})> observations) {
    final rows=observations.toList();
    if (rows.isEmpty || rows.any((r)=>r.oi==null || r.oi!<0) || !rows.any((r)=>r.oi!>0)) return null;
    final strikes=rows.map((r)=>r.contract.strikeMinor).toSet().toList()..sort();
    int? best; int? loss;
    for(final strike in strikes){
      final total=rows.fold<int>(0,(sum,r)=>sum+ r.oi!*OptionChainAssembler.intrinsicMinor(side:r.contract.side,strikeMinor:r.contract.strikeMinor,spotMinor:strike));
      if(loss==null||total<loss){loss=total;best=strike;}
    }
    return best;
  }
}
class OptionGreeks {
  const OptionGreeks(this.delta,this.gamma,this.theta,this.vega,this.rho,this.theoretical);
  final double delta,gamma,theta,vega,rho,theoretical;
}

/// Premium and payoff in integer paise. Single underlying and expiry only.
class StrategyLeg {
  StrategyLeg({required this.contract,required this.buy,required this.lots,required this.premiumMinor}) {
    if(lots<1||lots>100||contract.lotSize<1||premiumMinor<0||contract.strikeMinor<=0) throw ArgumentError('Invalid strategy leg');
  }
  final OptionContract contract;
  final bool buy;
  final int lots,premiumMinor;
  int get quantity=>lots*contract.lotSize;
  int get signedQuantity=>buy?quantity:-quantity;
  int get debitMinor=>signedQuantity*premiumMinor;
  int payoffMinor(int spotMinor)=>signedQuantity*(OptionChainAssembler.intrinsicMinor(side:contract.side,strikeMinor:contract.strikeMinor,spotMinor:spotMinor)-premiumMinor);
}
class StrategyPayoff {
  StrategyPayoff(Iterable<StrategyLeg> input):legs=List.unmodifiable(input){
    if(legs.isEmpty||legs.length>8) throw ArgumentError('Select 1–8 legs');
    final first=legs.first.contract;
    if(legs.any((l)=>l.contract.underlyingSymbol!=first.underlyingSymbol||l.contract.exchange!=first.exchange||!OptionChainAssembler.sameDay(l.contract.expiry,first.expiry))) throw ArgumentError('Legs must share underlying, exchange and expiry');
  }
  final List<StrategyLeg> legs;
  int get netDebitMinor=>legs.fold(0,(s,l)=>s+l.debitMinor);
  int payoffMinor(int spotMinor){if(spotMinor<0)throw ArgumentError('Negative spot');return legs.fold(0,(s,l)=>s+l.payoffMinor(spotMinor));}
  List<int> get knots=>[0,...(legs.map((l)=>l.contract.strikeMinor).toSet().toList()..sort())];
  int get tailSlope=>legs.where((l)=>l.contract.side==OptionSide.call).fold(0,(s,l)=>s+l.signedQuantity);
  int? get maxProfitMinor=>tailSlope>0?null:knots.map(payoffMinor).reduce(math.max);
  int? get maxLossMinor=>tailSlope<0?null:math.max(0,-knots.map(payoffMinor).reduce(math.min));
  /// Isolated roots; a zero-payoff interval is separately reported.
  List<double> get breakevensMinor {
    final k=knots; final roots=<double>{};
    for(var i=0;i<k.length;i++){
      final a=k[i],ya=payoffMinor(a);
      if(ya==0)roots.add(a.toDouble());
      if(i+1<k.length){final b=k[i+1],yb=payoffMinor(b);if(ya*yb<0)roots.add(a-ya*(b-a)/(yb-ya));}
    }
    if(tailSlope!=0){final r=k.last-payoffMinor(k.last)/tailSlope;if(r>k.last)roots.add(r);}
    return roots.toList()..sort();
  }
  bool get hasZeroInterval {final k=knots;for(var i=1;i<k.length;i++){if(payoffMinor(k[i-1])==0&&payoffMinor(k[i])==0)return true;}return tailSlope==0&&payoffMinor(k.last)==0;}
  /// Only a gross long premium estimate, not a broker margin calculation.
  int? get fullCashRequirementMinor=>legs.any((l)=>!l.buy)?null:netDebitMinor;
}
