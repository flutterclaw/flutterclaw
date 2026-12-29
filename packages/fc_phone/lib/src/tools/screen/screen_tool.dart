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
import '../support/schema.dart';
import 'screen_card.dart';
import 'screen_opening.dart';
import 'screen_reach.dart';
import 'screen_session.dart';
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
    this._pace = 1,
    this._patience = const Duration(minutes: 4),
  });

  final Duration _idle;

  /// How long something the agent wrote in an app can be on its way.
  final Duration _echo;

  /// Multiplies the times to wait for the screen. Tests use less.
  final double _pace;

  /// How long one call waits for the user to give the phone back.
  final Duration _patience;

  final Mutex _mutex = Mutex();
  ScreenSession? _control;
  bool _isUserAsked = false;

  /// Turns whose control ended without the agent, the latest last.
  final Map<String, ScreenStop> _stopped = {};

  ScreenReach _reach = ScreenReach.nobody;
  Timer? _echoes;
  final StreamController<ScreenReach> _reaches = StreamController.broadcast(
    sync: true,
  );

  static const Map<String, ToolRisk> _actions = {
    'open_app': ToolRisk.control,
    // Only possible in an app the user has just allowed.
    'look': ToolRisk.write,
    'wait': ToolRisk.write,
    'tap': ToolRisk.write,
    'long_press': ToolRisk.write,
    'type': ToolRisk.write,
    'swipe': ToolRisk.write,
    'scroll': ToolRisk.write,
    'press': ToolRisk.write,
    'apps': ToolRisk.readPrivate,
  };

  @override
  HostTool? offer(Phone phone) {
    if (!phone.abilities.contains(PhoneAbility.screen)) return null;
    final refusal = refusalOf(phone, PhoneAbility.screen);
    return HostTool(
      isAvailable: refusal == null,
      unavailableReason: refusal,
      actionRisks: _actions,
      isOwnerOnly: true,
      descriptor: ToolDescriptor(
        name: 'screen',
        toolset: screenToolset,
        risk: ToolRisk.control,
        hasUntrustedOutput: true,
        // The user may have the phone for a while.
        timeout: const Duration(minutes: 6),
        // Nobody watches a routine, so none is told about it.
        surfaces: const {
          Surface.app,
          Surface.client,
          Surface.directMessage,
          Surface.subagent,
        },
        description:
            'Operates other apps on the screen of this phone, for what no '
            'other tool can do. Begin with open_app, say in task what you are '
            'going to do and name in apps all apps you need, so that the user '
            'is asked once. Then go on without asking until the task is done. '
            'Every action returns what the screen shows, with numbers such as '
            '[5] for element. Not for passwords, payments, settings or '
            'installing apps: the user does that.',
        parameters: schema(
          {
            'action': action(_actions.keys.toList()),
            'app': string(
              'open_app: its name, or "current" for the one in front',
            ),
            'apps': array(
              string(),
              'open_app: all apps the task needs, the one to open first',
            ),
            'task': string('open_app: what for, in a few words for the user'),
            'element': integer(),
            'x': integer('Instead of element: a point in the picture'),
            'y': integer(),
            'to_x': integer('swipe'),
            'to_y': integer('swipe'),
            'text': string('type: replaces what is in the field'),
            'direction': choice(['down', 'up', 'left', 'right'], 'scroll'),
            'key': choice(ScreenSteps.keys, 'press'),
            'seconds': integer('wait: how long for a change, 10 if not given'),
            'picture': boolean('look: also as a picture'),
            'offset': integer('look: line to go on from'),
          },
          required: ['action'],
        ),
      ),
    );
  }

  @override
  Future<ToolResult> run(ToolRequest request) async {
    final action = request.arguments.choice('action', _actions.keys);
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
    final action = request.arguments.choice('action', _actions.keys);
    return action == 'open_app'
        ? openingCard(request)
        : screenCard(request, action, _control?.seen);
  }

  Future<ToolResult> _run(ToolRequest request, String action) async {
    request.cancel.throwIfCancelled();
    final turn = _turnOf(request);
    _checkNotStopped(turn);
    _control?.timer?.cancel();
    try {
      return switch (action) {
        'apps' => await _apps(request),
        'open_app' => await _open(request, turn),
        _ => await ScreenSteps.run(_controlOf(turn), request, action),
      };
    } on PhoneUnavailable {
      // The system refuses everything after a stop, in its own words.
      _checkNotStopped(turn);
      rethrow;
    } finally {
      // From the end of the call: it can have waited for the user for longer.
      _keepAlive();
    }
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
  Future<void> close() async {
    await _end();
    _echoes?.cancel();
    await _reaches.close();
  }

  static String _turnOf(ToolRequest request) =>
      '${request.context.sessionId}\n'
      '${request.context.turnId ?? request.context.callId}';

  Future<ToolResult> _apps(ToolRequest request) async {
    final apps = await ScreenOpening.listed(request);
    return ToolResult(
      text: [
        for (final app in apps)
          if (!ScreenOpening.isProtected(app)) oneLineOf(app.name, 60),
      ].join('\n'),
    );
  }

  Future<ToolResult> _open(ToolRequest request, String turn) async {
    final task = revealed(
      oneLineOf(request.arguments.require('task', max: 200), 200),
    );
    final cancel = request.cancel;
    final phone = request.phone;
    final opening = await ScreenOpening.of(request);
    await request.need(PhoneAbility.screen);
    final control = await _begin(request, turn);
    control.checkNotStopped();
    cancel.throwIfCancelled();
    await phone.screen.show(task);
    if (opening.found.firstOrNull case final app?) {
      // Before anything can be done there.
      _reachTo(opening.reach);
      control.apps.addAll(opening.found.map((app) => app.id));
      control.seen = null;
      await control.undisturbed(cancel, () => phone.apps.open(app.id));
      await control.undisturbed(cancel, () => control.arrive(cancel, app));
    } else {
      final view = await control.undisturbed(cancel, phone.screen.look);
      final apps = await ScreenOpening.listed(request);
      final app = apps.where((app) => app.id == view.appId).firstOrNull;
      ScreenOpening.refuseProtected(view.appId, view.app, app);
      _reachTo(reachOf(app));
      control.apps.add(view.appId);
      control.seen = null;
      control.take(view);
    }
    return control.show();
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
      pace: _pace,
      patience: _patience,
    );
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
    // Its end waits until the call that runs now is over.
    if (!_mutex.isBusy) _keepAlive();
    try {
      await control.screen.waitForUser(isWaiting: isWaiting);
    } on Exception catch (error) {
      _log.info('The bar does not say who waits: ${error.runtimeType}');
    }
  }
}
