import 'package:core_data/core_data.dart';
import 'package:core_ui/core_ui.dart';
import 'package:get_it/get_it.dart';
import 'package:material_ui/material_ui.dart';

import 'order_book_format.dart';

typedef _EventPage = ({int checkpoint, int nextCursor, int throughRevision,
    List<Map<String, Object?>> events});

/// Local read-only history. Never attempts repair or resets financial data.
class FinancialAuditSheet extends StatefulWidget {
  const FinancialAuditSheet({super.key});

  @override
  State<FinancialAuditSheet> createState() => _FinancialAuditSheetState();
}

class _FinancialAuditSheetState extends State<FinancialAuditSheet> {
  final _api = GetIt.instance<OrderBookLocalApi>() as OrderBookLocalApiImpl;
  _EventPage? _page;
  ProductPositionAudit? _productAudit;
  DateTime? _productAuditAt;
  bool _busy = true;
  bool _error = false;
  bool _verified = false;

  @override
  void initState() {
    super.initState();
    _load(first: true);
  }

  Future<void> _load({required bool first}) async {
    setState(() { _busy = true; _error = false; });
    try {
      if (first) {
        await _api.verifyDatabaseIntegrity();
      }
      var productAudit = _productAudit;
      var productAuditAt = _productAuditAt;
      if (first) {
        // Diagnostic failure must not hide the existing event history.
        try {
          productAudit = await ProductPositionAudit.read(_api);
          productAuditAt = DateTime.now();
        } catch (_) {
          productAudit = null;
          productAuditAt = null;
        }
      }
      final next = await _api.readFinancialEventHistory(
        afterJournalId: first ? null : _page?.nextCursor,
        throughRevision: first ? null : _page?.throughRevision,
        limit: 20,
      );
      if (!mounted) return;
      setState(() { _page = next; _productAudit = productAudit; _productAuditAt = productAuditAt; _verified = true; _busy = false; });
    } catch (_) {
      if (!mounted) return;
      setState(() { _error = true; _busy = false; _verified = false; });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (PrivacyModeScope.of(context)) {
      return const SafeArea(child: Padding(padding: AppSpacing.screenPadding,
        child: Text('Financial audit is unavailable in privacy mode.')));
    }
    final page = _page;
    return FractionallySizedBox(heightFactor: .86, child: SafeArea(child: Padding(
      padding: AppSpacing.screenPadding,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        AppSectionHeader(title: 'Financial audit', trailing: IconButton(
          tooltip: 'Close', onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close))),
        const SizedBox(height: AppSpacing.md),
        const Text('Simulated account. Events are shown after the migration checkpoint; older history remains in the original records.'),
        const SizedBox(height: AppSpacing.sm),
        if (_verified && !_error) const Text('Integrity and replay verification passed at refresh.'),
        if (_verified && !_error && !_busy)
          Text(_productAudit == null || _productAuditAt == null
              ? 'Product inventory diagnostic unavailable.'
              : 'Read-only inventory at refresh: '
                '${_productAudit!.positions.length} candidates, '
                '${_productAudit!.conflictingMarkets.length} unresolved markets, '
                '${_productAudit!.cutoffCandidates(_productAuditAt!).length} cutoff candidates, '
                '${_productAudit!.potentiallyConflictingOrderIds(_productAuditAt!).length} potentially conflicting orders.'),
        if (_busy) const LinearProgressIndicator(),
        if (_error) AppCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Unable to verify or read financial records. No records were reset.'),
          TextButton(onPressed: _busy ? null : () => _load(first: true), child: const Text('Retry verification')),
        ])),
        if (!_error && page != null) ...[
          Text('Checkpoint ${page.checkpoint} · Through revision ${page.throughRevision}'),
          const SizedBox(height: AppSpacing.sm),
          Expanded(child: page.events.isEmpty
            ? const Center(child: Text('No recorded events in this range.'))
            : ListView.separated(itemCount: page.events.length,
                separatorBuilder: (_, _) => const SizedBox(height: AppSpacing.sm),
                itemBuilder: (_, index) {
                  final e = page.events[index];
                  final time = DateTime.tryParse(e['occurred_at_utc'] as String? ?? '');
                  return AppCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text((e['kind'] as String).replaceAll('_', ' '), style: context.appTextStyles.cardTitle),
                    Text('Revision ${e['journal_id']} · ${time == null ? 'Time unavailable' : timeLabel(time)}'),
                    Text('Settled cash change', style: context.appTextStyles.bodySecondary),
                    SensitiveValueText(cash((e['settled_delta_paise'] as int) / 100), type: SensitiveValueType.currency),
                    Text('Reserved cash change', style: context.appTextStyles.bodySecondary),
                    SensitiveValueText(cash((e['reserved_delta_paise'] as int) / 100), type: SensitiveValueType.currency),
                  ]));
                })),
          Row(children: [
            TextButton(onPressed: _busy ? null : () => _load(first: true), child: const Text('Refresh')),
            const Spacer(),
            TextButton(onPressed: _busy || page.nextCursor >= page.throughRevision ? null : () => _load(first: false), child: const Text('Next page')),
          ]),
        ] else const Spacer(),
      ]),
    )));
  }
}
