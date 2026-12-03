import 'package:core_ui/core_ui.dart';
import 'package:material_ui/material_ui.dart';

class DashboardMarketNews extends StatefulWidget {
  const DashboardMarketNews({super.key});
  @override State<DashboardMarketNews> createState()=>_DashboardMarketNewsState();
}
class _DashboardMarketNewsState extends State<DashboardMarketNews> {
  String category='All';
  @override Widget build(BuildContext context) {
    final visible=_news.where((item)=>category=='All'||item.category==category).toList();
    return AppCard(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      const AppSectionHeader(title:'Top Market News',subtitle:'Fictional local demo articles',level:AppSectionHeaderLevel.card),
      Wrap(spacing:6,children:[for(final item in ['All','Market','Company','Economy','IPO']) ChoiceChip(label:Text(item),selected:category==item,onSelected:(_)=>setState(()=>category=item))]),
      if(visible.isEmpty)const Padding(padding:EdgeInsets.all(12),child:Text('No sample articles in this category.')),
      for(final item in visible)...[InkWell(onTap:()=>Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>Scaffold(appBar:AppBar(title:const Text('News details')),body:SafeArea(child:SingleChildScrollView(padding:const EdgeInsets.all(20),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text('DEMO • ${item.category}'),const SizedBox(height:12),Text(item.title,style:Theme.of(context).textTheme.headlineSmall),const SizedBox(height:8),Text(item.dateTime),const SizedBox(height:20),Text(item.description),const SizedBox(height:20),const Text('Illustrative sample content, not current market reporting.')])))))),child:_MarketNewsItem(item:item)),const AppDivider()]
    ]));
  }
}

class _MarketNewsItem extends StatelessWidget {
  const _MarketNewsItem({required this.item});

  final _MarketNewsData item;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: AppSizes.touchTarget,
          height: AppSizes.touchTarget,
          decoration: BoxDecoration(
            color: context.appColors.primaryContainer,
            borderRadius: AppRadius.mdBorderRadius,
          ),
          alignment: Alignment.center,
          child: Icon(
            item.icon,
            size: AppSizes.iconSm,
            color: context.appColors.primary,
          ),
        ),
        const SizedBox(width: AppSpacing.md),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                item.dateTime,
                style: context.textTheme.labelSmall?.copyWith(
                  color: context.appColors.textTertiary,
                ),
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                item.title,
                style: context.textTheme.titleSmall?.copyWith(
                  color: context.appColors.textPrimary,
                ),
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                item.description,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: context.textTheme.bodySmall?.copyWith(
                  color: context.appColors.textSecondary,
                  height: 1.4,
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

class _MarketNewsData {
  const _MarketNewsData({
    required this.dateTime,
    required this.title,
    required this.description,
    required this.icon,
    this.category = 'Market',
  });

  final String dateTime;
  final String title;
  final String description;
  final IconData icon;
  final String category;
}

const _news = [
  _MarketNewsData(dateTime:'Demo article',title:'How to read a sample IPO prospectus',description:'Review the business model, risk disclosures and use of proceeds in a hypothetical offering. No real IPO is represented.',icon:Icons.description_outlined,category:'IPO'),
  _MarketNewsData(
    dateTime: '24 Aug 2026 • 03:35 PM',
    title: 'Benchmark indices end higher as banks lead gains',
    description:
        'Domestic indices closed in the green after financial and banking stocks attracted steady buying through the afternoon session.',
    icon: Icons.show_chart_rounded,
  ),
  _MarketNewsData(
    dateTime: '24 Aug 2026 • 02:10 PM',
    category: 'Economy',
    title: 'Rupee strengthens against the US dollar',
    description:
        'The local currency gained as softer crude prices and foreign fund inflows supported sentiment in the currency market.',
    icon: Icons.currency_rupee_rounded,
  ),
  _MarketNewsData(
    dateTime: '24 Aug 2026 • 12:45 PM',
    category: 'Company',
    title: 'IT shares rise on renewed global demand outlook',
    description:
        'Technology counters traded firm as investors assessed improving enterprise spending and stronger demand expectations.',
    icon: Icons.memory_rounded,
  ),
  _MarketNewsData(
    dateTime: '24 Aug 2026 • 10:20 AM',
    title: 'Metal stocks gain as commodity prices recover',
    description:
        'Metal producers moved higher in early trade after base-metal prices recovered across major international exchanges.',
    icon: Icons.factory_outlined,
  ),
];
