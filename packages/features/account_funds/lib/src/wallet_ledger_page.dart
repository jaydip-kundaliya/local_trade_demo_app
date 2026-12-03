import 'package:core_data/core_data.dart';
import 'package:core_ui/core_ui.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// An event has two independent cash effects: settled and reserved.
/// A release is not a deposit.
class WalletLedgerEvent {
  WalletLedgerEvent(Map<String, Object?> row)
      : id = row['event_id'] as String,
        kind = row['kind'] as String,
        revision = row['journal_id'] as int,
        settled = row['settled_delta_paise'] as int,
        reserved = row['reserved_delta_paise'] as int,
        at = DateTime.parse(row['occurred_at_utc'] as String),
        order = row['order_id'] as String?,
        source = row['source_id'] as String?,
        settledAfter = row['settled_after_paise'] as int?,
        reservedAfter = row['reserved_after_paise'] as int?,
        availableAfter = row['available_after_paise'] as int?;
  final String id, kind;
  final String? order, source;
  final int revision, settled, reserved;
  final DateTime at;
  final int? settledAfter, reservedAfter, availableAfter;
  int get available => settled - reserved;

  static String _csv(Object? value) {
    var s = value?.toString() ?? '';
    // Guard textual identifiers against spreadsheet formula interpretation.
    if (value is String && RegExp(r'^[\s]*[=+@-]').hasMatch(s)) s = "'$s";
    return '"${s.replaceAll('"', '""')}"';
  }

  List<Object?> get fields => [revision, id, kind, at.toUtc().toIso8601String(),
    source, order, settled, reserved, available];
  static String csv(Iterable<WalletLedgerEvent> events) => [
    'revision,event_id,kind,utc,source_id,order_id,settled_delta_paise,reserved_delta_paise,available_delta_paise',
    for (final event in events) event.fields.map(_csv).join(','),
  ].join('\r\n');
}

class WalletLedgerPage extends StatefulWidget {
  const WalletLedgerPage({required this.ledger, super.key});
  final OrderBookLocalApiImpl ledger;
  @override
  State<WalletLedgerPage> createState() => _WalletLedgerPageState();
}

class _WalletLedgerPageState extends State<WalletLedgerPage> {
  final _events = <WalletLedgerEvent>[];
  final _search = TextEditingController();
  int? _cursor, _revision, _checkpoint;
  bool _busy = false;
  String? _error, _audit;
  String _kind = 'All', _period = 'All time';
  DateTimeRange? _range;
  Future<void> _chooseRange() async {
    final now = DateTime.now().toUtc().add(const Duration(hours:5, minutes:30));
    final day = DateTime(now.year,now.month,now.day);
    final range = await showDateRangePicker(context:context,firstDate:DateTime(2000),lastDate:day,initialDateRange:_range);
    if (range != null && mounted) setState(() { _range=range; _period='Custom'; });
  }
  @override
  void initState() { super.initState(); _load(reset: true); }
  @override
  void dispose() { _search.dispose(); super.dispose(); }

  Future<void> _load({bool reset = false}) async {
    if (_busy) return;
    setState(() { _busy = true; _error = null; if (reset) _audit = null; });
    try {
      final page = await widget.ledger.readFinancialEventHistory(
        afterJournalId: reset ? null : _cursor,
        throughRevision: reset ? null : _revision, limit: 50);
      final events = page.events.map(WalletLedgerEvent.new).toList();
      if (!mounted) return;
      setState(() {
        if (reset) { _events.clear(); _kind = 'All'; }
        _events.addAll(events);
        _cursor = page.nextCursor;
        _revision = page.throughRevision;
        _checkpoint = page.checkpoint;
      });
    } catch (_) {
      if (mounted) setState(() => _error = 'Unable to read committed ledger history. Retry.');
    } finally { if (mounted) setState(() => _busy = false); }
  }

  Future<void> _verify() async {
    if (_busy) return;
    setState(() { _busy = true; _audit = null; });
    try {
      await widget.ledger.verifyDatabaseIntegrity();
      final audit = await widget.ledger.readFinancialAudit();
      if (mounted) setState(() => _audit = 'Verified committed revision ${audit.revision}. No differences detected.');
    } catch (_) {
      if (mounted) setState(() => _audit = 'Integrity verification failed or is unavailable. No balances were modified.');
    } finally { if (mounted) setState(() => _busy = false); }
  }

  Widget _amount(String label, int paise) => ListTile(
    dense: true, title: Text(label), trailing: SensitiveValueText(
      '${paise < 0 ? '-' : ''}₹${(paise.abs()/100).toStringAsFixed(2)}',
      type: SensitiveValueType.currency));

