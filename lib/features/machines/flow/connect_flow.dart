import 'dart:async';

import 'package:fc_client/fc_client.dart';
import 'package:flutter/foundation.dart';

import 'remedy.dart';

/// Where the user is on the way to a machine.
@immutable
sealed class ConnectStep {
  const ConnectStep();
}

/// What is the address?
final class AskAddress extends ConnectStep {
  const AskAddress({this.input = '', this.trouble});

  /// What was tried last. May contain a key, so it is not put into a log.
  final String input;
  final Trouble? trouble;
}

/// Somebody is asked at the address.
final class LookingAround extends ConnectStep {
  const LookingAround(this.input);

  final String input;
}

/// The machine is there. The user decides whether and how to get in.
final class AtTheDoor extends ConnectStep {
  const AtTheDoor(this.door, this.way, {this.trouble});

  final Door door;
  final SignInWay way;

  /// Why the last try did not work.
  final Trouble? trouble;
}

/// The machine is being asked for access.
final class GettingIn extends ConnectStep {
  const GettingIn(this.door, this.way, this.state);

  final Door door;
  final SignInWay way;
  final SignInState state;
}

final class Connected extends ConnectStep {
  const Connected(this.machine);

  final Machine machine;
}

/// What is known about a machine before it lets this phone in.
@immutable
final class Door {
  const Door({
    required this.kind,
    required this.name,
    required this.ways,
    this.found,
  });

  Door.of(FoundMachine this.found, {String? name})
    : kind = found.kind,
      name = name ?? found.name,
      ways = found.ways.isEmpty ? const [SignInWay.none] : found.ways;

  /// Of a machine this app knows already, as it was the last time. What it does
  /// not have is passed over, see [ConnectFlow].
  Door.again(Machine machine)
    : kind = machine.kind,
      name = machine.info.value.name,
      ways = switch (machine.info.value.signInWays) {
        [] => const [SignInWay.browser, SignInWay.key],
        final ways => ways,
      },
      found = null;

  final MachineKind kind;
  final String name;

  /// Best first, never empty.
  final List<SignInWay> ways;

  /// Null for a machine that is known.
  final FoundMachine? found;

  /// Whether what the user gave is enough for [way].
  bool hasSecretFor(SignInWay way) =>
      found?.secret != null &&
      (way == SignInWay.key || way == SignInWay.setupCode);
}

/// The way to a machine: from an address or a code to a sign-in.
///
/// Every step can be left at once: what is still going on is given up, and its
/// answer is ignored when it comes too late.
final class ConnectFlow extends ChangeNotifier {
  /// To a machine that is new to this app.
  ConnectFlow.toNew({required this._fleet, required this._browse})
    : _known = null,
      _isMoving = false,
      _step = const AskAddress();

  /// To [machine], which is at another address now.
  ConnectFlow.moving(
    Machine machine, {
    required this._fleet,
    required this._browse,
  }) : _known = machine,
       _isMoving = true,
       _step = AskAddress(input: machine.info.value.address ?? '');

  /// To [machine], whose sign-in has ended.
  ConnectFlow.again(
    Machine machine, {
    required this._fleet,
    required this._browse,
  }) : _known = machine,
       _isMoving = false {
    final door = Door.again(machine);
    _step = AtTheDoor(door, door.ways.first);
  }

  final Fleet _fleet;
  final OpenBrowser _browse;
  final Machine? _known;

  /// Whether the known machine gets another address.
  final bool _isMoving;

  late ConnectStep _step;
  SignIn? _signIn;
  StreamSubscription<SignInState>? _signInStates;
  bool _isClosed = false;

  /// The step that waits for an answer. Answers to earlier ones are ignored.
  int _turn = 0;

  ConnectStep get step => _step;

  /// The machine that gets another address.
  Machine? get moving => _isMoving ? _known : null;

  /// Whether [back] leads to an earlier step instead of out of the flow.
  bool get canGoBack => switch (_step) {
    LookingAround() || GettingIn() => true,
    AtTheDoor() => _asksForAddress,
    AskAddress() || Connected() => false,
  };

  bool get _asksForAddress => _known == null || _isMoving;

  void _go(ConnectStep next) {
    _turn++;
    _step = next;
    notifyListeners();
  }

  /// Finds out what [input] leads to.
  Future<void> look(String input) async {
    final clean = input.trim();
    if (clean.isEmpty || _isClosed || !_asksForAddress) return;
    _stopSignIn();
    _go(LookingAround(clean));
    final turn = _turn;
    ConnectStep next;
    try {
      final found = await _fleet.identify(clean);
      final door = Door.of(found, name: moving?.info.value.name);
      if (_isMoving) {
        if (_isClosed || turn != _turn) return;
        if (found.kind != _known?.kind) {
          throw const Trouble(TroubleKind.otherMachine);
        }
        // The key it has may be enough.
        return _begin(door, SignInWay.none);
      }
      next = AtTheDoor(door, door.ways.first, trouble: found.warning);
    } on Trouble catch (trouble) {
      next = AskAddress(input: clean, trouble: trouble);
    } on Exception catch (error) {
      next = AskAddress(
        input: clean,
        trouble: Trouble(TroubleKind.broken, detail: '${error.runtimeType}'),
      );
    }
    if (!_isClosed && turn == _turn) _go(next);
  }

