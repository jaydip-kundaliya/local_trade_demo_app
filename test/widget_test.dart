import 'package:flutter_test/flutter_test.dart';
import 'package:dashboard/src/root/presentation/widgets/dashboard_extras.dart';
void main() {
  test('demo market clock uses India time', () {
    expect(demoMarketSession(DateTime.utc(2026,12,2,3,30)), 'Pre-open');
    expect(demoMarketSession(DateTime.utc(2026,12,2,3,45)), 'Open');
    expect(demoMarketSession(DateTime.utc(2026,12,2,10)), 'Closed');
    expect(demoMarketSession(DateTime.utc(2026,12,5,5)), 'Holiday / weekend');
  });
  test('sector mapping includes source symbols', () {
    expect(sectorOf('TCS'), 'IT');
    expect(sectorOf('HDFCBANK'), 'Banking');
    expect(sectorOf('UNKNOWN'), 'Other');
  });
}
