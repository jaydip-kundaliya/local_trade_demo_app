/// Local simulation rules, not an exchange calendar or a real liquidity model.
abstract final class DemoMarketRules {
  static const alwaysOpen = bool.fromEnvironment('LOCAL_TRADE_ALWAYS_OPEN', defaultValue: false);
  static DateTime ist(DateTime time) => time.toUtc().add(const Duration(hours: 5, minutes: 30));
  static bool isOpen(DateTime time) {
    if (alwaysOpen) return true;
    final local = ist(time);
    final minute = local.hour * 60 + local.minute;
    return local.weekday <= DateTime.friday && minute >= 555 && minute < 930;
  }
  static DateTime sessionClose(DateTime createdAt) {
    final local = ist(createdAt);
    var close = DateTime.utc(local.year, local.month, local.day, 15,30);
    if (!local.isBefore(close)) close = close.add(const Duration(days: 1));
    while (close.weekday > DateTime.friday) { close = close.add(const Duration(days: 1)); }
    return close.subtract(const Duration(hours: 5, minutes: 30));
  }
  static int capacity({required int lotSize, required bool derivative}) => derivative ? lotSize * 2 : 100;
  static double marketPrice(double quote, double tickSize, String side) {
    if (tickSize <= 0 || !tickSize.isFinite) return quote;
    final units = (quote / tickSize).round();
    final slipped = side == 'buy' ? units + 1 : units > 1 ? units - 1 : units;
    return ((slipped * tickSize) * 100).round() / 100;
  }
}