  Future<void> _copy(String text) async {
    if (PrivacyModeScope.of(context)) return;
    try {
      await Clipboard.setData(ClipboardData(text: text));
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Demo ledger CSV copied')));
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Copy failed')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final private = PrivacyModeScope.of(context);
    final kinds = _events.map((e) => e.kind).toSet().toList()..sort();
    final query = private ? '' : _search.text.trim().toLowerCase();
    final now = DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30));
    final today = DateTime.utc(now.year, now.month, now.day);
    final start = _period == 'Today' ? today : today.subtract(const Duration(days: 6));
    bool within(DateTime at) {
      final ist=at.toUtc().add(const Duration(hours:5,minutes:30));
      if (_period=='All time') return true;
      if (_period=='Custom' && _range!=null) {
        final from=DateTime.utc(_range!.start.year,_range!.start.month,_range!.start.day);
        final to=DateTime.utc(_range!.end.year,_range!.end.month,_range!.end.day).add(const Duration(days:1));
        return !ist.isBefore(from) && ist.isBefore(to);
      }
      return !ist.isBefore(start) && ist.isBefore(today.add(const Duration(days:1)));
    }
    final visible = _events.where((e) => (_kind == 'All' || e.kind == _kind) &&
      within(e.at) &&
      (query.isEmpty || [e.kind, e.id, e.order ?? '', e.source ?? ''].any((s) => s.toLowerCase().contains(query)))).toList().reversed.toList();
    return Column(children: [
      const Text('Committed virtual cash events · IST filters. Holds and releases affect available cash, not settled cash.'),
      if (_checkpoint != null) Text('History after migration checkpoint $_checkpoint · revision $_revision'),
      if (_busy) const LinearProgressIndicator(),
      if (_error != null) Text(_error!),
      if (_audit != null) Text(_audit!),
      Wrap(spacing: 8, children: [
        TextButton(onPressed: _busy ? null : () => _load(reset: true), child: const Text('Refresh')),
        TextButton(onPressed: _busy ? null : _verify, child: const Text('Verify balances')),
        TextButton(onPressed: private || visible.isEmpty || _busy ? null : () => _copy(WalletLedgerEvent.csv(visible)), child: const Text('Copy loaded CSV')),
      ]),
      Wrap(spacing: 12, children: [
        DropdownButton<String>(value: _kind, items: [for (final k in ['All', ...kinds]) DropdownMenuItem(value: k, child: Text(k))], onChanged: (v) => setState(() => _kind = v ?? 'All')),
        DropdownButton<String>(value: _period, items: [for (final p in ['All time', 'Today', 'Last 7 days', if(_range!=null) 'Custom']) DropdownMenuItem(value: p, child: Text(p))], onChanged: (v) => setState(() => _period = v ?? 'All time')),
      ]),
      TextButton(onPressed:_busy?null:_chooseRange,child:const Text('Custom IST date range')),
      if (!private) TextField(controller: _search, onChanged: (_) => setState(() {}), decoration: const InputDecoration(labelText: 'Search loaded references')),
      Expanded(child: visible.isEmpty ? const Center(child: Text('No matching loaded events')) : ListView.builder(itemCount: visible.length, itemBuilder: (context, index) {
        final e = visible[index];
        return ListTile(title: Text(e.kind), subtitle: Text('${e.at.toUtc().add(const Duration(hours: 5, minutes: 30)).toIso8601String().substring(0, 16)} IST'),
          trailing: SensitiveValueText('₹${(e.available/100).toStringAsFixed(2)}', type: SensitiveValueType.currency),
          onTap: private ? null : () => showDialog<void>(context: context, builder: (ctx) => AlertDialog(title: Text(e.kind), content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text('Committed · revision ${e.revision}'),
            SensitiveValueText(e.id, maskedValue: 'Reference hidden'),
            if (e.order != null) SensitiveValueText(e.order!, maskedValue: 'Order hidden'),
            _amount('Settled cash change', e.settled), _amount('Reserved cash change', e.reserved), _amount('Available cash change', e.available),
            const Text('Balances after the entire committed revision'),
            if(e.settledAfter!=null) _amount('Settled after commit',e.settledAfter!),
            if(e.reservedAfter!=null) _amount('Reserved after commit',e.reservedAfter!),
            if(e.availableAfter!=null) _amount('Available after commit',e.availableAfter!),
          ])), actions: [if(e.kind=='deposit'||e.kind=='withdrawal') TextButton(onPressed: () async { if(PrivacyModeScope.of(context)) return; await Clipboard.setData(ClipboardData(text: 'DEMO TRANSFER RECEIPT — virtual money only\nReference: ${e.id}\nType: ${e.kind}\nUTC: ${e.at.toUtc().toIso8601String()}\nAmount paise: ${e.settled.abs()}\nCommitted revision: ${e.revision}')); },child:const Text('Copy receipt')), TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close'))])));
      })),
      if (_cursor != _revision || _revision == null) TextButton(onPressed: _busy ? null : () => _load(), child: const Text('Load more revisions')),
      const Text('Filters and CSV include loaded events only.'),
    ]);
  }
}
