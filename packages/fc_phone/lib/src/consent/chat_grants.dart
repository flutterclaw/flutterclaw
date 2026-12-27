import 'package:fc_core/fc_core.dart';

import '../phone/ability.dart';
import 'borrower.dart';
import 'lending_request.dart';

/// What the user has allowed until the end of a chat. In memory only, so a
/// restart of the app ends it.
final class ChatGrants {
  ChatGrants(this._clock);

  /// Nobody tells when a chat has ended.
  static const Duration lifetime = Duration(hours: 8);

  final Clock _clock;
  final Map<_ChatGrant, DateTime> _until = {};

  void add(LendingRequest request) {
    if (_grantOf(request) case final grant?) {
      _until[grant] = _clock.now().add(lifetime);
    }
  }

  bool covers(LendingRequest request) {
    final now = _clock.now();
    _until.removeWhere(
      // Also when somebody has set the clock back.
      (_, until) => !until.isAfter(now) || until.difference(now) > lifetime,
    );
    return _until.containsKey(_grantOf(request));
  }

  void removeWhere(
    bool Function(Borrower borrower, PhoneAbility ability, bool isChange) test,
  ) => _until.removeWhere(
    (grant, _) => test(grant.borrower, grant.ability, grant.isChange),
  );

  static _ChatGrant? _grantOf(LendingRequest request) {
    final chatId = request.chatId;
    return chatId == null
        ? null
        : (
            borrower: request.borrower,
            ability: request.action.ability,
            isChange: request.action.isChange,
            chatId: chatId,
          );
  }
}

typedef _ChatGrant = ({
  Borrower borrower,
  PhoneAbility ability,
  bool isChange,
  String chatId,
});
