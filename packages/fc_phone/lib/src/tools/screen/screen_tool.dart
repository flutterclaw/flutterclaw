import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:logging/logging.dart';

import '../../phone/ability.dart';
import '../../phone/phone.dart';
import '../../phone/phone_error.dart';
import '../../phone/screen_control.dart';
import '../phone_tool.dart';
import '../support/output.dart';
import 'agent_chats.dart';
import 'app_notes.dart';
import 'protected_apps.dart';
import 'screen_asking.dart';
import 'screen_card.dart';
import 'screen_deal.dart';
import 'screen_offer.dart';
import 'screen_opening.dart';
import 'screen_reach.dart';
import 'screen_report.dart';
import 'screen_session.dart';
import 'screen_step.dart';
import 'screen_steps.dart';

final Logger _log = Logger('fc.phone.screen');

/// Operates one app after the other on the screen of the phone, while the user
/// can watch, take the phone for a moment, and stop it.
///
/// The user is asked when an app is opened, and that answer is for this app
/// until the turn ends, or for longer when they say so. Every other action first
/// makes sure that one of those apps is in front.
final class ScreenTool extends PhoneTool implements OperatesScreen {
  ScreenTool({
    this._idle = const Duration(minutes: 2),
    this._echo = const Duration(seconds: 20),
    this._patience = const Duration(minutes: 4),
    this._notice = const Duration(seconds: 5),
    this._agentChats = const AgentChats(),
  });

  final AgentChats _agentChats;

  final Duration _idle;

  /// How long something the agent wrote in an app can be on its way.
  final Duration _echo;

  /// How long one call waits for the user to give the phone back.
  final Duration _patience;

  /// How long the bar is there before a routine does anything. Somebody can have
  /// the phone in their hands, and nobody has expected it.
  final Duration _notice;

  final Mutex _mutex = Mutex();
  final NamedApps _named = NamedApps();
  ScreenSession? _control;
  bool _isUserAsked = false;

  /// Turns whose control ended without the agent, the latest last.
  final Map<String, ScreenStop> _stopped = {};

  ScreenReach _reach = ScreenReach.nobody;
  Timer? _echoes;
  final StreamController<ScreenReach> _reaches = StreamController.broadcast(
    sync: true,
  );

  @override
  HostTool? offer(Phone phone) => offerScreen(phone);

  @override
  Future<ToolResult> run(ToolRequest request) async {
    final action = request.arguments.choice('action', screenActions.keys);
    try {
      return await request.wait(_mutex.run(() => _run(request, action)));
    } on CancelledException {
      // Whoever stopped the turn wants the phone back.
      unawaited(_mutex.run(() => _endOf(_turnOf(request))));
      rethrow;
    }
  }

  @override
  Future<ToolActionSummary> describe(ToolRequest request) async {
    final action = request.arguments.choice('action', screenActions.keys);
    return switch (action) {
      'open_app' => openingCard(
        request,
        _agentChats,
        _named,
        inFront: _control?.elsewhere,
        obstacle: _control == null ? await _lockOf(request) : null,
      ),
      'send' || 'pay' || 'confirm' => cardOfTouch(
        request,
        _begun(),
        ScreenDealKind.values.byName(action),
        _agentChats,
      ),
      'type_secret' => cardOfSecret(request, _begun()),
      _ => screenCard(request, action, _control?.seen),
    };
  }

  /// Why nothing can begin on a phone that is locked, or null.
  static Future<String?> _lockOf(ToolRequest request) async {
    try {
      await request.cancel.race(request.phone.screen.checkUnlocked());
      return null;
    } on PhoneUnavailable catch (locked) {
      return locked.message;
    }
  }

  ScreenSession _begun() =>
      _control ?? (throw const PhoneToolError('Begin with action open_app.'));

