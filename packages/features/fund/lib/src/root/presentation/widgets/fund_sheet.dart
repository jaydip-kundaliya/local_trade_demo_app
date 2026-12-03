import 'package:core_data/core_data.dart';
import 'package:core_ui/core_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navigation_contract/navigation_contract.dart';

import 'fund_bloc_scope.dart';
import 'fund_content.dart';

class FundSheet extends StatefulWidget {
  const FundSheet({
    required this.fundId,
    required this.exchange,
    required this.navigator,
    required this.onAction,
    super.key,
  });

  final String fundId;
  final TradeExchange exchange;
  final AppNavigator navigator;
  final ValueChanged<String> onAction;

  @override
  State<FundSheet> createState() => _FundSheetState();
}

class _FundSheetState extends State<FundSheet> {
  static const double _minimum = .52;
  static const double _initial = .84;
  static const double _maximum = 1;

  final _sheetController = DraggableScrollableController();

  @override
  void dispose() {
    _sheetController.dispose();
    super.dispose();
  }

  void _drag(double delta, double height) {
    if (!_sheetController.isAttached || height <= 0) return;
    final next = (_sheetController.size - delta / height)
        .clamp(_minimum, _maximum)
        .toDouble();
    _sheetController.jumpTo(next);
  }

  Future<void> _settle(double velocity) async {
    if (!_sheetController.isAttached) return;
    final size = _sheetController.size;
    const stops = [_minimum, _initial, _maximum];
    final double target;
    if (velocity < -300) {
      target = _maximum;
    } else if (velocity > 300) {
      target = size > _initial ? _initial : _minimum;
    } else {
      target = stops.reduce((a, b) =>
          (a - size).abs() <= (b - size).abs() ? a : b);
    }
    if (target == size) return;
    await _sheetController.animateTo(
      target,
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOut,
    );
  }

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.bottomCenter,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 720),
      child: LayoutBuilder(
        builder: (context, constraints) => DraggableScrollableSheet(
          controller: _sheetController,
          initialChildSize: _initial,
          minChildSize: _minimum,
          maxChildSize: _maximum,
          snap: true,
          snapSizes: const [_initial],
          shouldCloseOnMinExtent: false,
          expand: false,
          builder: (context, controller) => Material(
            color: context.appColors.surface,
            clipBehavior: Clip.antiAlias,
            shape: const RoundedRectangleBorder(
              borderRadius: BorderRadius.vertical(
                top: Radius.circular(AppRadius.xl),
              ),
            ),
            child: ScaffoldMessenger(
              child: Scaffold(
                backgroundColor: Colors.transparent,
                body: SafeArea(
                  top: false,
                  child: FundBlocScope(
                    fundId: widget.fundId,
                    exchange: widget.exchange,
                    child: Column(
                      children: [
                        GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onVerticalDragUpdate: (details) => _drag(
                            details.delta.dy,
                            constraints.maxHeight,
                          ),
                          onVerticalDragEnd: (details) async {
                            await _settle(details.primaryVelocity ?? 0);
                          },
                          onVerticalDragCancel: () async {
                            await _settle(0);
                          },
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(
                              AppSpacing.lg,
                              AppSpacing.sm,
                              AppSpacing.lg,
                              AppSpacing.xs,
                            ),
                            child: Column(
                              children: [
                                Center(
                                  child: Container(
                                    width: AppSizes.buttonHeightSm,
                                    height: AppRadius.xs,
                                    decoration: BoxDecoration(
                                      color: context.appColors.border,
                                      borderRadius: AppRadius.pillBorderRadius,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: AppSpacing.xs),
                                AppSectionHeader(
                                  title: 'Fund details',
                                  level: AppSectionHeaderLevel.page,
                                  trailing: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      IconButton(
                                        tooltip: 'Full screen',
                                        onPressed: () => widget.onAction('full'),
                                        icon: const Icon(Icons.open_in_full, size: 20),
                                      ),
                                      IconButton(
                                        tooltip: 'Close',
                                        onPressed: () => widget.onAction('close'),
                                        icon: const Icon(Icons.close, size: 20),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        Expanded(
                          child: FundContent(
                            scrollController: controller,
                            onBuy: () => widget.onAction('buy'),
                            onSell: () => widget.onAction('sell'),
                            onViewRelated: () => widget.onAction('related'),
                            onOpenFund: (id, exchange) => widget.navigator.openFund(
                              fundId: id,
                              exchange: exchange,
                              fullScreen: true,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
