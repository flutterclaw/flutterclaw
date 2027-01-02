import 'dart:async';

import 'package:fc_client/fc_client.dart';

import 'chat_acts.dart';

/// Leads the user from a chat to the one in which the machine answers what they
/// wrote here. When they are elsewhere at that moment, it happens when they come
/// back.
final class Following {
  Following(this._acts) : _known = _acts.handle.details.value.continuesIn {
    _details = _acts.handle.details.changes.listen(_onDetails);
    _acts.isLookedAt.addListener(_follow);
  }

  final ChatActs _acts;
  late final StreamSubscription<ChatDetails> _details;

  /// Where nobody has been led yet.
  ChatRef? _next;

  /// The one that is known. A chat that is opened again can still name where the
  /// last message went, and that is no reason to leave it.
  ChatRef? _known;

  void _onDetails(ChatDetails details) {
    final target = details.continuesIn;
    if (target == _known) return;
    _next = _known = target;
    _follow();
  }

  void _follow() {
    final next = _next;
    if (next == null || !_acts.isLookedAt.value) return;
    _next = null;
    _acts.openHelper(next.chatId);
  }

  void close() {
    unawaited(_details.cancel());
    _acts.isLookedAt.removeListener(_follow);
  }
}
