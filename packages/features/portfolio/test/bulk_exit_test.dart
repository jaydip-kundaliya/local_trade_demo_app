import 'dart:convert';
import 'dart:io';

import 'package:core_data/core_data.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio/src/domain/bulk_exit.dart';
import 'package:portfolio/src/domain/portfolio_snapshot.dart';
import 'portfolio_snapshot_test.dart' show scopedOrder;

void main() {
  final now = DateTime.utc(2026, 12, 2, 6);
  test('bulk exit uses shared capacity and rejects stale reviewed inventory', () {
    final raw = jsonDecode(File('../../foundation/core_data/assets/mock/trading_mock_dataset.json').readAsStringSync()) as Map<String, dynamic>;
    final fund = FundDto.fromJson(Map<String,dynamic>.from((raw['funds'] as List).first as Map)..['id']='f');
    final listed = fund.withListings([FundExchangeListingDto(fundId: fund.id,
      exchange: TradeExchange.nse, ltp: fund.ltp, previousClose: fund.previousClose,
      open: fund.open, high: fund.high, low: fund.low, volume: fund.volume, tickSize: fund.tickSize)]);
    final orders = [scopedOrder('entry','delivery','buy',250,100,now.subtract(const Duration(minutes:1)))];
    final line = PortfolioSnapshot.build(orders,[listed],now).lines.single;
    final selection = BulkExitSelection(line);
    final tick = LivePriceTick(instrumentId:line.key,symbol:fund.symbol,
      ltpMinor:(fund.ltp*100).round(),previousLtpMinor:(fund.ltp*100).round(),
      previousCloseMinor:(fund.previousClose*100).round(),changeMinor:0,
      changePercent:0,direction:LivePriceDirection.flat,timestamp:now,sequence:1);
    final (next, result) = BulkExit.plan(orders,[selection],{'f':listed},{line.key:tick},now);
    expect(result.single.executed,100);
    expect(PositionInventory.replay(next).positions[line.identity]!.quantity,150);
    final (retry, outcome) = BulkExit.plan(next,[selection],{'f':listed},{line.key:tick},now);
    expect(retry.length,next.length);
    expect(outcome.single.executed,0);
    final (_, stale) = BulkExit.plan(orders,[selection],{'f':listed},{line.key:tick},now.add(const Duration(seconds:11)));
    expect(stale.single.executed,0);
  });
}
