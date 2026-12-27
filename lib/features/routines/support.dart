import 'package:fc_client/fc_client.dart';

/// Whether [machine] has routines at all. Machines without are not shown.
bool runsRoutines(Machine machine) =>
    machine.routines != null && machine.info.value.can(Ability.routines);

/// Whether routines of [machine] can be made and changed from here.
bool changesRoutines(Machine machine) =>
    runsRoutines(machine) && machine.info.value.can(Ability.editRoutines);

/// Whether [routine] is at work and can be ended from here.
bool canStop(Machine machine, Routine routine) =>
    routine.lastResult == RoutineResult.running &&
    changesRoutines(machine) &&
    machine.routines!.canStop;