  Future<ToolResult> _run(ToolRequest request, String action) async {
    request.cancel.throwIfCancelled();
    final turn = _turnOf(request);
    _checkNotStopped(turn);
    _control?.timer?.cancel();
    try {
      return switch (action) {
        'apps' => await _apps(request),
        'open_app' => await _open(request, turn),
        _ => await _act(_controlOf(turn), request, action),
      };
    } on ScreenRests {
      return const ToolResult(text: ScreenSteps.asked);
    } on PhoneUnavailable {
      // The system refuses everything after a stop, in its own words.
      _checkNotStopped(turn);
      rethrow;
    } finally {
      _control?.isUnderWay = false;
      // From the end of the call: it can have waited for the user for longer.
      _keepAlive();
    }
  }

  static Future<ToolResult> _act(
    ScreenSession control,
    ToolRequest request,
    String action,
  ) {
    final args = request.arguments;
    // Read first, so that nothing is done when one of them makes no sense.
    final row = action == 'do' ? ScreenStep.listIn(args) : null;
    final steps = ScreenSteps(control, request);
    return row != null
        ? steps.row(row)
        : action == 'look'
        ? steps.look()
        : steps.one(ScreenStep(action, args));
  }

  void _checkNotStopped(String turn) {
    if (_stopped[turn] case final why?) {
      throw PhoneToolError(ScreenSession.wordsFor(why));
    }
  }

  ScreenSession _controlOf(String turn) {
    final control = _control;
    if (control != null && control.turn == turn) return control;
    throw const PhoneToolError(
      'Begin with action open_app, so that the user can allow the app.',
    );
  }

  /// Ends the control when the turn that has it is over. Should nobody tell, it
  /// ends after a while without use.
  @override
  Future<void> endTurn(String turnId) async {
    if (_control?.turnId == turnId) await _end();
  }

  @override
  Future<void> beginAnew() async {
    _isUserAsked = false;
    await _end();
  }

  @override
  Future<void> close() async {
    await _end();
    _echoes?.cancel();
    await _reaches.close();
  }

  static String _turnOf(ToolRequest request) =>
      '${request.context.sessionId}\n'
      '${request.context.turnId ?? request.context.callId}';

  Future<ToolResult> _apps(ToolRequest request) async {
    final apps = await ScreenOpening.listed(
      request,
      isAll: request.arguments.flag('all') ?? false,
    );
    return ToolResult(
      text: [
        for (final app in apps)
          if (!isProtected(app))
            '${oneLineOf(app.name, 60)}'
                '${app.care == null ? '' : ' (the user decides about it on the phone)'}',
      ].join('\n'),
    );
  }

  Future<ToolResult> _open(ToolRequest request, String turn) async {
    final task = revealed(
      oneLineOf(request.arguments.require('task', max: 200), 200),
    );
    final cancel = request.cancel;
    final phone = request.phone;
    final opening = await ScreenOpening.of(request, request.arguments);
    final callId = request.context.callId;
    if (opening.found.isNotEmpty) _named.check(callId, opening.found);
    await request.need(PhoneAbility.screen);
    final isNew = _control?.turn != turn;
    final control = await _begin(request, turn);
    control.checkNotStopped();
    cancel.throwIfCancelled();
    await phone.screen.show(task);
    if (isNew && request.context.principal.surface == Surface.scheduled) {
      await cancel.race(control.standBy(_notice));
      control.checkNotStopped();
    }
    if (opening.found.isNotEmpty) {
      // Before anything can be done there.
      _reachTo(opening.reach);
      control.people.addAll(opening.targetsWithout(_agentChats));
      await control.allow(ScreenOpening.allowing(opening.found));
      await control.turnToAct(cancel);
      control.isUnderWay = true;
      await opening.go(control, request);
    } else {
      await control.look(cancel);
      if (control.unseen case final why?) throw PhoneToolError(why);
      // Null when it is one that was allowed before.
      if (control.elsewhere case final view?) {
        final app = ScreenOpening.inFront(
          view,
          await ScreenOpening.listed(request),
        );
        _named.check(callId, [app]);
        _reachTo(reachOf(app));
        await control.allow(ScreenOpening.allowing([app]));
        await control.look(cancel);
      }
    }
    control.told = null;
    final shown = await ScreenReport(control, request).all();
    return shown.withNotes([
      for (final app in opening.found)
        if (control.noted.add(app.id))
          if (noteOf(app.id) case final note?)
            'About ${oneLineOf(app.name, 60)}: $note',
    ]);
  }

