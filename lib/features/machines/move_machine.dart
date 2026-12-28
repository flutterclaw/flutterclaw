import 'package:fc_client/fc_client.dart' show Machine;
import 'package:flutter/widgets.dart';

import '../../app/navigation/app_navigator.dart';
import '../../app/services/app_services.dart';
import '../../words/words.dart';
import 'add_machine.dart';
import 'parts/gone.dart';

/// Gives the machine [machineId] another address. [input] is one that was found
/// already.
class MoveMachine extends ConsumerStatefulWidget {
  const MoveMachine({required this.machineId, this.input, super.key});

  final String machineId;
  final String? input;

  @override
  ConsumerState<MoveMachine> createState() => _MoveMachineState();
}

class _MoveMachineState extends ConsumerState<MoveMachine> {
  /// The object as it was in the beginning. The fleet puts another one in its
  /// place when the address changes.
  late Machine? _machine = _find();

  Machine? _find() => ref.read(fleetProvider).find(widget.machineId);

  @override
  void didUpdateWidget(MoveMachine oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.machineId != widget.machineId) _machine = _find();
  }

  @override
  Widget build(BuildContext context) => switch (_machine) {
    null => MachineGonePage(
      title: context.words.machinesMove,
      onClose: context.leave,
    ),
    final machine => AddMachine(
      key: ObjectKey(machine),
      moving: machine,
      input: widget.input,
    ),
  };
}
