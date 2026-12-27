import 'dart:async';

import 'package:fc_client/fc_client.dart'
    show AgentSummary, ChatMessage, ChatRef, Fleet;
import 'package:fc_native/fc_native.dart' show NativeLaunch, NativeLaunchKind;
import 'package:logging/logging.dart';

import '../../app/navigation/app_navigator.dart';
import '../../app/state/preferences.dart';
import '../../device/camera/temp_files.dart';
import 'agent_finder.dart';
import 'link_reader.dart';
import 'shared_files.dart';

final Logger _log = Logger('app.launch');

/// Takes the user where they wanted to go when they opened the app from outside:
/// by a link, a share sheet, the home screen, a notification.
///
/// It can be asked before there is a window or an agent. Each wish is fulfilled
/// once, the last one at the end.
final class LaunchDesk {
  LaunchDesk({
    required this._navigator,
    required this._fleet,
    required this._preferences,
    required this._finder,
    required this._files,
    required this._unlocked,
  });

  final AppNavigator _navigator;
  final Fleet _fleet;
  final Preferences _preferences;
  final AgentFinder _finder;
  final TemporaryFiles _files;

  /// Completes when the door of the app is open.
  final Future<void> Function() _unlocked;

  /// One after the other, so that the last wish decides what is on the screen.
  Future<void> _last = Future.value();
  final Completer<void> _closed = Completer();

  /// Completes when everything that was asked for until now is done.
  Future<void> get settled => _last;

  void take(NativeLaunch launch) {
    _log.info('Opened by ${launch.kind.name}');
    _queue(() => _follow(launch));
  }

  /// Where a notification leads. The app has written it, so it may lead
  /// everywhere.
  void go(Place place) => _queue(() async {
    // A place without pages is the app itself, as it was left.
    if (place == const Place()) return;
    _show(place);
  });

  void _queue(Future<void> Function() wish) => _last = _last.then((_) async {
    try {
      // The first start explains what this app is, and nothing covers it.
      if (!_preferences.isWelcomed.value) await _welcomed();
      await Future.any([_unlocked(), _closed.future]);
      if (!_closed.isCompleted) await wish();
    } on Exception catch (error, stack) {
      _log.warning('Not opened: ${error.runtimeType}', null, stack);
    }
  });

  Future<void> _welcomed() => Future.any([
    _preferences.isWelcomed.changes.firstWhere((isWelcomed) => isWelcomed),
    _closed.future,
  ]);

  Future<void> _follow(NativeLaunch launch) async {
    switch (launch.kind) {
      case NativeLaunchKind.link:
        _open(readLink(launch.uri ?? ''));
      case NativeLaunchKind.share:
        await _takeShare(launch);
      case NativeLaunchKind.ask:
        await _startChat(launch.agentId, ChatMessage(text: launch.text ?? ''));
      case NativeLaunchKind.talk:
        await _talk(launch.agentId);
      case NativeLaunchKind.chat:
        if (_chatOf(launch.targetId) case final chat?) {
          _navigator.go(Destination.chats, [ChatSpot(chat)]);
        } else {
          await _startChat(launch.agentId, const ChatMessage());
        }
      case NativeLaunchKind.inbox:
        _navigator.go(Destination.inbox);
      case NativeLaunchKind.routine:
        _navigator.go(Destination.routines, [
          if (_split(launch.targetId, 2) case [final machine, final id])
            RoutineSpot(machine, id),
        ]);
    }
  }

  void _open(LinkGoal goal) {
    switch (goal) {
      case NoGoal():
        _log.info('A link leads nowhere');
      case PlaceGoal(:final place):
        _show(place);
      case MachineGoal(:final input):
        _navigator.cover(AddMachineCover(input));
    }
  }

  /// What is open in other parts of the app stays.
  void _show(Place place) {
    var next = _navigator.place.uncovered().at(
      place.destination,
      place.trailOf(place.destination),
    );
    for (final cover in place.covers) {
      next = next.covered(cover);
    }
    _navigator.place = next;
  }

  /// Everything goes into the composer of a new chat, and the user sends it.
  Future<void> _takeShare(NativeLaunch launch) async {
    final text = [
      ?launch.text,
      ?launch.uri,
    ].map((part) => part.trim()).where((part) => part.isNotEmpty);
    // A code that was shared is one to connect with.
    if (launch.files.isEmpty && text.length == 1) {
      if (readLink(text.single) case final MachineGoal goal) return _open(goal);
    }
    await _startChat(
      launch.agentId,
      ChatMessage(
        text: text.join('\n\n'),
        files: await takeShared(launch.files, _files),
      ),
    );
  }

  Future<void> _startChat(String? agentName, ChatMessage message) async {
    final agent = await _find(agentName);
    if (agent == null) return;
    final chat = ChatRef.unborn(machineId: agent.machineId, agentId: agent.id);
    if (!message.isEmpty) {
      _fleet.find(agent.machineId)?.openChat(agent.id, chat.chatId)
        ?..saveDraft(message)
        ..close();
    }
    _navigator.go(Destination.chats, [ChatSpot(chat)]);
  }

  Future<void> _talk(String? agentName) async {
    final agent = await _find(agentName);
    if (agent == null) return;
    _navigator.cover(
      TalkCover(ChatRef.unborn(machineId: agent.machineId, agentId: agent.id)),
    );
  }

  Future<AgentSummary?> _find(String? name) async {
    final agent = await Future.any([
      _finder.find(name),
      _closed.future.then((_) => null),
    ]);
    if (_closed.isCompleted) return null;
    if (agent == null) {
      _navigator.go(Destination.agents);
    } else {
      _preferences.lastAgent.value = phoneNameOf(agent);
    }
    return agent;
  }

  static ChatRef? _chatOf(String? name) => switch (_split(name, 3)) {
    [final machine, final agent, final chat] => ChatRef(
      machineId: machine,
      agentId: agent,
      chatId: chat,
    ),
    _ => null,
  };

  /// The last of [count] parts can have slashes in it.
  static List<String>? _split(String? name, int count) {
    if (name == null) return null;
    final parts = name.split('/');
    if (parts.length < count) return null;
    return [...parts.take(count - 1), parts.skip(count - 1).join('/')];
  }

  void close() {
    if (!_closed.isCompleted) _closed.complete();
  }
}
