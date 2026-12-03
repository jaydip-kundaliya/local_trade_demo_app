import 'dart:convert';

import 'package:flutter/services.dart';

import '../../market/trade_exchange.dart';
import '../models/price_candle_dto.dart';

/// Offline, fictional OHLCV fixture. Loaded only for the selected listing,
/// rather than decoding the entire intraday catalogue at application startup.
final class MockChartHistory {
  const MockChartHistory({required this.daily, required this.minutes});

  final List<PriceCandleDto> daily;
  final List<PriceCandleDto> minutes;

  static Future<MockChartHistory> load({
    required String fundId,
    required TradeExchange exchange,
    AssetBundle? bundle,
  }) async {
    final path = 'packages/core_data/assets/mock/chart_history/'
        '${fundId}__${exchange.code}.json';
    return decode(await (bundle ?? rootBundle).loadString(path, cache: false),
        fundId: fundId, exchange: exchange);
  }

  static MockChartHistory decode(String source, {
    required String fundId,
    required TradeExchange exchange,
  }) {
    final data = jsonDecode(source);
    if (data is! Map<String, dynamic> || data['version'] != 1 ||
        data['fundId'] != fundId || data['exchange'] != exchange.code) {
      throw const FormatException('Invalid chart history identity.');
    }
    final tick = data['tickSizeMinor'];
    final lot = data['lotSize'];
    if (tick is! int || tick <= 0 || lot is! int || lot <= 0) {
      throw const FormatException('Invalid chart history units.');
    }
    List<PriceCandleDto> rows(String name) {
      final raw = data[name];
      if (raw is! List || raw.isEmpty) {
        throw FormatException('Missing chart history: $name.');
      }
      final result = <PriceCandleDto>[];
      int? previous;
      for (final item in raw) {
        if (item is! List || item.length != 6 || item.any((v) => v is! int)) {
          throw FormatException('Malformed candle in $name.');
        }
        final values = item.cast<int>();
        final ts = values[0], o = values[1], h = values[2];
        final l = values[3], c = values[4], v = values[5];
        if ((previous != null && ts <= previous) || l <= 0 ||
            h < o || h < c || l > o || l > c || v < 0 || v % lot != 0 ||
            [o, h, l, c].any((p) => p % tick != 0)) {
          throw FormatException('Invalid OHLCV candle in $name.');
        }
        previous = ts;
        result.add(PriceCandleDto(
          startedAt: DateTime.fromMillisecondsSinceEpoch(ts * 60000, isUtc: true),
          open: o / 100, high: h / 100, low: l / 100, close: c / 100,
          volume: v,
        ));
      }
      return List.unmodifiable(result);
    }
    return MockChartHistory(daily: rows('daily'), minutes: rows('minutes'));
  }
}
