import 'package:navigation_contract/navigation_contract.dart';
import 'dart:io';
import 'package:core_data/core_data.dart';
import 'package:core_ui/core_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:get_it/get_it.dart';
import 'package:package_info_plus/package_info_plus.dart';
import '../../data/profile_repository.dart';
import '../../security/app_lock_controller.dart';
import '../profile_cubit.dart';

import 'profile_subpage.dart';
part 'profile_settings_pages.dart';

class ProfileContent extends StatelessWidget {
  const ProfileContent({required this.onNotificationsChanged,required this.notificationPermissionBlocked, this.navigator});
  final AppNavigator? navigator;
  final ValueChanged<bool> onNotificationsChanged;
  final bool notificationPermissionBlocked;
  void _page(BuildContext context,String title,Widget body)=>Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>ProfileSubpage(title: title, child: ListView(padding: const EdgeInsets.only(bottom: AppSpacing.xl), children:[body]))));
  void _notice(BuildContext context,String title,String text)=>_page(context,title,Text(text));
  Widget _section(String name, List<Widget> items) => Padding(
    padding: const EdgeInsets.only(top: AppSpacing.xl),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      AppSectionHeader(title: name),
      const SizedBox(height: AppSpacing.sm),
      AppCard(padding: EdgeInsets.zero, child: Column(children: [
        for (var i = 0; i < items.length; i++) ...[
          if (i > 0) const AppDivider(),
          items[i],
        ],
      ])),
    ]),
  );

  Widget _tile(IconData icon, String name, String subtitle, VoidCallback? onTap) =>
    Builder(builder: (context) => ListTile(
      leading: Icon(icon, color: context.appColors.textSecondary),
      title: Text(name, style: context.appTextStyles.bodyMedium),
      subtitle: Text(subtitle, style: context.appTextStyles.bodySecondary),
      trailing: Icon(Icons.chevron_right, color: context.appColors.textTertiary),
      onTap: onTap,
    ));

  Widget _toggle(IconData icon, String name, String subtitle, bool value, ValueChanged<bool>? change) =>
    Builder(builder: (context) => SwitchListTile(
      secondary: Icon(icon, color: context.appColors.textSecondary),
      title: Text(name, style: context.appTextStyles.bodyMedium),
      subtitle: Text(subtitle, style: context.appTextStyles.bodySecondary),
      value: value, onChanged: change,
    ));
  Future<void> _choose<T>(BuildContext context,String title,Map<T,String> options,T current,ValueChanged<T> onChanged) async {
    final selected = await showModalBottomSheet<T>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: AppSpacing.screenPadding,
          child: ListTileTheme(
            contentPadding: EdgeInsets.zero,
            child: ListView(
              shrinkWrap: true,
              padding: EdgeInsets.zero,
              children: [
                ProfileInnerHeader(title: title),
                const SizedBox(height: AppSpacing.md),
                for (final entry in options.entries)
                  ListTile(
                    title: Text(entry.value),
                    trailing: entry.key == current ? const Icon(Icons.check) : null,
                    onTap: () => Navigator.pop(ctx, entry.key),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    if(context.mounted && selected!=null)onChanged(selected);
  }
  Future<void> _edit(BuildContext context,TraderProfile profile) async {
    final cubit=context.read<ProfileCubit>();
    final result=await Navigator.of(context).push<TraderProfile>(MaterialPageRoute(builder:(_)=>_EditProfilePage(profile:profile)));
    if(result!=null && !cubit.isClosed)await cubit.saveProfile(result);
  }
  Future<void> _photo(BuildContext context,TraderProfile profile) async {
    final cubit=context.read<ProfileCubit>();
    final action = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: AppSpacing.screenPadding,
          child: ListTileTheme(
            contentPadding: EdgeInsets.zero,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const ProfileInnerHeader(title: 'Profile photo'),
              const SizedBox(height: AppSpacing.md),
              ListTile(leading: const Icon(Icons.photo_library_outlined), title: const Text('Choose photo'), onTap: () => Navigator.pop(ctx, 'pick')),
              if (profile.imagePath != null)
                ListTile(leading: const Icon(Icons.delete_outline), title: const Text('Remove photo'), onTap: () => Navigator.pop(ctx, 'remove')),
            ]),
          ),
        ),
      ),
    );
    if(cubit.isClosed)return;
    if(action=='pick')await cubit.pickImage();
    if(action=='remove')await cubit.saveProfile(TraderProfile(name:profile.name,email:profile.email,phone:profile.phone));
  }
  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const AppSectionHeader(title: 'Profile', level: AppSectionHeaderLevel.page),
            const SizedBox(height: AppSpacing.md),
            Expanded(child: BlocListener<ProfileCubit, ProfileState>(
              listenWhen: (previous, current) => previous.error != current.error && current.error != null,
              listener: (context, state) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(state.error!))),
              child: BlocBuilder<ProfileCubit, ProfileState>(builder: _buildBody),
            )),
          ],
        ),
      ),
    ),
  );

  Widget _buildBody(BuildContext context, ProfileState state) {final cubit=context.read<ProfileCubit>();final p=state.preferences;final account=state.profile;final disabled=state.saving||state.loading;final lock=GetIt.instance<AppLockController>();
      if (state.loading) return const AppLoadingIndicator();
      return ListView(padding: const EdgeInsets.only(bottom: AppSpacing.xl), children:[
        if (state.saving) const LinearProgressIndicator(),
        if(state.error!=null)TextButton.icon(onPressed:cubit.load,icon:const Icon(Icons.refresh),label:const Text('Reload profile')),
        AppCard(child:Row(children:[
          Semantics(button:true,label:'Change profile photo',child:InkWell(onTap:disabled?null:()=>_photo(context,account),borderRadius:BorderRadius.circular(40),child:CircleAvatar(radius:30,foregroundImage:account.imagePath!=null&&File(account.imagePath!).existsSync()?FileImage(File(account.imagePath!)):null,child:Text(account.initials.isEmpty?'DT':account.initials)))),const SizedBox(width:14),Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(account.name,style:Theme.of(context).textTheme.titleLarge),SensitiveValueText(account.email,maskedValue:'Email hidden'),const Text('DEMO • Individual account'),const SensitiveValueText('TRD102458',maskedValue:'Client ID hidden')])),IconButton(tooltip:'Edit personal details',onPressed:disabled?null:()=>_edit(context,account),icon:const Icon(Icons.edit_outlined))])),
        const SizedBox(height: AppSpacing.md),
        AppCard(padding: EdgeInsets.zero, child:ListTile(leading:const Icon(Icons.account_balance_wallet_outlined),title:const Text('Available funds'),subtitle:const Text('Manage virtual funds'),trailing:const Icon(Icons.chevron_right),onTap:navigator?.openAccountFunds)),
        _section('Account',[
          _tile(Icons.badge_outlined,'Personal Details','Edit local name, email and phone',()=>_edit(context,account)),
          _tile(Icons.account_balance_outlined,'Bank & Demat Details','Manage demo bank selection',navigator?.openAccountFunds),
          _tile(Icons.show_chart,'Trading Segments','Equity, Futures & Options',()=>_settingsPage(context,'Trading Segments',cubit,(ctx,s)=>[_toggle(Icons.show_chart,'Equity','Saved for the future trading engine',s.equityEnabled,(v)=>cubit.update((p)=>p.copyWith(equityEnabled:v))),_toggle(Icons.timeline,'Futures','Saved preference',s.futuresEnabled,(v)=>cubit.update((p)=>p.copyWith(futuresEnabled:v))),_toggle(Icons.bar_chart,'Options','Saved preference',s.optionsEnabled,(v)=>cubit.update((p)=>p.copyWith(optionsEnabled:v)))])),
          _tile(Icons.description_outlined,'Documents & Reports','Statements and contract notes',navigator?.openReports),
        ]),
        _section('Trading & App',[
          ValueListenableBuilder<DemoSessionMode>(valueListenable: DemoMarketRules.sessionMode,
            builder: (context, mode, _) => _tile(Icons.schedule, 'Market session',
              'Simulation: ${mode.name}', () => _choose(context, 'Market session',
                const {DemoSessionMode.automatic: 'Automatic (IST schedule)', DemoSessionMode.open: 'Open simulated market', DemoSessionMode.closed: 'Close simulated market'},
                mode, (value) async {
                  try { await ObservedChartHistory.instance.setSessionMode(value); }
                  catch (_) { if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Session changed but could not be saved.'))); }
                }))),
          _tile(Icons.tune,'Order Preferences','${p.defaultOrderSide.name} · ${p.defaultOrderType.name} · ${p.defaultProductType.name}',()=>_settingsPage(context,'Order Preferences',cubit,(ctx,s)=>[
            const Padding(padding:EdgeInsets.only(bottom: AppSpacing.md),child:Text('Saved locally for the future order ticket. No orders can be placed yet.')),
            _tile(Icons.swap_vert,'Default side',s.defaultOrderSide.name,()=>_choose(ctx,'Default side',{for(final v in DefaultOrderSide.values)v:v.name},s.defaultOrderSide,(v)=>cubit.update((p)=>p.copyWith(defaultOrderSide:v)))),
            _tile(Icons.receipt,'Order type',s.defaultOrderType.name,()=>_choose(ctx,'Order type',{for(final v in DefaultOrderType.values)v:v.name},s.defaultOrderType,(v)=>cubit.update((p)=>p.copyWith(defaultOrderType:v)))),
            _tile(Icons.inventory_2_outlined,'Product type',s.defaultProductType.name,()=>_choose(ctx,'Product type',{for(final v in DefaultProductType.values)v:v.name},s.defaultProductType,(v)=>cubit.update((p)=>p.copyWith(defaultProductType:v))))])),
          _tile(Icons.price_change_outlined,'Price Display Preferences',_priceLabel(p.priceDisplayMode),()=>_choose(context,'Price display',{for(final v in PriceDisplayMode.values)v:_priceLabel(v)},p.priceDisplayMode,(v)=>cubit.update((p)=>p.copyWith(priceDisplayMode:v)))),
          _tile(Icons.info_outline,'App Information','Version, build and simulation details',()=>_page(context,'App Information',FutureBuilder<PackageInfo>(future:PackageInfo.fromPlatform(),builder:(context,snapshot)=>Column(crossAxisAlignment:CrossAxisAlignment.start,children:[const Text('Local Trade Demo App'),Text(snapshot.hasData?'Version ${snapshot.data!.version} (${snapshot.data!.buildNumber})':snapshot.hasError?'Version unavailable':'Loading version…'),const SizedBox(height:16),const Text('Paper trading only. Prices and market data are simulated on this device. No real account, market execution or remote trading API.')])))),
        ]),
        _section('Security',[
          _tile(Icons.lock_outline,'Biometric / App Lock','Local PIN and device biometrics',()=>Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>_SecurityPage(controller:lock)))),
          _tile(Icons.password,'Change Password','No server account; manage app PIN instead',()=>Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>_SecurityPage(controller:lock)))),
          _tile(Icons.security,'Two-Factor Authentication','Not available for local-only accounts',()=>_notice(context,'Two-Factor Authentication','This app does not authenticate with a server. Device biometrics and a local PIN are available under App Lock.')),
          _tile(Icons.devices,'Active Sessions','This device only',()=>_notice(context,'Active Sessions','There are no remote sessions or remote account credentials in this local demo.')),
        ]),
        _section('Preferences',[
          _tile(Icons.palette_outlined,'Appearance','${p.themeMode.name} · ${p.accent.name}',()=>_settingsPage(context,'Appearance',cubit,(ctx,s)=>[
            _tile(Icons.brightness_6,'Theme',s.themeMode.name,()=>_choose(ctx,'Theme',{for(final v in AppThemeMode.values)v:v.name},s.themeMode,(v)=>cubit.update((p)=>p.copyWith(themeMode:v)))),
            _tile(Icons.color_lens_outlined,'Accent color',s.accent.name,()=>_choose(ctx,'Accent',{for(final v in AppAccent.values)v:v.name},s.accent,(v)=>cubit.update((p)=>p.copyWith(accent:v)))),
            _toggle(Icons.view_compact_outlined,'Compact density','Compact Material controls; Watchlist keeps its own density setting',s.compactDensity,(v)=>cubit.update((p)=>p.copyWith(compactDensity:v))),
          ])),
          _toggle(Icons.visibility_off_outlined,'Privacy Mode','Mask personal and portfolio values',p.privacyMode,disabled?null:(v)=>cubit.update((p)=>p.copyWith(privacyMode:v))),
          _toggle(Icons.notifications_outlined,'Notifications',notificationPermissionBlocked?'System permission is disabled':'Enable local notifications',p.notificationsEnabled,onNotificationsChanged),
          _tile(Icons.notifications_active_outlined,'Notification Categories','Orders, price alerts and market',()=>_settingsPage(context,'Notification Categories',cubit,(ctx,s)=>[
            _toggle(Icons.receipt_long,'Order notifications','Used by future Order module',s.orderNotifications,(v)=>cubit.update((p)=>p.copyWith(orderNotifications:v))),
            _toggle(Icons.notifications_active,'Price alerts','Watchlist local notifications',s.priceAlertNotifications,(v)=>cubit.update((p)=>p.copyWith(priceAlertNotifications:v))),
            _toggle(Icons.show_chart,'Market notifications','Saved for future market notifications',s.marketNotifications,(v)=>cubit.update((p)=>p.copyWith(marketNotifications:v))),
          ])),
          _tile(Icons.accessibility_new,'Accessibility','Text size and higher text contrast',()=>_settingsPage(context,'Accessibility',cubit,(ctx,s)=>[
            _tile(Icons.format_size,'Text size','${(s.textScale*100).round()}% of system size',()=>_choose(ctx,'Text size',{0.9:'90%',1.0:'100%',1.15:'115%',1.3:'130%'},s.textScale,(v)=>cubit.update((p)=>p.copyWith(textScale:v)))),
            _toggle(Icons.contrast,'High contrast','Increase text and border contrast',s.highContrast,(v)=>cubit.update((p)=>p.copyWith(highContrast:v))),
            const ListTile(title:Text('Screen readers'),subtitle:Text('Uses native Flutter accessibility semantics and system accessibility settings.')),
          ])),
          _toggle(Icons.vibration,'Haptic Feedback','Navigation and selection feedback',p.haptics,disabled?null:(v)=>cubit.update((p)=>p.copyWith(haptics:v))),
          _tile(Icons.home_outlined,'Default Landing Page',p.landingTab.name,()=>_choose(context,'Initial tab',{for(final v in AppLandingTab.values)v:v.name},p.landingTab,(v)=>cubit.update((p)=>p.copyWith(landingTab:v)))),
        ]),
        _section('Support & Legal',[
          _tile(Icons.help_outline,'Help & Support','FAQs and trading terminology',()=>_page(context,'Help & Support',const _HelpContent())),
          _tile(Icons.bug_report_outlined,'Report an Issue','Create a local report',()=>_page(context,'Report an Issue',const _IssueReport())),
          _tile(Icons.gavel,'Licence & Regulatory Information','Fictional registration details',navigator?.openLicenceInformation),
          _tile(Icons.privacy_tip_outlined,'Privacy Policy','Local data handling',()=>_notice(context,'Privacy Policy','This demo stores profile information, preferences, watchlists and simulated market activity on your device. Profile photos are stored in app-private documents. PIN verification data uses secure local storage. No broker account or real payment is connected. System photo and biometric APIs are used only when requested. OS backup and device settings may affect local storage. Remove the photo in Profile, disable the PIN in App Lock, or clear app data to remove local information. This text describes this local demo, not a published legal policy.')),
          _tile(Icons.article_outlined,'Terms & Conditions','Paper trading terms',()=>_notice(context,'Terms & Conditions','For educational simulation only. Prices, market events, funds and future orders are fictional or simulated. No real brokerage, exchange membership, investment recommendation, or transaction is offered. Do not rely on the simulation to make real investment decisions.')),
        ]),
        const SizedBox(height:16),OutlinedButton.icon(onPressed:()=>lock.state.enabled?lock.lock():_notice(context,'Local account','There is no server session to log out of. Enable App Lock to secure this device.'),icon:const Icon(Icons.lock_outline),label:const Text('Lock app / local session')),const SizedBox(height:16),const Center(child:Text('Local Trade • Paper trading only')),
      ]);
  }
  void _settingsPage(BuildContext context,String title,ProfileCubit cubit,List<Widget> Function(BuildContext,AppPreferences) content)=>Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>BlocProvider.value(value:cubit,child:ProfileSubpage(title: title, child: BlocBuilder<ProfileCubit,ProfileState>(builder:(ctx,state)=>ListView(padding:const EdgeInsets.only(bottom: AppSpacing.xl),children:[if(state.saving)const LinearProgressIndicator(),if(state.error!=null)Padding(padding:const EdgeInsets.only(bottom: AppSpacing.sm),child:Text(state.error!)),...content(ctx,state.preferences)]))))));
}
String _priceLabel(PriceDisplayMode mode)=>switch(mode){PriceDisplayMode.absoluteAndPercent=>'Change + %',PriceDisplayMode.percentOnly=>'Percentage',PriceDisplayMode.absoluteOnly=>'Absolute'};
