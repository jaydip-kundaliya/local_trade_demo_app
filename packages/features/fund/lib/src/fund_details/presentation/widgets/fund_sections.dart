import 'dart:math' as math;

import 'package:core_ui/core_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'package:core_data/core_data.dart';

import '../../domain/entities/fund_details.dart';
import '../bloc/fund_details_bloc.dart';
import '../bloc/fund_details_event.dart';
import '../bloc/fund_details_state.dart';
import 'chart/fund_live_chart.dart';
import 'company_details_section.dart';
import 'derivatives/option_chain_section.dart';
import 'fund_format.dart';
import 'fund_insights.dart';
import 'fund_disclosures.dart';

part 'fund_instrument_header.dart';
part 'fund_market_depth_widgets.dart';
part 'fund_supporting_sections.dart';

class FundLoadedSections extends StatelessWidget {
  const FundLoadedSections({
    required this.state,
    required this.onBuy,
    required this.onSell,
    required this.onOpenFund,
    required this.onViewRelated,
    super.key,
  });
  final FundDetailsState state;
  final VoidCallback onBuy;
  final VoidCallback onSell;
  final VoidCallback onViewRelated;
  final void Function(String fundId, TradeExchange exchange) onOpenFund;

  @override
  Widget build(BuildContext context) {
    final fund = state.fund!;
    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: ColoredBox(
            key: const Key('fund-instrument-sticky-header'),
            color: context.appColors.surface,
            child: _FundContentWidth(
              child: _InstrumentHeader(fund: fund, state: state),
            ),
          ),
        ),
        SliverToBoxAdapter(
          child: _FundContentWidth(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SizedBox(height: AppSpacing.lg),
                _SectionCard(child: FundLiveChart(onBuy: onBuy, onSell: onSell)),
                const SizedBox(height: AppSpacing.lg),
                _SectionCard(child: _LiveMarketDepth(fund: fund)),
                const SizedBox(height: AppSpacing.lg),
                _SectionCard(child: _MarketStats(fund: fund)),
                const SizedBox(height: AppSpacing.lg),
                FundRangeAndPerformance(fund: fund),
                if (fund.instrumentType == FundInstrumentType.equity) ...[
                  const SizedBox(height: AppSpacing.lg),
                  FundFundamentals(fund: fund),
                ],
                if (fund.instrumentType == FundInstrumentType.future) ...[
                  const SizedBox(height: AppSpacing.lg),
                  _SectionCard(child: FutureContractDetails(fund: fund)),
                ],
                if (fund.instrumentType == FundInstrumentType.option) ...[
                  const SizedBox(height: AppSpacing.lg),
                  _SectionCard(child: OptionContractDetails(fund: fund)),
                ],
                if (fund.instrumentType == FundInstrumentType.equity) ...[
                  const SizedBox(height: AppSpacing.lg),
                  _SectionCard(
                    child: EquityDerivativesSection(
                      fund: fund,
                      onOpenFund: onOpenFund,
                    ),
                  ),
                ],
                if (fund.instrumentType != FundInstrumentType.equity) ...[
                  const SizedBox(height: AppSpacing.lg),
                  _SectionCard(
                    child: OptionChainSection(onOpenFund: onOpenFund),
                  ),
                ],
                const SizedBox(height: AppSpacing.lg),
                const Text('Indicative catalogue margins only. Execution uses the full-cash model.'),
                _SectionCard(child: _Margin(details: fund.marginDetails)),
                const SizedBox(height: AppSpacing.lg),
                _SectionCard(
                  child: _Collateral(details: fund.collateralDetails),
                ),
                const SizedBox(height: AppSpacing.lg),
                _SectionCard(
                  child: _RecentActivity(activities: fund.recentActivity),
                ),
                const SizedBox(height: AppSpacing.lg),
                FundInsights(key: ValueKey(fund.marketKey), fund: fund, onOpenFund: onOpenFund, onViewRelated: onViewRelated),
                const SizedBox(height: AppSpacing.lg),
                if (fund.companyProfile.legalName.trim().isNotEmpty)
                  _SectionCard(child: CompanyDetailsSection(profile: fund.companyProfile)),
                const SizedBox(height: AppSpacing.lg),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _FundContentWidth extends StatelessWidget {
  const _FundContentWidth({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topCenter,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 680),
      child: child,
    ),
  );
}

