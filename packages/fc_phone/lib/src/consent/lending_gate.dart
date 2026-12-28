import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import '../phone/ability.dart';
import '../phone/phone.dart';
import '../phone/phone_error.dart';
import 'borrower.dart';
import 'card_pace.dart';
import 'chat_grants.dart';
import 'lending_card.dart';
import 'lending_refused.dart';
import 'lending_request.dart';
import 'lending_rules.dart';
import 'problem_words.dart';
import 'sqlite_lending_history.dart';
import 'visible_text.dart';

/// The way from an agent of another machine to this phone. There is no other.
///
/// It asks the rules at the moment of the request, then the user if the rules
/// say so, then the system for its permission, and writes the history.
final class LendingGate {
  LendingGate({
    required this._phone,
    required this._book,
    required this._history,
    required this._ask,
    Clock clock = const SystemClock(),
    this._phrases = inEnglish,
    this.longestWait = const Duration(minutes: 10),
  }) : _chats = ChatGrants(clock),
       _pace = CardPace(clock) {
    _subscription = _book.changes.listen(_onChange);
  }

  static final Logger _log = Logger('fc.phone.lending');

  /// Requests of one machine that may wait for the user.
  static const int maxWaiting = 32;

  /// Characters on a card. Nobody can agree to what they cannot read, so this is
  /// more than any note or notification may have.
  static const int _maxDetail = 20000;

  final Phone _phone;
  final LendingBook _book;
  final SqliteLendingHistory _history;
  final AskAboutLending _ask;
  final PhrasesNow _phrases;

  /// How long a card stays at most, for requests that never end by themselves.
  final Duration longestWait;
  final ChatGrants _chats;
  final CardPace _pace;
  final Map<CardLane, LendingCard> _cards = {};
  final Set<_Passage> _passages = {};
  late final StreamSubscription<String> _subscription;
  bool _isClosed = false;

  /// Does [act] if [request] is allowed, and returns what it returns.
  ///
  /// [act] gets the rules at that moment, and a token that also fires when the
  /// user takes the permission back. [describe] can replace the detail of the
  /// request by what it really is about, such as the title that belongs to an
  /// id; it is only called when the app may read that.
  ///
  /// [begin] is awaited before a change, when nothing can keep it from being made
  /// any more. What it throws keeps [act] from being called.
  ///
  /// Throws [LendingRefused], [CancelledException] once [cancel] has fired, and
  /// whatever [act] throws.
  Future<T> pass<T>(
    LendingRequest request,
    Future<T> Function(LendingRules rules, CancelToken cancel) act, {
    CancelToken? cancel,
    Future<String?> Function(LendingRules rules)? describe,
    Future<void> Function()? begin,
  }) async {
    final passage = _Passage(request, (cancel ?? CancelToken.never).child());
    _passages.add(passage);
    try {
      if (describe != null && _accessOf(request) != Access.off) {
        passage.request = await _described(passage, describe);
      }
      final result = await _go(passage, act, begin);
      _note(passage, LendingOutcome.done);
      return result;
    } on LendingRefused catch (refused) {
      _note(
        passage,
        refused.refusal == Refusal.unanswered
            ? LendingOutcome.unanswered
            : LendingOutcome.refused,
      );
      rethrow;
    } on CancelledException {
      if (passage.isActing) {
        _note(passage, LendingOutcome.failed, (say) => say('It was canceled.'));
      } else {
        _note(passage, LendingOutcome.unanswered);
      }
      // By the user and not by whoever has asked.
      if (!(cancel?.isCancelled ?? false) && !_isClosed) {
        throw LendingRefused(
          _accessOf(passage.request) == Access.off
              ? Refusal.notShared
              : Refusal.declined,
        );
      }
      rethrow;
    } on Object catch (error) {
      _note(
        passage,
        LendingOutcome.failed,
        (say) => problemInWords(say, error),
      );
      rethrow;
    } finally {
      _passages.remove(passage);
      passage.cancel.dispose();
    }
  }

