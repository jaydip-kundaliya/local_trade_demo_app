import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'app_lock_controller.dart';

class AppLockGate extends StatefulWidget {
  const AppLockGate({required this.controller,required this.child,super.key});
  final AppLockController controller;
  final Widget child;
  @override State<AppLockGate> createState()=>_AppLockGateState();
}
class _AppLockGateState extends State<AppLockGate> with WidgetsBindingObserver {
  final pin=TextEditingController();
  bool obscured=false;
  @override void initState(){super.initState();WidgetsBinding.instance.addObserver(this);widget.controller.initialize();}
  @override void dispose(){WidgetsBinding.instance.removeObserver(this);pin.dispose();super.dispose();}
  @override void didChangeAppLifecycleState(AppLifecycleState state){
    if(state==AppLifecycleState.resumed){widget.controller.foreground();if(mounted)setState(()=>obscured=false);}
    else if(state==AppLifecycleState.paused || state==AppLifecycleState.hidden || state==AppLifecycleState.inactive){widget.controller.background();if(mounted)setState(()=>obscured=true);}
  }
  @override Widget build(BuildContext context)=>BlocConsumer<AppLockController,AppLockState>(bloc:widget.controller,
    listener:(context,state){if(state.locked){FocusManager.instance.primaryFocus?.unfocus();pin.clear();}},
    listenWhen:(a,b)=>a.locked!=b.locked,
    builder:(context,state){final blocked=!state.ready||state.locked||obscured;
      return Stack(fit:StackFit.expand,children:[
        ExcludeSemantics(excluding:blocked,child:ExcludeFocus(excluding:blocked,child:Offstage(offstage:blocked,child:widget.child))),
        if(blocked) Material(color:Theme.of(context).scaffoldBackgroundColor,child:SafeArea(child:Center(child:SingleChildScrollView(padding:EdgeInsets.fromLTRB(28,28,28,28+MediaQuery.viewInsetsOf(context).bottom),child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:360),child:Column(mainAxisSize:MainAxisSize.min,children:[
          Icon(Icons.lock_outline,size:48,color:Theme.of(context).colorScheme.primary),const SizedBox(height:16),Text('Local Trade',style:Theme.of(context).textTheme.headlineSmall),const SizedBox(height:16),
          if(!state.ready) ...[if(state.error==null)const CircularProgressIndicator() else ...[Text(state.error!),TextButton(onPressed:widget.controller.initialize,child:const Text('Retry'))]],
          if(state.ready && state.locked && !obscured)...[
            const Text('Enter your six-digit app PIN'),const SizedBox(height:16),TextField(controller:pin,enabled:!state.busy,obscureText:true,enableInteractiveSelection:false,keyboardType:TextInputType.number,inputFormatters:[FilteringTextInputFormatter.digitsOnly,LengthLimitingTextInputFormatter(6)],decoration:const InputDecoration(labelText:'App PIN',border:OutlineInputBorder()),onSubmitted:(_)=>widget.controller.unlockPin(pin.text)),const SizedBox(height:12),
            FilledButton(onPressed:state.busy?null:()async{await widget.controller.unlockPin(pin.text);if(mounted)pin.clear();},child:Text(state.busy?'Verifying…':'Unlock')),
            if(state.biometric)TextButton.icon(onPressed:state.busy?null:widget.controller.unlockBiometric,icon:const Icon(Icons.fingerprint),label:const Text('Use biometrics')),
            if(state.error!=null)Text(state.error!,textAlign:TextAlign.center),
          ],
         ])))))),
      ]);
    });
}
