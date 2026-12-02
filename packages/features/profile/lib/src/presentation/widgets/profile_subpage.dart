import 'package:material_ui/material_ui.dart';
import 'package:core_ui/core_ui.dart';

/// Uses the same theme and page-header conventions as the root tabs.
class ProfileSubpage extends StatelessWidget {
  const ProfileSubpage({required this.title, required this.child, super.key});
  final String title;
  final Widget child;
  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(child: Padding(
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
          IconButton(tooltip: 'Back', onPressed: () => Navigator.of(context).maybePop(), icon: const Icon(Icons.arrow_back)),
          const SizedBox(width: AppSpacing.sm),
          Expanded(child: AppSectionHeader(title: title, level: AppSectionHeaderLevel.page)),
        ]),
        const SizedBox(height: AppSpacing.md),
        Expanded(child: child),
      ]),
    )),
  );
}
