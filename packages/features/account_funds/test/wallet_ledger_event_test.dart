import 'package:account_funds/src/wallet_ledger_page.dart';
import 'package:flutter_test/flutter_test.dart';

WalletLedgerEvent event(String kind, int settled, int reserved) => WalletLedgerEvent({
  'event_id': '=demo,reference', 'kind': kind, 'journal_id': 2,
  'settled_delta_paise': settled, 'reserved_delta_paise': reserved,
  'occurred_at_utc': '2026-12-03T10:00:00Z', 'order_id': 'order-1',
  'source_id': 'source-1',
});
void main() {
  test('release increases available cash without crediting settled cash', () {
    final e = event('release', 0, -500);
    expect(e.available, 500);
    expect(e.settled, 0);
  });
  test('reservation reduces available cash without changing settled cash', () {
    expect(event('reserve', 0, 500).available, -500);
  });
  test('CSV distinguishes signed amounts and escapes identifiers', () {
    final csv = WalletLedgerEvent.csv([event('release', 0, -500)]);
    expect(csv, contains("\"'=demo,reference\""));
    expect(csv, contains('"0","-500","500"'));
  });
}
