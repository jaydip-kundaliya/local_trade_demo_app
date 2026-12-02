import 'package:material_ui/material_ui.dart';
import 'package:core_ui/core_ui.dart';

/// Shared full-screen layout for Profile settings and information pages.
/// The outer inset is the same as the Profile and Watchlist landing pages.
class ProfileSubpage extends StatelessWidget {
  const ProfileSubpage({required this.title, required this.child, super.key});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Padding(
        padding: AppSpacing.screenPadding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ProfileInnerHeader(title: title),
            const SizedBox(height: AppSpacing.md),
            Expanded(
              child: ListTileTheme(
                contentPadding: EdgeInsets.zero,
                child: child,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// Matches the root page title style, with a small trailing dismiss icon.
class ProfileInnerHeader extends StatelessWidget {
  const ProfileInnerHeader({required this.title, super.key});

  final String title;

  @override
  Widget build(BuildContext context) => AppSectionHeader(
    title: title,
    level: AppSectionHeaderLevel.page,
    trailing: IconButton(
      tooltip: 'Close',
      onPressed: () => Navigator.of(context).maybePop(),
      iconSize: 20,
      color: context.appColors.textSecondary,
      icon: const Icon(Icons.close),
    ),
  );
}
