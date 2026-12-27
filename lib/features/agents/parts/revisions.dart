import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show BuildContext;
import 'package:flutter_riverpod/flutter_riverpod.dart'
    show Provider, ProviderScope;

import '../../../app/services/app_services.dart';
import '../../../local/this_phone.dart';

/// Counts the changes to the documents, skills and files of the agents of this
/// phone.
///
/// They are read when a page needs them. A page that shows them passes the count
/// to `Loaded.about`, and so reads them again after every change: by the agent,
/// on another page, or by an undo after the page was closed and opened again.
final class AgentRevisions extends ChangeNotifier {
  AgentRevisions(PhoneAgents agents) {
    _changes = agents.changed.listen(touch);
  }

  late final StreamSubscription<String> _changes;
  final Map<String, int> _counts = {};
  bool _isOver = false;

  int of(String agentId) => _counts[agentId] ?? 0;

  /// Something of this agent is no longer what it was.
  void touch(String agentId) {
    // An undo can come later than everything else.
    if (_isOver) return;
    _counts[agentId] = of(agentId) + 1;
    notifyListeners();
  }

  @override
  void dispose() {
    _isOver = true;
    unawaited(_changes.cancel());
    super.dispose();
  }
}

final agentRevisions = Provider<AgentRevisions>((ref) {
  final revisions = AgentRevisions(ref.watch(thisPhoneProvider).agents);
  ref.onDispose(revisions.dispose);
  return revisions;
});

/// For widgets that keep their own subscription.
AgentRevisions revisionsOf(BuildContext context) =>
    ProviderScope.containerOf(context, listen: false).read(agentRevisions);
