import 'dart:async';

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

/// Connects a machine. [input] is what was scanned or opened.
class AddMachine extends ConsumerStatefulWidget {
  const AddMachine({this.input, super.key});

  final String? input;

  @override
  ConsumerState<AddMachine> createState() => _AddMachineState();
}

class _AddMachineState extends ConsumerState<AddMachine> {
  late final ConnectFlow _flow = ConnectFlow.toNew(
    fleet: ref.read(fleetProvider),
    browse: ref.read(outsideProvider).browse,
  );
  bool _isScanning = false;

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
    final title = words.linkAddMachine;
    return ListenableBuilder(
      listenable: _flow,
      builder: (context, _) => switch (_flow.step) {
        final AskAddress step => AddressStep(
          flow: _flow,
          step: step,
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
