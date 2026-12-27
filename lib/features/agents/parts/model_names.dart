import 'package:fc_client/fc_client.dart';
import 'package:flutter/widgets.dart';

import '../../../app/state/live_watch.dart';

/// "Claude Sonnet 5.6" for the model [id] of [machine], or for the usual one
/// without an id. A model the machine does not list is shown by the last part of
/// its id. Only for use while building.
String? modelName(BuildContext context, Machine machine, String? id) {
  final menu = machine.models.menu.watch(context);
  final wanted = id ?? menu.defaultId;
  if (wanted == null) return null;
  for (final option in menu.options) {
    if (option.id == wanted) return option.name;
  }
  return wanted.split('/').last;
}
