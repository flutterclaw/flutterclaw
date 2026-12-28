import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:logging/logging.dart';

import '../../phone/ability.dart';
import '../../phone/everyday.dart';
import '../../phone/phone.dart';
import '../../phone/phone_error.dart';
import '../../phone/screen_control.dart';
import '../phone_tool.dart';
import '../support/output.dart';
import '../support/schema.dart';
import 'protected_apps.dart';
import 'screen_card.dart';
import 'screen_session.dart';

final Logger _log = Logger('fc.phone.screen');

/// Operates one app after the other on the screen of the phone, while the user
/// can watch and stop it.
///
/// The user is asked when an app is opened, and that answer is for this app
/// until the turn ends. Every other action first makes sure that one of those
/// apps is in front.
final class ScreenTool extends PhoneTool {
  ScreenTool({this._idle = const Duration(minutes: 2), this._pace = 1});

  final Duration _idle;

  /// Multiplies the times to wait for the screen. Tests use less.
  final double _pace;

  final Mutex _mutex = Mutex();
  ScreenSession? _control;

  /// Turns the user stopped, the latest last.
  final List<String> _stopped = [];

  static const Map<String, ToolRisk> _actions = {
    'open_app': ToolRisk.control,
    // Only possible in an app the user has just allowed.
    'look': ToolRisk.write,
    'tap': ToolRisk.write,
    'long_press': ToolRisk.write,
    'type': ToolRisk.write,
    'swipe': ToolRisk.write,
    'scroll': ToolRisk.write,
    'press': ToolRisk.write,
    'apps': ToolRisk.readPrivate,
  };

