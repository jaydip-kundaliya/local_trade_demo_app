part of 'fund_live_chart.dart';

class _OhlcHeader extends StatelessWidget {
  const _OhlcHeader({required this.candle, required this.private});
  final PriceCandle? candle;
  final bool private;

  @override
  Widget build(BuildContext context) {
    if (candle == null) return const SizedBox.shrink();
    Widget cell(String label, String value) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('$label ', style: context.appTextStyles.financialCaption),
        SensitiveValueText(
          value,
          type: SensitiveValueType.currency,
          isMasked: false,
          maskedValue: '$label ${PrivacyMask.number}',
          style: context.appTextStyles.financialCaption,
        ),
      ],
    );
    return Wrap(
      spacing: AppSpacing.md,
      runSpacing: AppSpacing.xs,
      children: [
        cell('O', private ? PrivacyMask.number : FundFormat.money(candle!.open)),
        cell('H', private ? PrivacyMask.number : FundFormat.money(candle!.high)),
        cell('L', private ? PrivacyMask.number : FundFormat.money(candle!.low)),
        cell('C', private ? PrivacyMask.number : FundFormat.money(candle!.close)),
      ],
    );
  }
}

