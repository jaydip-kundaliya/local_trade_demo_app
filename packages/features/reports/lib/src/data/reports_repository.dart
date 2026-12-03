import 'dart:convert';
import 'package:core_data/core_data.dart';
import '../domain/report.dart';

class ReportsRepository {
  ReportsRepository(this.store, this.wallet, this.storage);
  final OrderStore store;
  final AccountFundsLocalApi wallet;
  final KeyValueStorage storage;
  static const journalKey = 'reports.journal.v1';
  Future<({List<ReportFill> fills, AccountFundsStorageDto wallet, Map<String,String> notes})> load() async {
    late List<OrderDto> orders;
    late AccountFundsStorageDto balance;
    await store.mutate((current) async { orders = current; balance = await wallet.read(); return current; });
    final raw = await storage.getString(journalKey);
    final notes = raw == null ? <String,String>{} : Map<String,String>.from(jsonDecode(raw) as Map);
    return (fills: replayReports(orders), wallet: balance, notes: notes);
  }
  Future<void> saveNotes(Map<String,String> notes) => storage.setString(journalKey,jsonEncode(notes));
}
