/// Version 1 fictional disclosures. Amounts are in crore rupees, shares in
/// crore units. These are scenario fixtures, NOT actual company financials.
class DemoFundamentals {
  const DemoFundamentals(this.shares, this.scale, this.sector);
  final double shares, scale;
  final String sector;
  static const asOf = '2026-09-30';
  static const version = 1;
  static const catalog = <String, DemoFundamentals>{
    'RELIANCE_EQ': DemoFundamentals(1350, 120, 'Diversified'),
    'TCS_EQ': DemoFundamentals(360, 65, 'Technology'),
    'INFY_EQ': DemoFundamentals(410, 42, 'Technology'),
    'HDFCBANK_EQ': DemoFundamentals(760, 83, 'Banking'),
    'ICICIBANK_EQ': DemoFundamentals(710, 62, 'Banking'),
    'SBIN_EQ': DemoFundamentals(890, 95, 'Banking'),
    'ITC_EQ': DemoFundamentals(1250, 20, 'Consumer goods'),
    'LT_EQ': DemoFundamentals(138, 45, 'Engineering'),
    'BHARTIARTL_EQ': DemoFundamentals(590, 48, 'Telecom'),
    'AXISBANK_EQ': DemoFundamentals(310, 38, 'Banking'),
  };
  // Oldest first; eight quarters enable comparable year-over-year results.
  static const periods = ['Dec 24','Mar 25','Jun 25','Sep 25','Dec 25','Mar 26','Jun 26','Sep 26'];
  double revenue(int quarter) => scale * (800 + quarter * 35);
  double ebit(int quarter) => revenue(quarter) * .22;
  double profit(int quarter) => revenue(quarter) * .14;
  double get ttmRevenue => [4,5,6,7].fold(0.0, (sum,q) => sum + revenue(q));
  double get ttmEbit => ttmRevenue * .22;
  double get ttmProfit => ttmRevenue * .14;
  double get equity => scale * 2400;
  double get openingEquity => equity - ttmProfit + dividends;
  double get debt => scale * 900;
  double get openingDebt => debt;
  double get currentLiabilities => scale * 400;
  double get assets => equity + debt + currentLiabilities;
  double get dividends => ttmProfit * .25;
  double get openingCash => scale * 300;
  double get depreciation => ttmRevenue * .03;
  double get operatingCash => ttmProfit + depreciation;
  double get investingCash => -depreciation - scale * 100;
  double get financingCash => -dividends;
  double get closingCash => openingCash + operatingCash + investingCash + financingCash;
  double get eps => ttmProfit / shares;
  double get bookValue => equity / shares;
  double get dividendPerShare => dividends / shares;
  double? get roe => ratio(ttmProfit * 100, (openingEquity + equity) / 2);
  double? get roce => sector == 'Banking' ? null : ratio(ttmEbit * 100, (openingEquity + equity + openingDebt + debt) / 2);
  double? get debtEquity => sector == 'Banking' ? null : ratio(debt,equity);
  static double? ratio(double n, double d) => n.isFinite && d.isFinite && d > 0 ? n/d : null;
}
