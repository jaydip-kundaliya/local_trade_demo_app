import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:get_it/get_it.dart';
import 'package:navigation_contract/navigation_contract.dart';
import 'package:core_data/core_data.dart' show TradeExchange, OrderDto;

import '../../../order_placement/presentation/bloc/order_placement_bloc.dart';
import '../../../order_placement/presentation/bloc/order_placement_event.dart';
import '../widgets/orders_content.dart';

class OrdersScreen extends StatelessWidget {
  const OrdersScreen({
    required this.fundId,
    required this.exchange,
    required this.navigator,
    this.side,
    this.previousOrder,
    this.initialProduct,
    super.key,
  });
  final String fundId;
  final TradeExchange exchange;
  final TradeSide? side;
  final OrderDto? previousOrder;
  final String? initialProduct;
  final AppNavigator navigator;

  @override
  Widget build(BuildContext context) => BlocProvider(
    create: (_) => GetIt.instance<OrderPlacementBloc>()
      ..add(
        OrderPlacementStarted(fundId: fundId, exchange: exchange, side: side, previousOrder: previousOrder, initialProduct: initialProduct),
      ),
    child: OrdersContent(navigator: navigator),
  );
}
