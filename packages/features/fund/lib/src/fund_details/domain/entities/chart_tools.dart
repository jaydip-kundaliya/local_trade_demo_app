import 'price_candle.dart';

enum ChartDrawingKind { horizontal, vertical, trend, rectangle, fibonacci }

/// Prices are integer paise, timestamps are UTC instants, never screen pixels.
final class ChartAnchor {
  const ChartAnchor(this.time, this.price);
  final DateTime time;
  final int price;
  Map<String, Object> toJson() => {'time': time.millisecondsSinceEpoch, 'price': price};
  factory ChartAnchor.fromJson(Map<String, dynamic> json) {
    final price = json['price'] as int;
    if (price <= 0) throw const FormatException('Invalid drawing price');
    return ChartAnchor(DateTime.fromMillisecondsSinceEpoch(json['time'] as int, isUtc: true), price);
  }
}

final class ChartDrawing {
  const ChartDrawing(this.kind, this.first, this.second);
  final ChartDrawingKind kind;
  final ChartAnchor first;
  final ChartAnchor second;
  Map<String, Object> toJson() => {'kind': kind.name, 'first': first.toJson(), 'second': second.toJson()};
  factory ChartDrawing.fromJson(Map<String, dynamic> json) => ChartDrawing(
    ChartDrawingKind.values.byName(json['kind'] as String),
    ChartAnchor.fromJson(Map<String,dynamic>.from(json['first'] as Map)),
    ChartAnchor.fromJson(Map<String,dynamic>.from(json['second'] as Map)),
  );
  static const fibLevels = <double>[0, .236, .382, .5, .618, .786, 1];
}

/// Aligns exact timestamps (or IST session dates for daily bars). No forward fill.
abstract final class ChartComparison {
  static List<List<double?>> normalize(List<PriceCandle> primary,
      List<List<PriceCandle>> comparisons, {required bool intraday}) {
    int key(PriceCandle c) => (intraday ? c.startedAt : ChartMarketClock.sessionDate(c.startedAt)).millisecondsSinceEpoch;
    final maps = [for (final series in [primary, ...comparisons])
      {for (final c in series) if (c.closeMinor > 0) key(c): c.closeMinor}];
    int? baseIndex;
    for (var i=0; i<primary.length; i++) {
      if (maps.every((m) => m.containsKey(key(primary[i])))) { baseIndex=i; break; }
    }
    if (baseIndex == null) return [for (final _ in maps) List<double?>.filled(primary.length, null)];
    final baseKey=key(primary[baseIndex]);
    return [for (final m in maps) List<double?>.generate(primary.length, (i) {
      final value=m[key(primary[i])];
      return i < baseIndex! || value == null ? null : (value/m[baseKey]!-1)*100;
    })];
  }
}
