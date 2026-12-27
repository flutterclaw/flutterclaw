import 'package:fc_client/fc_client.dart';

/// The timing of a routine that runs only when the user starts it.
///
/// Neither Hermes, OpenClaw nor this phone know a routine without a schedule. So
/// it is saved as a paused one that would be due on a 29th of February, a minute
/// before midnight. Should a machine turn it on, as Hermes does when it is
/// started by hand, it still leaves the user alone for years.
const RunByCron onlyByHand = RunByCron('59 23 29 2 *');

bool isByHand(RoutineTiming timing) =>
    timing is RunByCron && timing.expression == onlyByHand.expression;