  /// Those that are left out open what agents never touch.
  static const List<String> _keys = ['back', 'home', 'enter'];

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
        toolset: 'screen',
        risk: ToolRisk.control,
        hasUntrustedOutput: true,
        // Nobody watches a routine, so none is told about it.
        surfaces: const {
          Surface.app,
          Surface.client,
          Surface.directMessage,
          Surface.subagent,
        },
        description:
            'Operates other apps on the screen of this phone, for what no '
            'other tool can do. Begin with open_app and say in task what you '
            'are going to do; the user allows each app. Every action returns '
            'what the screen shows, with numbers such as [5] for element. Not '
            'for passwords, payments, settings or installing apps: the user '
            'does that.',
        parameters: schema(
          {
            'action': action(_actions.keys.toList()),
            'app': string(
              'open_app: its name, or "current" for the one in front',
            ),
            'task': string('open_app: what for, in a few words for the user'),
            'element': integer(),
            'x': integer('Instead of element: a point in the picture'),
            'y': integer(),
            'to_x': integer('swipe'),
            'to_y': integer('swipe'),
            'text': string('type: replaces what is in the field'),
            'direction': choice(['down', 'up', 'left', 'right'], 'scroll'),
            'key': choice(_keys, 'press'),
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
    if (_stopped.contains(turn)) {
      throw const PhoneToolError(ScreenSession.whenStopped);
    }
    try {
      return switch (action) {
        'apps' => await _apps(request),
        'open_app' => await _open(request, turn),
        _ => await _act(request, turn, action),
      };
    } on PhoneUnavailable {
      // The system refuses everything after a stop, in its own words.
      if (_stopped.contains(turn)) {
        throw const PhoneToolError(ScreenSession.whenStopped);
      }
      rethrow;
    }
  }

  /// Ends the control when the turn that has it is over. Should nobody tell, it
  /// ends after a while without use.
  @override
  Future<void> endTurn(String turnId) async {
    if (_control?.turnId == turnId) await _end();
  }

  @override
  Future<void> close() => _end();

  static String _turnOf(ToolRequest request) =>
      '${request.context.sessionId}\n'
      '${request.context.turnId ?? request.context.callId}';

  Future<ToolResult> _apps(ToolRequest request) async {
    final apps = await _list(request);
    return ToolResult(
      text: [
        for (final app in apps)
          if (reasonToProtect(app.id) == null) oneLineOf(app.name, 60),
      ].join('\n'),
    );
  }

  Future<List<PhoneApp>> _list(ToolRequest request) async {
    if (!request.phone.abilities.contains(PhoneAbility.apps)) return const [];
    await request.need(PhoneAbility.apps);
    return request.wait(request.phone.apps.list());
  }

  Future<ToolResult> _open(ToolRequest request, String turn) async {
    final args = request.arguments;
    final name = args.require('app', max: 100);
    final task = revealed(oneLineOf(args.require('task', max: 200), 200));
    final isCurrent = name.toLowerCase() == 'current';
    final app = isCurrent ? null : await _find(request, name);
    if (app != null) _refuseProtected(app.id, app.name);
    await request.need(PhoneAbility.screen);
    final phone = request.phone;

    var control = _control;
    if (control != null && control.turn != turn) {
      if (control.agentId != request.context.agentId ||
          control.sessionId != request.context.sessionId) {
        throw const PhoneToolError(
          'Another conversation is operating the screen. Try again later.',
        );
      }
      // The turn before did not tell that it ended.
      await _end();
      control = null;
    }
    if (control == null) {
      final begun = ScreenSession(
        phone.screen,
        turn: turn,
        turnId: request.context.turnId,
        agentId: request.context.agentId,
        sessionId: request.context.sessionId,
        pace: _pace,
      );
      _control = control = begun;
      try {
        await phone.screen.begin(
          agent: request.askedBy,
          onStopped: () => _onStopped(begun),
        );
      } on Object {
        if (identical(_control, begun)) _control = null;
        rethrow;
      }
    }
    _keepAlive(control);
    control.checkNotStopped();
    request.cancel.throwIfCancelled();
    await phone.screen.show(task);
    if (app != null) {
      control.apps.add(app.id);
      control.seen = null;
      await phone.apps.open(app.id);
      await control.arrive(request.cancel, app);
    } else {
      final view = await phone.screen.look();
      _refuseProtected(view.appId, view.app);
      control.apps.add(view.appId);
      control.seen = null;
      control.take(view);
    }
    return control.show();
  }

  Future<PhoneApp> _find(ToolRequest request, String name) async {
    final apps = await _list(request);
    final wanted = name.toLowerCase();
    final exact = appsNamed(apps, name);
    if (exact.length == 1) return exact.single;
    final near = exact.isNotEmpty
        ? exact
        : [
            for (final app in apps)
              if (app.name.toLowerCase().contains(wanted)) app,
          ];
    // The name of the app is what the user allowed, so nothing is guessed.
    throw PhoneToolError(
      near.isEmpty
          ? 'There is no app "${oneLineOf(name, 60)}" on this phone. The '
                'action apps lists them.'
          : 'Which one? ${[for (final app in near.take(8)) '${oneLineOf(app.name, 60)} (${app.id})'].join(', ')}. '
                'Give the exact name or what is in brackets.',
      // Names are the words of whoever made the app.
      wasExecuted: near.isNotEmpty,
    );
  }

  static void _refuseProtected(String appId, String name) {
    if (reasonToProtect(appId) case final reason?) {
      throw PhoneToolError(
        '${oneLineOf(name, 60)} is not for agents: $reason. Tell the user what '
        'they can do there themselves.',
        wasExecuted: true,
      );
    }
  }

  void _onStopped(ScreenSession control) {
    if (control.isOver) return;
    control
      ..isOver = true
      ..timer?.cancel();
    if (identical(_control, control)) _control = null;
    _stopped.add(control.turn);
    if (_stopped.length > 20) _stopped.removeAt(0);
  }

  void _keepAlive(ScreenSession control) {
    control.timer?.cancel();
    control.timer = Timer(_idle, () => unawaited(_mutex.run(_endIfIdle)));
  }

  Future<void> _endIfIdle() async {
    if (_control?.timer?.isActive ?? true) return;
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
    try {
      await control.screen.end();
    } on Exception catch (error) {
      // The system may have ended it already.
      _log.info('Screen control did not end well: ${error.runtimeType}');
    }
  }

  Future<ToolResult> _act(
    ToolRequest request,
    String turn,
    String action,
  ) async {
    final control = _control;
    if (control == null || control.turn != turn) {
      throw const PhoneToolError(
        'Begin with action open_app, so that the user can allow the app.',
      );
    }
    _keepAlive(control);
    final args = request.arguments;
    if (action == 'look') {
      final withPicture = args.flag('picture') ?? false;
      final offset = args.integer('offset', min: 0, max: 10000) ?? 0;
      return _look(control, request, withPicture: withPicture, offset: offset);
    }
    final key = action == 'press' ? args.choice('key', _keys) : null;
    // What is in front may have changed since the model looked.
    final before = control.seen;
    final view = await control.screen.look();
    control.checkNotStopped();
    if (control.apps.contains(view.appId)) {
      control.take(view);
    } else {
      control.seen = null;
      if (key != 'back' && key != 'home') {
        return ToolResult(text: ScreenSession.tellElsewhere(view));
      }
    }
    request.cancel.throwIfCancelled();
    switch (action) {
      case 'tap' || 'long_press':
        await control.tap(args, before, isLong: action == 'long_press');
      case 'type':
        await control.type(args, before);
      case 'swipe':
        await control.swipe(args);
      case 'scroll':
        await control.scroll(args, before);
      case 'press':
        await control.press(ScreenKey.values.byName(key!));
    }
    await control.settle(request.cancel);
    return control.show(before: before);
  }

  Future<ToolResult> _look(
    ScreenSession control,
    ToolRequest request, {
    required bool withPicture,
    required int offset,
  }) async {
    final view = await control.screen.look(withPicture: withPicture);
    final file = view.picture;
    var isKept = false;
    try {
      control.checkNotStopped();
      if (!control.apps.contains(view.appId)) {
        return ToolResult(text: ScreenSession.tellElsewhere(view));
      }
      control.take(view);
      final text = control.texts(control.seen!.outline.part(offset: offset));
      if (!withPicture) return ToolResult(text: text);
      if (file == null) {
        return ToolResult(text: '$text\nThis app allows no picture.');
      }
      if (control.seen!.showsSecrets) {
        return ToolResult(
          text: '$text\nNo picture while a code or a card number is filled in.',
        );
      }
      control.pictured(view, width: file.width);
      final part = await request.media.attach(
        file.path,
        mimeType: file.mimeType,
        name: 'screen.${file.mimeType == 'image/png' ? 'png' : 'jpg'}',
      );
      isKept = part.blob.path == file.path;
      return ToolResult(text: text, media: [part]);
    } finally {
      if (file != null && !isKept) WorkspaceFolder.discard(file);
    }
  }
}
