import 'package:fc_client/fc_client.dart' show LiveValue;
import 'package:fc_daemon/fc_daemon.dart';

import '../api/triggers.dart';
import '../this_phone.dart' show Live;
import 'node_link.dart';

final class NodeTriggers implements PhoneTriggers {
  NodeTriggers(this._link, {PlacePermission? places})
    : places = places ?? _NoPlaces();

  final NodeLink _link;

  @override
  final PlacePermission places;

  @override
  Future<String> newKey(String routineId) => _link.change(_renewing(routineId));

  static Future<String> Function(LocalNode node) _renewing(String id) =>
      (node) => node.runtime.cron.triggers.renewHookKey(id);
}

/// Where nothing can notice a place.
final class _NoPlaces implements PlacePermission {
  @override
  final Live<PlaceAccess> access = LiveValue(PlaceAccess.unsupported);

  @override
  Future<PlaceAccess> ask() async => PlaceAccess.unsupported;
}
