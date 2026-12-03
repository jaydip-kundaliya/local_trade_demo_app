part of 'fund_sections.dart';

class _Margin extends StatelessWidget {
  const _Margin({required this.details});
  final FundMarginDetails details;
  @override
  Widget build(BuildContext context) => _DataSection(
    title: 'MARGIN',
    rows: [
      if (details.delivery != null) ('Delivery', _money(details.delivery)),
      if (details.intraday != null) ('Intraday', _money(details.intraday)),
      if (details.overnight != null) ('Overnight', _money(details.overnight)),
      if (details.span != null) ('SPAN', _money(details.span)),
      if (details.exposure != null) ('Exposure', _money(details.exposure)),
    ],
  );
}

class _Collateral extends StatelessWidget {
  const _Collateral({required this.details});
  final FundCollateralDetails details;
  @override
  Widget build(BuildContext context) => _DataSection(
    title: 'COLLATERAL',
    rows: [
      ('Eligible', details.isEligible ? 'Yes' : 'No'),
      ('Haircut', '${details.haircutPercent.toStringAsFixed(1)}%'),
      ('Eligible Value', _money(details.eligibleValue)),
      ('Post Haircut', _money(details.postHaircutValue)),
    ],
  );
}

class _RecentActivity extends StatelessWidget {
  const _RecentActivity({required this.activities});
  final List<FundActivity> activities;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const AppSectionHeader(title: 'RECENT ACTIVITY'),
      const SizedBox(height: AppSpacing.sm),
      if (activities.isEmpty)
        Text(
          'No recent activity',
          style: context.textTheme.bodyMedium?.copyWith(
            color: context.appColors.textSecondary,
          ),
        ),
      for (final activity in activities) ...[
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(activity.title),
          subtitle: Text(
            PrivacyModeScope.of(context) && activity.type != 'watchlist'
                ? 'Trading values hidden\n${_dateTime(activity.timestamp)}'
                : '${activity.description}\n${_dateTime(activity.timestamp)}',
          ),
          isThreeLine: true,
          leading: Icon(
            activity.type == 'watchlist'
                ? Icons.bookmark_outline
                : Icons.receipt_long_outlined,
          ),
        ),
        const AppDivider(),
      ],
    ],
  );
}

class _DataSection extends StatelessWidget {
  const _DataSection({required this.title, required this.rows});
  final String title;
  final List<(String, String)> rows;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      AppSectionHeader(title: title),
      const SizedBox(height: AppSpacing.sm),
      _TableRows(rows: rows),
    ],
  );
}

class _TableRows extends StatelessWidget {
  const _TableRows({required this.rows});
  final List<(String, String)> rows;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      for (var index = 0; index < rows.length; index++) ...[
        _ValueRow(label: rows[index].$1, value: rows[index].$2),
        if (index < rows.length - 1) const AppDivider(),
      ],
    ],
  );
}

class _ValueRow extends StatelessWidget {
  const _ValueRow({required this.label, required this.value});
  final String label;
  final String value;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
    child: Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: context.textTheme.bodyMedium?.copyWith(
              color: context.appColors.textSecondary,
            ),
          ),
        ),
        const SizedBox(width: AppSpacing.md),
        Flexible(
          child: _structuralValueLabels.contains(label)
              ? Text(
                  value,
                  textAlign: TextAlign.end,
                  style: context.appTextStyles.tableValue,
                )
              : SensitiveValueText(
                  value,
                  textAlign: TextAlign.end,
                  style: context.appTextStyles.tableValue,
                  isMasked: false,
                  type: value.contains('%')
                      ? SensitiveValueType.percentage
                      : value.contains('₹') || value.contains('â‚¹')
                      ? SensitiveValueType.currency
                      : SensitiveValueType.number,
                ),
        ),
      ],
    ),
  );
}

const _structuralValueLabels = <String>{
  'Expiry',
  'Underlying',
  'Option Type',
  'Eligible',
};

String _money(num? value) => FundFormat.money(value);
String _integer(int? value) => FundFormat.integer(value);

String _compact(int value) => value >= 1000000
    ? '${(value / 1000000).toStringAsFixed(2)}M'
    : value >= 1000
    ? '${(value / 1000).toStringAsFixed(1)}K'
    : '$value';
String _date(DateTime? date) => date == null
    ? '—'
    : '${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year}';
String _dateTime(DateTime value) =>
    '${_date(value)} · ${value.hour.toString().padLeft(2, '0')}:${value.minute.toString().padLeft(2, '0')}';
