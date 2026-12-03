import 'package:flutter_test/flutter_test.dart';
import 'package:fund/src/fund_details/domain/entities/derivative_analytics.dart';
import 'package:fund/src/fund_details/domain/entities/option_chain.dart';
import 'package:fund/src/fund_details/domain/entities/strategy_scenarios.dart';
import 'package:fund/src/fund_details/domain/entities/option_observation_history.dart';
import 'derivative_analytics_test.dart' show contract, leg;

void main(){
  test('IV round trip and no arbitrage boundaries',(){
    for(final side in OptionSide.values){
      final price=DerivativeAnalytics.greeks(spot:100,strike:100,volatilityPercent:25,years:.5,side:side)!.theoretical;
      expect(impliedVolatility(spot:100,strike:100,premium:price,years:.5,side:side),closeTo(25,.00001));
    }
    expect(impliedVolatility(spot:100,strike:100,premium:101,years:1,side:OptionSide.call),isNull);
    expect(impliedVolatility(spot:100,strike:80,premium:1,years:1,side:OptionSide.call),isNull);
  });
  test('presets only select listed contracts and preserve ratios',(){
    final chain=[for(final k in [8000,9000,10000,11000,12000])for(final s in OptionSide.values)contract(k,s)];
    final premiums={for(final c in chain)c.marketKey:500};
    for(final p in StrategyPreset.values){expect(buildStrategyPreset(p,chain,premiums,10000),isNotNull);}
    final butterfly=buildStrategyPreset(StrategyPreset.butterfly,chain,premiums,10000)!;
    expect(butterfly.map((l)=>l.signedQuantity),[50,-100,50]);
    expect(buildStrategyPreset(StrategyPreset.ironCondor,chain.take(2).toList(),premiums,10000),isNull);
  });
  test('expired scenario equals gross expiry payoff less entry fees',(){
    final payoff=StrategyPayoff([leg(10000,OptionSide.call,true,500)]);
    final result=evaluateStrategy(payoff,originalSpot:100,scenarioSpot:110,now:DateTime.utc(2027,1,28,11),daysForward:0,ivShift:0)!;
    expect(result.pnlMinor,payoff.payoffMinor(11000)-strategyEntryFees(payoff));
  });
  test('prior session refuses to bridge a missing trading day',(){
    final samples=[OptionObservation(DateTime.utc(2026,12,1,9),100,20)];
    expect(OptionObservationHistory.priorSession(samples,DateTime.utc(2026,12,2,8))?.oi,100);
    expect(OptionObservationHistory.priorSession(samples,DateTime.utc(2026,12,3,8)),isNull);
  });
}
