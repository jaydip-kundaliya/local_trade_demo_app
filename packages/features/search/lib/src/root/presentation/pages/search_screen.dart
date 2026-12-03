import 'package:navigation_contract/navigation_contract.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:get_it/get_it.dart';
import '../../../fund_search/presentation/bloc/search_bloc.dart';
import '../../../fund_search/presentation/bloc/search_event.dart';
import '../widgets/search_content.dart';

class SearchScreen extends StatelessWidget {
  const SearchScreen({this.request = const SearchRequest(), required this.navigator, super.key});
  final SearchRequest request;
  final AppNavigator navigator;
  @override
  Widget build(BuildContext context) => BlocProvider(
    create: (_) => GetIt.instance<SearchBloc>()..add(const SearchStarted()),
    child: SearchContent(request: request, navigator: navigator),
  );
}
