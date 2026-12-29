import 'dart:async';

import '../../app/state/preferences.dart' show Preference;
import '../../features/accounts/account_facts.dart';
import '../../local/this_phone.dart'
    show ChannelFault, ChannelView, Live, ProviderView;

/// What does not work until the user does something about it, and what does.
/// Of everything in neither, such as what tries again, nobody knows yet. What is
/// not even among [all] was removed.
typedef Standing<T extends Object> = ({
  Map<String, T> broken,
  Set<String> fine,
  Set<String> all,
});

/// Tells the user once of each thing that cannot go on without them. On a phone
/// that nobody uses nobody would notice it: whoever writes there gets no answer.
///
/// A notification stays until the thing is repaired. Whoever opened the app may
/// have looked at something else there.
final class StandingNews<T extends Object> {
  StandingNews(
    this._all, {
    required this._read,
    required this._isVisible,
    required this._known,
    required this._tell,
    required this._takeBack,
  });

  final Live<List<T>> _all;
  final Standing<T> Function(List<T> all) _read;
  final Live<bool> _isVisible;

  /// The ids of those the user was told of. Outlives the process, which may
  /// start often until somebody has time for it.
  final Preference<String?> _known;
  final void Function(T thing) _tell;
  final void Function(String id) _takeBack;
  final List<StreamSubscription<Object?>> _listening = [];

  void start() {
    _listening
      ..add(_all.changes.listen((_) => _review()))
      // The app shows it while it is on the screen, and whoever leaves without
      // having mended it hears of it.
      ..add(_isVisible.changes.listen((_) => _review()));
    _review();
  }

  void _review() {
    final known = {...?_known.value?.split(' ')};
    final (:broken, :fine, :all) = _read(_all.value);
    if (!_isVisible.value) {
      for (final MapEntry(key: id, value: thing) in broken.entries) {
        if (known.add(id)) _tell(thing);
      }
    }
    // Until the agents have started, there is nothing at all.
    final gone = all.isEmpty ? const <String>{} : known.difference(all);
    for (final id in {...fine, ...gone}) {
      if (known.remove(id)) _takeBack(id);
    }
    _known.value = known.isEmpty ? null : known.join(' ');
  }

  Future<void> close() async {
    for (final subscription in _listening) {
      await subscription.cancel();
    }
  }
}

/// The agents themselves tell of a link that is over, with words of their own.
Standing<ChannelView> standingOfMessengers(List<ChannelView> channels) {
  const toldByAgents = {ChannelFault.linkEnded, ChannelFault.accountBlocked};
  bool needsUser(ChannelView channel) =>
      channel.isEnabled && channel.state == 'needs_attention';
  return (
    broken: {
      for (final channel in channels)
        if (needsUser(channel) && !toldByAgents.contains(channel.fault))
          channel.id: channel,
    },
    fine: {
      for (final channel in channels)
        if (!channel.isEnabled ||
            channel.state == 'connected' ||
            needsUser(channel) && toldByAgents.contains(channel.fault))
          channel.id,
    },
    all: {for (final channel in channels) channel.id},
  );
}

/// Accounts whose key is refused or whose credit is used up.
Standing<ProviderView> standingOfAccounts(List<ProviderView> accounts) => (
  broken: {
    for (final account in accounts)
      if (healthOf(account).needsUser) account.id: account,
  },
  fine: {
    for (final account in accounts)
      if (account.problem == null || !account.isConfigured) account.id,
  },
  all: {for (final account in accounts) account.id},
);