  Future<T> _go<T>(
    _Passage passage,
    Future<T> Function(LendingRules rules, CancelToken cancel) act,
    Future<void> Function()? begin,
  ) async {
    final token = passage.cancel;
    final ability = passage.request.action.ability;
    var isAllowed = passage.request.isAllowed;
    var isReady = false;
    // The rules can change during every wait, so they are read after each.
    while (true) {
      token.throwIfCancelled();
      switch (_accessOf(passage.request)) {
        case Access.off:
          throw const LendingRefused(Refusal.notShared);
        case Access.ask when !isAllowed && !_chats.covers(passage.request):
          // No question to which *yes* would not help.
          if (!_phone.abilities.contains(ability) ||
              _phone.permission(ability) == PermissionState.denied) {
            await _phone.ensure(ability);
          }
          isAllowed = await _askUser(passage);
          continue;
        case Access.ask || Access.on:
      }
      if (isReady) break;
      await token.race(_phone.ensure(ability));
      isReady = true;
    }
    if (begin != null && passage.request.action.isChange) {
      await begin();
      token.throwIfCancelled();
      if (_accessOf(passage.request) == Access.off) {
        throw const LendingRefused(Refusal.notShared);
      }
    }
    passage.isActing = true;
    final rules = _book.rulesOf(passage.request.borrower);
    final work = act(rules, token);
    if (passage.request.action.isChange) return work;
    final result = await token.race(work);
    if (_accessOf(passage.request) == Access.off) {
      throw const LendingRefused(Refusal.notShared);
    }
    return result;
  }

  Access _accessOf(LendingRequest request) =>
      _isClosed || !_book.isLent(request.borrower.machineId)
      ? Access.off
      : _book.rulesOf(request.borrower).accessTo(request.action);

  Future<LendingRequest> _described(
    _Passage passage,
    Future<String?> Function(LendingRules rules) describe,
  ) async {
    final request = passage.request;
    final state = _phone.permission(request.action.ability);
    if (!_phone.abilities.contains(request.action.ability) ||
        (state != PermissionState.granted &&
            state != PermissionState.limited)) {
      return request;
    }
    try {
      final detail = await passage.cancel.race(
        describe(_book.rulesOf(request.borrower)),
      );
      return detail == null ? request : request._about(detail);
    } on PhoneUnavailable {
      return request;
    } on PhoneFailed {
      return request;
    }
  }

  /// Returns true if this request is allowed now, and false if the rules have
  /// to be read again.
  Future<bool> _askUser(_Passage passage) async {
    final request = passage.request;
    final lane = (
      borrower: request.borrower,
      ability: request.action.ability,
      isChange: request.action.isChange,
    );
    final waiting = _passages.where(
      (p) =>
          !p.isActing &&
          p.request.borrower.machineId == lane.borrower.machineId,
    );
    if (waiting.length > maxWaiting) {
      throw const PhoneUnavailable(
        Obstacle.busy,
        'Too many requests are waiting for the user already.',
      );
    }
    final open = _cards[lane];
    if (open == null && !_pace.takes(lane.borrower.machineId)) {
      throw const PhoneUnavailable(
        Obstacle.busy,
        'The user did not agree to the last requests. Do not ask again for '
        'some minutes.',
      );
    }
    final card = open ?? (_cards[lane] = _show(lane, request));
    final end = await card.wait(request, passage.cancel);
    return switch (end) {
      CardEnd.once => card.grants(request),
      CardEnd.refused when card.isAbout(request) => throw const LendingRefused(
        Refusal.declined,
      ),
      CardEnd.unanswered when card.isAbout(request) =>
        throw const LendingRefused(Refusal.unanswered),
      _ => false,
    };
  }

  LendingCard _show(CardLane lane, LendingRequest request) {
    final card = LendingCard(request);
    final timer = Timer(longestWait, () => card.close(CardEnd.unanswered));
    // A card is closed here whatever the reason, so that the next can come.
    card.cancel.onCancel((_) {
      timer.cancel();
      if (identical(_cards[lane], card)) _cards.remove(lane);
    });
    unawaited(_answer(card, request));
    return card;
  }

