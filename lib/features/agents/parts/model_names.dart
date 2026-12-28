import 'package:fc_client/fc_client.dart';
import 'package:flutter/widgets.dart';

import '../../../app/services/app_services.dart';
import '../../../app/state/live_watch.dart';
import '../../../local/this_phone.dart';

/// What answers for the agents of this phone that have no model of their own.
/// The menu of a machine tells instead what the agent has that it was read for.
/// Only for use while building.
ModelRef? usualModel(BuildContext context, WidgetRef ref) =>
    ref.watch(thisPhoneProvider).accounts.models.watch(context).model;

/// "Claude Sonnet 5.6" for the model [id] of [machine], or for the usual one
/// without an id. A model the machine does not list is shown by the last part of
/// its id. Only for use while building.
String? modelName(BuildContext context, Machine machine, String? id) {
  final menu = machine.models.menu.watch(context);
  final wanted = id ?? menu.defaultId;
  return menu.find(wanted)?.name ?? wanted?.split('/').last;
}
