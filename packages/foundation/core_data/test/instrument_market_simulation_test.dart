import 'dart:io';
import 'dart:math';
import 'package:core_data/core_data.dart';
import 'package:core_data/src/trading/parsing/trading_dataset_parser.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final funds = TradingDatasetParser.parse(File('assets/mock/trading_mock_dataset.json').readAsStringSync()).funds;
  final fund = funds.firstWhere((f) => f.instrumentType == 'OPTION' && f.expiryDate!.year == 2027);
  final at = DateTime.utc(2026,12,2,5);
  final step = (fund.tickSize * 100).round();
  LivePriceTick tick(int sequence, int price) => LivePriceTick(instrumentId: fund.id, symbol:fund.symbol, ltpMinor:price, previousLtpMinor:price, previousCloseMinor:(fund.previousClose*100).round(), changeMinor:0, changePercent:0, direction:LivePriceDirection.flat, timestamp:at.add(Duration(seconds:sequence)),sequence:sequence);
  test('five levels, positive spread, tick and lot alignment, deduplication', () {
    final simulation = InstrumentMarketSimulation(random:Random(42));
    InstrumentMarketSnapshot? previous;
    for(var i=1;i<=100;i++) {
      final event = tick(i,step*100);
      final next = simulation.advance(fund,event,previous)!;
      expect(next.bids.length,5); expect(next.asks.length,5);
      expect(next.spread,greaterThan(0));
      for(final level in [...next.bids,...next.asks]) {
        expect((level.price*100).round()%step,0);
        expect(level.quantity%fund.lotSize,0);
        expect(level.quantity,greaterThanOrEqualTo(0));
        expect(level.orderCount,greaterThanOrEqualTo(0));
      }
      if(previous!=null) {
        expect(next.volume,greaterThanOrEqualTo(previous.volume));
        expect(next.high,greaterThanOrEqualTo(previous.high));
        expect(next.low,lessThanOrEqualTo(previous.low));
        expect(next.open,previous.open);
      }
      expect(simulation.advance(fund,event,next),same(next));
      previous=next;
    }
  });
  test('equity circuit boundary empties out-of-band depth levels', () {
    final equity = funds.firstWhere((f) => f.instrumentType == 'EQUITY');
    final band = DemoMarketRules.equityCircuitBand(equity.previousClose, equity.tickSize)!;
    final simulation = InstrumentMarketSimulation(random: Random(2));
    LivePriceTick quote(int price, int sequence) => LivePriceTick(
      instrumentId: equity.id, symbol: equity.symbol, ltpMinor: price,
      previousLtpMinor: price, previousCloseMinor: (equity.previousClose * 100).round(),
      changeMinor: 0, changePercent: 0, direction: LivePriceDirection.flat,
      timestamp: at.add(Duration(seconds: sequence)), sequence: sequence);
    final top = simulation.advance(equity, quote(band.$2, 1), null)!;
    expect(top.asks.length, 5);
    for (final level in [...top.bids, ...top.asks].where((l) => l.quantity > 0)) {
      expect((level.price * 100).round(), inInclusiveRange(band.$1, band.$2));
    }
    final invalid = quote(band.$2 + (equity.tickSize * 100).round(), 2);
    expect(simulation.advance(equity, invalid, top), same(top));
  });
  test('low price retains five empty bid slots without invalid quantity', () {
    final next=InstrumentMarketSimulation(random:Random(1)).advance(fund,tick(1,step),null)!;
    expect(next.bids.length,5); expect(next.totalBidQuantity,0); expect(next.spread,isNull);
    expect(next.asks.every((x)=>x.price>0),isTrue);
  });
}