  Future<void> _answer(LendingCard card, LendingRequest request) async {
    final action = request.action;
    final isShell = action.ability == PhoneAbility.shell;
    final LendingAnswer answer;
    try {
      answer = await _ask(request._shown(_maxDetail, _phrases()), card.cancel);
    } on CancelledException {
      return card.close(CardEnd.unanswered);
    } on Object catch (error, stack) {
      _log.severe('Asking the user failed', error.runtimeType, stack);
      return card.close(CardEnd.unanswered);
    }
    // Too late: the request has gone, or the rules have decided.
    if (!card.isOpen) return;
    if (answer != LendingAnswer.refuse && answer != LendingAnswer.never) {
      _pace.isWelcome(request.borrower.machineId);
    }
    switch (answer) {
      case LendingAnswer.refuse:
        card.close(CardEnd.refused);
      case LendingAnswer.forThisChat when request.chatId != null:
        _chats.add(request);
        card.close(CardEnd.decided);
      case LendingAnswer.always when !isShell:
        await _decide(request, isAlways: true);
        // If it could not be remembered, it holds this time.
        card.close(CardEnd.once);
      case LendingAnswer.never:
        await _decide(request, isAlways: false);
        card.close(CardEnd.refused);
      case LendingAnswer.once ||
          LendingAnswer.forThisChat ||
          LendingAnswer.always:
        card.close(CardEnd.once);
    }
  }

  Future<void> _decide(LendingRequest request, {required bool isAlways}) async {
    final action = request.action;
    final rules = _book.rulesOf(request.borrower);
    final before = rules[action.ability];
    final access = !isAlways
        ? AbilityAccess.off
        : action.isChange
        ? AbilityAccess(look: before.look, change: Access.on)
        : AbilityAccess(look: Access.on, change: before.change);
    try {
      // The change closes the card, because the rules decide from now on.
      await _book.setRules(
        request.borrower,
        rules.withAccess(action.ability, access),
      );
    } on Exception catch (error, stack) {
      _log.severe('A decision was not stored', error.runtimeType, stack);
    }
  }

  void _onChange(String machineId) {
    _chats.removeWhere(
      (borrower, ability, isChange) =>
          borrower.machineId == machineId &&
          (!_book.isLent(machineId) ||
              _halfOf(borrower, ability, isChange) != Access.ask),
    );
    for (final MapEntry(key: lane, value: card) in _cards.entries.toList()) {
      if (lane.borrower.machineId == machineId &&
          _accessOf(card.subject) != Access.ask) {
        card.close(CardEnd.decided);
      }
    }
    for (final passage in _passages.toList()) {
      if (passage.isActing &&
          passage.request.borrower.machineId == machineId &&
          _accessOf(passage.request) == Access.off) {
        passage.cancel.cancel('No longer shared');
      }
    }
  }

  Access _halfOf(Borrower borrower, PhoneAbility ability, bool isChange) {
    final access = _book.rulesOf(borrower)[ability];
    return isChange ? access.change : access.look;
  }

  void _note(
    _Passage passage,
    LendingOutcome outcome, [
    String Function(Phrases say)? problem,
  ]) {
    final request = passage.request;
    // Nothing happened, and the user may have deleted everything about it.
    if (outcome != LendingOutcome.done &&
        !_book.isLent(request.borrower.machineId)) {
      return;
    }
    final say = _phrases();
    try {
      _history.add(
        request._shown(500, say),
        outcome,
        problem: problem?.call(say),
      );
    } on Exception catch (error, stack) {
      // It is done; the answer goes out all the same.
      _log.severe('The history was not written', error.runtimeType, stack);
    }
  }

  /// Takes every card away and stops what runs.
  Future<void> close() async {
    _isClosed = true;
    for (final card in _cards.values.toList()) {
      card.close(CardEnd.unanswered);
    }
    for (final passage in _passages.toList()) {
      passage.cancel.cancel('Closed');
    }
    await _subscription.cancel();
  }
}

/// A request on its way.
final class _Passage {
  _Passage(this.request, this.cancel);

  LendingRequest request;
  final CancelToken cancel;
  bool isActing = false;
}

extension on LendingRequest {
  LendingRequest _about(String? detail) => LendingRequest(
    borrower: borrower,
    action: action,
    detail: detail,
    from: from,
    to: to,
    chatId: chatId,
    isAllowed: isAllowed,
  );

  /// As the user reads it.
  LendingRequest _shown(int limit, Phrases say) => _about(switch (detail) {
    null => null,
    final text => visibleText(text, limit: limit, say: say),
  });
}