  /// The control that [turn] has, or a new one.
  Future<ScreenSession> _begin(ToolRequest request, String turn) async {
    final context = request.context;
    final screen = request.phone.screen;
    if (_control case final control?) {
      if (control.turn == turn) return control;
      if (control.agentId != context.agentId ||
          control.sessionId != context.sessionId) {
        throw const PhoneToolError(
          'Another conversation is operating the screen. Try again later.',
        );
      }
      // The turn before did not tell that it ended.
      await _end();
    }
    final begun = _control = ScreenSession(
      screen,
      turn: turn,
      turnId: context.turnId,
      agentId: context.agentId,
      sessionId: context.sessionId,
      patience: _patience,
      agentChats: _agentChats,
      clock: request.clock,
    )..isUserAsked = _isUserAsked;
    _echoes?.cancel();
    try {
      await screen.begin(
        agent: request.askedBy,
        onStopped: (why) => _onStopped(begun, why),
      );
      if (_isUserAsked) await screen.waitForUser(isWaiting: true);
    } on Object {
      if (identical(_control, begun)) {
        _control = null;
        _fade();
      }
      rethrow;
    }
    return begun;
  }

  void _onStopped(ScreenSession control, ScreenStop why) {
    if (control.isOver) return;
    control.stopped(why);
    if (identical(_control, control)) _control = null;
    _fade();
    _stopped[control.turn] = why;
    if (_stopped.length > 20) _stopped.remove(_stopped.keys.first);
  }

  void _keepAlive() {
    final control = _control;
    if (control == null || control.isOver) return;
    control.timer?.cancel();
    // Whoever is asked something may take their time.
    if (_isUserAsked) return;
    control.timer = Timer(_idle, () => unawaited(_mutex.run(_endIfIdle)));
  }

  Future<void> _endIfIdle() async {
    if (_isUserAsked || (_control?.timer?.isActive ?? true)) return;
    await _end();
  }

  Future<void> _endOf(String turn) async {
    if (_control?.turn == turn) await _end();
  }

  Future<void> _end() async {
    final control = _control;
    _control = null;
    if (control == null || control.isOver) return;
    control
      ..isOver = true
      ..timer?.cancel();
    _fade();
    try {
      await control.screen.end();
    } on Exception catch (error) {
      // The system may have ended it already.
      _log.info('Screen control did not end well: ${error.runtimeType}');
    }
  }

  @override
  ScreenReach get reach => _reach;

  @override
  Stream<ScreenReach> get reaches => _reaches.stream;

  /// Grows as long as the control lasts, because an app the agent has left can
  /// still send what it prepared there.
  void _reachTo(ScreenReach reach) {
    if (reach.index <= _reach.index) return;
    _reach = reach;
    if (!_reaches.isClosed) _reaches.add(reach);
  }

  /// Forgets the reach a while after the control has ended.
  void _fade() {
    _echoes?.cancel();
    if (_reach == ScreenReach.nobody) return;
    _echoes = Timer(_echo, () {
      _reach = ScreenReach.nobody;
      if (!_reaches.isClosed) _reaches.add(_reach);
    });
  }

  @override
  Future<void> userAsked({required bool isWaiting}) async {
    _isUserAsked = isWaiting;
    final control = _control;
    if (control == null) return;
    control.isUserAsked = isWaiting;
    // Its end waits until the call that runs now is over.
    if (!_mutex.isBusy) _keepAlive();
    try {
      await control.screen.waitForUser(isWaiting: isWaiting);
    } on Exception catch (error) {
      _log.info('The bar does not say who waits: ${error.runtimeType}');
    }
  }
}
