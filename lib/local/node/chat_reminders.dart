import 'package:fc_daemon/fc_daemon.dart';
import 'package:fc_runtime/fc_runtime.dart' show Catalog;

import '../api/chat_reminders.dart';
import '../this_phone.dart' show Live;
import 'node_link.dart';

final class NodeChatReminders implements ChatReminders {
  NodeChatReminders(this._link);

  final NodeLink _link;

  late final Mirror<List<ChatReminder>> _all = Mirror(const [], _allOf);

  List<Mirror<Object?>> get mirrors => [_all];

  static Stream<List<ChatReminder>> _allOf(LocalNode node) =>
      mirrored(() => List.unmodifiable(node.runtime.cron.reminders()), [
        catalogChanges(node, const {Catalog.cron}),
      ]);

  @override
  Live<List<ChatReminder>> get all => _all.live;

  @override
  Future<void> forget(String id) => _link.change(_forgetting(id));

  static Future<void> Function(LocalNode node) _forgetting(String id) =>
      (node) async => node.runtime.cron.forgetReminder(id);
}
