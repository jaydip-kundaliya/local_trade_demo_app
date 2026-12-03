import 'dart:convert';
import 'package:core_data/core_data.dart';
import '../domain/report.dart';

class ReportsRepository {
  ReportsRepository(this.store, this.wallet, this.storage, {this.ledger});
  final OrderBookLocalApiImpl? ledger;
  final OrderStore store;
  final AccountFundsLocalApi wallet;
  final KeyValueStorage storage;
  static const journalKey = 'reports.journal.v1';
  Future<({List<ReportFill> fills, AccountFundsStorageDto wallet, Map<String,String> notes, List<Map<String,Object?>> history})> load() async {
    late List<OrderDto> orders;
    late AccountFundsStorageDto balance;
    await store.mutate((current) async { orders = current; balance = await wallet.read(); return current; });
    final raw = await storage.getString(journalKey);
    final notes = raw == null ? <String,String>{} : Map<String,String>.from(jsonDecode(raw) as Map);
    final history = await ledger?.readPortfolioCloseHistory() ?? const <Map<String,Object?>>[];
    return (fills: replayReports(orders), wallet: balance, notes: notes, history: history);
  }
  Future<void> saveNotes(Map<String,String> notes) => storage.setString(journalKey,jsonEncode(notes));
}
