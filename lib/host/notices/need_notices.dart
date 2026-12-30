import 'package:fc_client/fc_client.dart' show QuestionAsk;
import 'package:fc_runtime/fc_runtime.dart' show HostNotice, NoticeKind;

import '../../app/needs_you.dart';
import '../../app/state/preferences.dart' show Preference;
import 'notice_board.dart';
import 'notice_maker.dart';

/// One notification for everything that waits for the user, as long as it waits
/// and the app is not on the screen. In the app, the inbox shows the same.
///
/// A request of an agent of this phone arrives here twice: at once from the
/// agent, and with all its details from the list the inbox shows, which exists
/// only when the app has started completely.
final class NeedNotices {
  NeedNotices(
    this._board,
    this._maker, {
    required this._isForeground,
    required this._memory,
    required this._notifiesAbout,
    required this._now,
  });

  /// Strangers can ask to be let in as often as they like. All of them are shown,
  /// but the phone makes a sound for one of them in this time.
  static const Duration pauseBetweenStrangers = Duration(minutes: 2);

  final NoticeBoard _board;
  final NoticeMaker _maker;
  final bool Function() _isForeground;

  /// Whether the user wants to hear about a machine.
  final bool Function(String machineId) _notifiesAbout;
  final DateTime Function() _now;
  DateTime? _lastStranger;

  /// Which ones are visible, for the next process.
  final Preference<String?> _memory;

  /// Null until the app knows.
  Map<String, Need>? _needs;
  final Map<String, HostNotice> _early = {};
  final Set<String> _shown = {};

  /// Those the user has heard or seen already.
  final Set<String> _known = {};

  /// Those the user has just answered in a notification.
  final Set<String> _answered = {};
  late final Set<String> _leftovers = {
    ...?_memory.value?.split('\n').where((id) => id.isNotEmpty),
  };

  bool isShown(String id) => _shown.contains(id);

  /// An agent of this phone waits.
  void show(HostNotice notice) {
    _early[_maker.idOfHost(notice)] = notice;
    review();
  }

  /// It does not wait any more.
  void dismiss(String promptNotice) {
    for (final MapEntry(:key, :value) in _early.entries.toList()) {
      if (value.id != promptNotice) continue;
      _early.remove(key);
      // The list follows in a moment. Until then it must not bring it back.
      _answered.addAll(_listed(key));
    }
    review();
  }

  /// Everything that waits, from all machines.
  void take(List<Need> needs) {
    final isFirst = _needs == null;
    final before = _early.keys.where((id) => _listed(id).isNotEmpty).toList();
    _needs = {for (final need in needs) _maker.idOf(need): need};
    // The agent says so itself in a moment. Until then its first word about it
    // must not take the place of what is settled.
    for (final id in before) {
      if (_listed(id).isEmpty) _early.remove(id);
    }
    _board.setBadge(needs.length);
    if (isFirst) _forgetLeftovers();
    review();
  }

  /// What a process that is gone has left. Requests of other machines may still
  /// be open; those are removed when the machine or the user says so.
  void _forgetLeftovers() {
    final phone = _maker.idOfAskHere('');
    for (final id in _leftovers.toList()) {
      if (id.startsWith('ask:') && !id.startsWith(phone)) continue;
      _leftovers.remove(id);
      if (!_shown.contains(id)) _board.dismiss(id);
    }
  }

  /// The user has answered [id], which the system has removed therefore. Nothing
  /// is shown while the answer is on its way.
  void answering(String id) {
    _shown.remove(id);
    _leftovers.remove(id);
    _answered.add(id);
    _remember();
  }

  /// The answer did not arrive: the agent still waits.
  void notAnswered(String id) {
    if (_answered.remove(id)) review();
  }

  /// Compares what is visible with what should be. Call it when the app came or
  /// went, and when names, the language or the settings changed.
  void review() {
    final needs = _needs ?? const {};
    _answered.removeWhere(
      (id) => !needs.containsKey(id) && !_early.containsKey(id),
    );
    if (_isForeground()) {
      // The user sees them here. When they leave, none is news any more.
      _known.addAll([...needs.keys, ..._early.keys]);
      for (final id in {..._shown, ..._leftovers}) {
        _board.dismiss(id);
      }
      _shown.clear();
      _leftovers.clear();
      return _remember();
    }
    final wanted = <String>{};
    for (final MapEntry(key: id, value: need) in needs.entries) {
      if (_answered.contains(id) || !_isWanted(need)) continue;
      final notice = _maker.ofNeed(
        need,
        isSilent: _isKnown(id) || _isStranger(need) && _isPause(),
      );
      if (notice == null) continue;
      wanted.add(id);
      _board.show(notice);
    }
    for (final MapEntry(key: id, value: notice) in _early.entries) {
      if (_listed(id).isNotEmpty || _answered.contains(id)) continue;
      wanted.add(id);
      final isSilent =
          _known.contains(id) || notice.kind == NoticeKind.sender && _isPause();
      _board.show(_maker.ofHost(notice, isSilent: isSilent));
    }
    _shown.where((id) => !wanted.contains(id)).toList().forEach(_board.dismiss);
    _shown
      ..clear()
      ..addAll(wanted);
    _leftovers.removeAll(wanted);
    _known
      ..addAll(wanted)
      ..retainWhere((id) => wanted.contains(id) || needs.containsKey(id));
    _remember();
  }

  /// The ids under which the list has what the agent said as [id]. Questions
  /// that belong together can be there one after the other, each under a longer
  /// id.
  Iterable<String> _listed(String id) => [
    for (final MapEntry(key: listed, value: need) in {...?_needs}.entries)
      if (listed == id ||
          need is AskNeed &&
              need.ask is QuestionAsk &&
              listed.startsWith('$id-'))
        listed,
  ];

  /// Whether the user has heard of [id], maybe in the first words of the agent.
  bool _isKnown(String id) =>
      _known.contains(id) ||
      _early.keys.any(
        (first) => _known.contains(first) && _listed(first).contains(id),
      );

  static bool _isStranger(Need need) => switch (need) {
    SignInNeed() || PairingNeed() || HelperNeed() || SenderNeed() => true,
    AskNeed() || LendingNeed() => false,
  };

  /// Whether a stranger was heard a moment ago. If not, this one is.
  bool _isPause() {
    final now = _now();
    final since = _lastStranger == null ? null : now.difference(_lastStranger!);
    // A clock that was turned back must not keep the phone silent.
    if (since != null && !since.isNegative && since < pauseBetweenStrangers) {
      return true;
    }
    _lastStranger = now;
    return false;
  }

  bool _isWanted(Need need) => switch (need) {
    AskNeed(:final ask) => _notifiesAbout(ask.chat.machineId),
    LendingNeed(:final lending) => _notifiesAbout(
      lending.request.borrower.machineId,
    ),
    // They want to come in to this phone.
    SignInNeed() || PairingNeed() || HelperNeed() => true,
    // The inbox has the question, and about one person it is news once.
    SenderNeed(:final request) => !request.wasAsked,
  };

  void _remember() {
    final ids = {..._leftovers, ..._shown}.join('\n');
    if ((_memory.value ?? '') != ids) _memory.value = ids;
  }
}
