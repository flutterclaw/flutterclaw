import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/navigation/app_navigator.dart';
import '../../app/services/app_services.dart';
import '../../app/state/live_watch.dart';
import '../../words/words.dart';
import 'flow/connect_flow.dart';
import 'parts/door_step.dart';
import 'parts/getting_in_step.dart';
import 'parts/gone.dart';

/// Signs in to a machine whose sign-in has ended.
class SignInAgain extends ConsumerStatefulWidget {
  const SignInAgain({required this.machineId, super.key});

  final String machineId;

  @override
  ConsumerState<SignInAgain> createState() => _SignInAgainState();
}

class _SignInAgainState extends ConsumerState<SignInAgain> {
  ConnectFlow? _flow;

  @override
  void initState() {
    super.initState();
    _begin();
  }

  @override
  void didUpdateWidget(SignInAgain oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.machineId != widget.machineId) _begin();
  }

  Future<void> _signIn(Uri page) => ref
      .read(lockProvider)
      .signIn(() => ref.read(outsideProvider).browse(page));

  void _begin() {
    _flow?.dispose();
    final machine = ref.read(fleetProvider).find(widget.machineId);
    _flow = machine == null
        ? null
        : (ConnectFlow.again(
            machine,
            fleet: ref.read(fleetProvider),
            browse: _signIn,
          )..addListener(_onStep));
  }

  void _onStep() {
    if (_flow?.step is! Connected || !mounted) return;
    FcHaptics.finished();
    showFcNotice(
      context,
      context.words.machinesSignedInAgain,
      icon: FcIcon.check,
    );
    context.leave();
  }

  @override
  void dispose() {
    _flow?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final isHere = ref
        .watch(fleetProvider)
        .machines
        .watch(context)
        .any((machine) => machine.id == widget.machineId);
    final flow = _flow;
    if (flow == null || !isHere) {
      return MachineGonePage(title: words.linkSignIn, onClose: context.leave);
    }
    return ListenableBuilder(
      listenable: flow,
      builder: (context, _) => switch (flow.step) {
        final AtTheDoor step => DoorStep(
          flow: flow,
          step: step,
          barTitle: words.linkSignIn,
          onClose: context.leave,
        ),
        final GettingIn step => GettingInStep(
          flow: flow,
          step: step,
          barTitle: words.linkSignIn,
          onClose: context.leave,
        ),
        // On its way out.
        AskAddress() || LookingAround() || Connected() => FcPage(
          title: words.linkSignIn,
          grouped: true,
          child: const SizedBox.shrink(),
        ),
      },
    );
  }
}
