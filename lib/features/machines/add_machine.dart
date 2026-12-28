import 'dart:async';

import 'package:fc_client/fc_client.dart' show Machine;
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/navigation/app_navigator.dart';
import '../../app/services/app_services.dart';
import '../../words/words.dart';
import 'flow/connect_flow.dart';
import 'parts/address_step.dart';
import 'parts/connect_page.dart';
import 'parts/connected_step.dart';
import 'parts/door_step.dart';
import 'parts/getting_in_step.dart';
import 'parts/link_art.dart';
import 'parts/scan_step.dart';

/// Connects a machine, or finds [moving] at another address. [input] is what was
/// scanned, opened or found.
class AddMachine extends ConsumerStatefulWidget {
  const AddMachine({this.input, this.moving, super.key});

  final String? input;
  final Machine? moving;

  @override
  ConsumerState<AddMachine> createState() => _AddMachineState();
}

class _AddMachineState extends ConsumerState<AddMachine> {
  late final ConnectFlow _flow = switch (widget.moving) {
    null => ConnectFlow.toNew(fleet: ref.read(fleetProvider), browse: _signIn),
    final machine => ConnectFlow.moving(
      machine,
      fleet: ref.read(fleetProvider),
      browse: _signIn,
    )..addListener(_onMoving),
  };
  bool _isScanning = false;

  Future<void> _signIn(Uri page) => ref
      .read(lockProvider)
      .signIn(() => ref.read(outsideProvider).browse(page));

  @override
  void initState() {
    super.initState();
    if (widget.input case final input?) unawaited(_flow.look(input));
  }

  @override
  void didUpdateWidget(AddMachine oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Another link was opened while this was on the screen.
    if (widget.input case final input? when input != oldWidget.input) {
      _isScanning = false;
      unawaited(_flow.look(input));
    }
  }

  @override
  void dispose() {
    _flow.dispose();
    super.dispose();
  }

  void _close() => context.leave();

  void _onMoving() {
    if (_flow.step is! Connected || !mounted) return;
    FcHaptics.finished();
    showFcNotice(context, context.words.machinesMoved, icon: FcIcon.check);
    _close();
  }

  @override
  Widget build(BuildContext context) {
    if (_isScanning) {
      return ScanStep(
        onBack: () => setState(() => _isScanning = false),
        onCode: (code) {
          setState(() => _isScanning = false);
          unawaited(_flow.look(code));
        },
      );
    }
    final words = context.words;
    final title = widget.moving == null
        ? words.linkAddMachine
        : words.machinesMove;
    return ListenableBuilder(
      listenable: _flow,
      builder: (context, _) => switch (_flow.step) {
        final AskAddress step => AddressStep(
          flow: _flow,
          step: step,
          barTitle: title,
          onClose: _close,
          onScan: () => setState(() => _isScanning = true),
        ),
        LookingAround() => ConnectPage(
          flow: _flow,
          barTitle: title,
          onClose: _close,
          stage: LinkStage.reaching,
          title: words.machinesLooking,
          isNews: true,
          action: FcButton(
            label: words.appCancel,
            kind: FcButtonKind.secondary,
            size: FcButtonSize.large,
            expand: true,
            onPressed: _flow.back,
          ),
        ),
        final AtTheDoor step => DoorStep(
          flow: _flow,
          step: step,
          barTitle: title,
          onClose: _close,
        ),
        final GettingIn step => GettingInStep(
          flow: _flow,
          step: step,
          barTitle: title,
          onClose: _close,
        ),
        // On its way out.
        Connected() when widget.moving != null => FcPage(
          title: title,
          grouped: true,
          child: const SizedBox.shrink(),
        ),
        Connected(:final machine) => ConnectedStep(
          flow: _flow,
          machine: machine,
          barTitle: title,
          onClose: _close,
        ),
      },
    );
  }
}