  /// Another way in.
  void choose(SignInWay way) {
    if (_step case AtTheDoor(:final door) when door.ways.contains(way)) {
      _go(AtTheDoor(door, way));
    }
  }

  /// Asks for access in the chosen way. [key] is what the user typed.
  void signIn({String? key}) {
    final step = _step;
    if (step is! AtTheDoor || _isClosed) return;
    final AtTheDoor(:door, :way) = step;
    final typed = key?.trim() ?? '';
    final given = typed.isEmpty ? null : typed;
    if (way == SignInWay.key && given == null && !door.hasSecretFor(way)) {
      return;
    }
    _begin(door, way, given);
  }

  void _begin(Door door, SignInWay way, [String? given]) {
    _stopSignIn();
    final SignIn attempt;
    if (_known case final machine? when _isMoving) {
      attempt = _fleet.readdress(
        machine.id,
        door.found!,
        way,
        key: given ?? door.found!.secret,
        openBrowser: _browse,
      );
    } else if (_known case final machine?) {
      attempt = _fleet.signInAgain(
        machine.id,
        way,
        key: given,
        openBrowser: _browse,
      );
    } else {
      attempt = _fleet.signIn(
        door.found!,
        way,
        key: given ?? door.found!.secret,
        openBrowser: _browse,
      );
    }
    _signIn = attempt;
    _signInStates = attempt.state.changes.listen(
      (state) => _follow(attempt, door, way, state),
    );
    _follow(attempt, door, way, attempt.state.value);
  }

  void _follow(SignIn attempt, Door door, SignInWay way, SignInState state) {
    if (_isClosed || !identical(attempt, _signIn)) return;
    switch (state) {
      case SignInDone(:final machine):
        _forgetSignIn();
        _go(Connected(machine));
      case SignInFailed(:final trouble):
        _forgetSignIn();
        _go(_afterFailure(door, way, trouble));
      case SignInConnecting() || SignInInBrowser() || SignInWaitsForApproval():
        _go(GettingIn(door, way, state));
    }
  }

  ConnectStep _afterFailure(Door door, SignInWay way, Trouble trouble) {
    if (_isMoving && way == SignInWay.none) {
      return remedyFor(trouble) is SignInThere
          ? AtTheDoor(door, door.ways.first)
          : AskAddress(input: door.found?.address ?? '', trouble: trouble);
    }
    if (_isMoving && trouble.kind == TroubleKind.otherMachine) {
      return AskAddress(input: door.found?.address ?? '', trouble: trouble);
    }
    if (way == SignInWay.setupCode && _isCodeSpent(trouble.kind)) {
      // Whatever the machine said, a code works once.
      return AskAddress(
        trouble: Trouble(TroubleKind.codeExpired, detail: trouble.detail),
      );
    }
    // The way does not exist there: the next one, without a word about it.
    if (trouble.kind == TroubleKind.unsupported) {
      final next = door.ways.indexOf(way) + 1;
      if (next < door.ways.length) return AtTheDoor(door, door.ways[next]);
    }
    return AtTheDoor(door, way, trouble: trouble);
  }

  static bool _isCodeSpent(TroubleKind kind) => switch (kind) {
    TroubleKind.codeExpired ||
    TroubleKind.rejected ||
    TroubleKind.signInNeeded ||
    TroubleKind.signedOut => true,
    _ => false,
  };

  /// Gives up what is going on and shows the step before it.
  void back() {
    switch (_step) {
      case LookingAround(:final input):
        _go(AskAddress(input: input));
      case GettingIn(:final door, way: SignInWay.none) when _isMoving:
        _stopSignIn();
        _go(AskAddress(input: door.found?.address ?? ''));
      case GettingIn(:final door, :final way):
        _stopSignIn();
        _go(AtTheDoor(door, way));
      case AtTheDoor() when _asksForAddress:
        // The input is not repeated: it may be a code that is used up.
        _go(const AskAddress());
      case AtTheDoor() || AskAddress() || Connected():
        break;
    }
  }

  void _stopSignIn() {
    final attempt = _signIn;
    _forgetSignIn();
    attempt?.cancel();
  }

  void _forgetSignIn() {
    _signIn = null;
    unawaited(_signInStates?.cancel());
    _signInStates = null;
  }

  @override
  void dispose() {
    _isClosed = true;
    _stopSignIn();
    super.dispose();
  }
}
