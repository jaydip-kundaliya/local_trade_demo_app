part of 'fund_live_chart.dart';

class _ChartPaintFrame {
  const _ChartPaintFrame({
    required this.style,
    required this.indicator,
    required this.indicatorPeriod,
    required this.interval, required this.extraSma,required this.extraEma,required this.macdFast,required this.macdSlow,required this.macdSignal,required this.drawings,
    required this.showVolume,
    required this.drawing,
    required this.markers,
    required this.historical,
    required this.historicalStart,
    required this.active,
    required this.latestLtpMinor,
    required this.direction,
    required this.followLive,
    required this.pan,
    required this.zoom,
    required this.inspectedIndex,
    required this.private,
    required this.isIntraday,
    required this.up,
    required this.down,
    required this.grid,
    required this.axis,
    required this.lastPrice,
    required this.axisStyle,
  });

  final ChartStyle style;
  final ChartIndicator indicator;
  final int? indicatorPeriod;
  final int interval;
  final bool extraSma,extraEma;
  final int macdFast,macdSlow,macdSignal;
  final List<ChartDrawing> drawings;
  final bool showVolume;
  final int? drawing;
  final List<({DateTime time,bool buy,int price})> markers;
  final List<PriceCandle> historical;
  final int historicalStart;
  final PriceCandle? active;
  final int? latestLtpMinor;
  final LivePriceDirection direction;
  final bool followLive;
  final double pan;
  final double zoom;
  final int? inspectedIndex;
  final bool private;
  final bool isIntraday;
  final Color up;
  final Color down;
  final Color grid;
  final Color axis;
  final Color lastPrice;
  final TextStyle axisStyle;

  int get historicalCount => math.max(0, historical.length - historicalStart);
  int get length => historicalCount + (active == null ? 0 : 1);

  PriceCandle at(int index) {
    if (index < historicalCount) return historical[historicalStart + index];
    return active!;
  }

  bool samePaint(_ChartPaintFrame other) =>
      style == other.style && indicator == other.indicator && indicatorPeriod == other.indicatorPeriod && showVolume == other.showVolume && drawing == other.drawing &&
      interval==other.interval && extraSma==other.extraSma && extraEma==other.extraEma && macdFast==other.macdFast && macdSlow==other.macdSlow && macdSignal==other.macdSignal && listEquals(drawings,other.drawings) &&
      listEquals(markers, other.markers) &&
      listEquals(historical, other.historical) &&
      historicalStart == other.historicalStart &&
      active == other.active &&
      latestLtpMinor == other.latestLtpMinor &&
      direction == other.direction &&
      followLive == other.followLive &&
      pan == other.pan &&
      zoom == other.zoom &&
      inspectedIndex == other.inspectedIndex &&
      private == other.private &&
      isIntraday == other.isIntraday &&
      up == other.up &&
      down == other.down &&
      grid == other.grid &&
      axis == other.axis &&
      lastPrice == other.lastPrice;
}

