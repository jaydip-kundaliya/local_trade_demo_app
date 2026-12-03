import 'package:flutter_test/flutter_test.dart';
import 'package:fund/src/fund_details/domain/entities/fund_details.dart';
import 'package:fund/src/fund_details/presentation/widgets/fund_insights.dart';

void main() {
  test('returns use historical closing prices and reject absent coverage', () {
    final points = [
      FundHistoryPoint(date: DateTime.utc(2026, 11, 1), value: 100),
      FundHistoryPoint(date: DateTime.utc(2026, 11, 8), value: 110),
    ];
    expect(FundPerformance.returnFor(points, 7), closeTo(10, .0001));
    expect(FundPerformance.returnFor(points, 365), isNull);
    expect(FundPerformance.returnFor([], 7), isNull);
  });
}
