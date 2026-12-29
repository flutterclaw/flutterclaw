import 'dart:async';

import 'package:fc_client/fc_client.dart'
    show AgentSummary, ChatFile, ChatMessage, ChatRef, Fleet;
import 'package:fc_native/fc_native.dart' show NativeLaunch, NativeLaunchKind;
import 'package:logging/logging.dart';

import '../../app/navigation/app_navigator.dart';
import '../../app/state/joined_drafts.dart';
import '../../app/state/preferences.dart';
import '../../device/camera/temp_files.dart';
import '../../device/error_kind.dart';
import 'agent_finder.dart';
import 'kept_share.dart';
import 'link_reader.dart';
import 'shared_files.dart';

final Logger _log = Logger('app.launch');

/// What happened to something that was shared with the app.
enum ShareNews {
  /// There is no agent yet. It opens when there is one.
  waits,

  /// Some of the files could not be read.
  incomplete,
}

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
    required this._kept,
    required this._unlocked,
    required this._chatToTalk,
    required this._tell,
  });

  final AppNavigator _navigator;
  final Fleet _fleet;
  final Preferences _preferences;
  final AgentFinder _finder;
  final TemporaryFiles _files;
  final KeptShare _kept;

  /// Says something that is news to whoever has just shared something.
  final void Function(ShareNews news) _tell;

  /// Completes when the door of the app is open.
  final Future<void> Function() _unlocked;

  /// Brings what was shared before the app ended, and found no agent then.
  void start() {
    if (!_kept.isEmpty) unawaited(_bringLater());
  }

  /// Where the user talks with an agent already, or a new chat for that.
  final ChatRef Function(AgentSummary agent) _chatToTalk;

  /// One after the other, so that the last wish decides what is on the screen.
  Future<void> _last = Future.value();
  final Completer<void> _closed = Completer();

  /// Completes when everything that was asked for until now is done.
  Future<void> get settled => _last;

  void take(NativeLaunch launch) {
    _log.info('Opened by ${launch.kind.name}');
    switch (launch.kind) {
      case NativeLaunchKind.share:
        _takeShare(launch);
      case NativeLaunchKind.ask when (launch.text ?? '').trim().isNotEmpty:
        _takeMessage(launch.agentId, () => ChatMessage(text: launch.text!));
      default:
        _queue(() => _follow(launch));
    }
  }

  /// Where a notification leads. The app has written it, so it may lead
  /// everywhere.
  void go(Place place) => _queue(() async {
    // A place without pages is the app itself, as it was left.
    if (place == const Place()) return;
    _navigator.show(place);
  });

  /// [first] does not wait until the user can see anything.
  void _queue(Future<void> Function() wish, {Future<void> Function()? first}) =>
      _last = _last.then((_) async {
        try {
          await first?.call();
          // The first start explains what this app is, and nothing covers it.
          if (!_preferences.isWelcomed.value) await _welcomed();
          await Future.any([_unlocked(), _closed.future]);
          if (!_closed.isCompleted) await wish();
        } on Exception catch (error, stack) {
          _log.warning('Not opened: ${kindOf(error)}', null, stack);
        }
      });

  Future<void> _welcomed() => Future.any([
    _preferences.isWelcomed.changes.firstWhere((isWelcomed) => isWelcomed),
    _closed.future,
  ]);

  Future<void> _follow(NativeLaunch launch) async {
    switch (launch.kind) {
      case NativeLaunchKind.link:
        _lead(readLink(launch.uri ?? ''));
      case NativeLaunchKind.share || NativeLaunchKind.ask:
        await _startChat(launch.agentId);
      case NativeLaunchKind.talk:
        await _talk(launch.agentId);
      case NativeLaunchKind.chat:
        if (_chatOf(launch.targetId) case final chat?) {
          _navigator.go(Destination.chats, [ChatSpot(chat)]);
        } else {
          await _startChat(launch.agentId);
        }
      case NativeLaunchKind.inbox:
        _navigator.go(Destination.chats, const [InboxSpot()]);
      case NativeLaunchKind.routine:
        _navigator.go(Destination.routines, [
          if (_split(launch.targetId, 2) case [final machine, final id])
            RoutineSpot(machine, id),
        ]);
    }
  }

  void _lead(LinkGoal goal) {
    switch (goal) {
      case NoGoal():
        _log.info('A link leads nowhere');
      case PlaceGoal(:final place):
        _navigator.show(place);
      case MachineGoal(:final input):
        _navigator.cover(AddMachineCover(input));
    }
  }

  /// Puts pictures that the app has lost sight of into the composer of [chat],
  /// where the user wanted to have them, and goes there.
  void giveBack(ChatRef chat, List<ChatFile> files) {
    final handle = _fleet
        .find(chat.machineId)
        ?.openChat(chat.agentId, chat.chatId);
    if (handle == null) return;
    handle
      ..saveDraft(handle.draft.value.followedBy(ChatMessage(files: files)))
      ..close();
    if (_navigator.place.front != ChatSpot(chat)) {
      go(const Place().at(Destination.chats, [ChatSpot(chat)]));
    }
  }

  void _takeShare(NativeLaunch launch) {
    final text = [
      ?launch.text,
      ?launch.uri,
    ].map((part) => part.trim()).where((part) => part.isNotEmpty);
    // A code that was shared is one to connect with.
    if (launch.files.isEmpty && text.length == 1) {
      if (readLink(text.single) case final MachineGoal goal) {
        return _queue(() async => _lead(goal));
      }
    }
    _takeMessage(launch.agentId, () async {
      final files = await takeShared(launch.files, _files);
      return ChatMessage(text: text.join('\n\n'), files: files);
    }, fileCount: launch.files.length);
  }

  /// It goes into the composer of a new chat, and the user sends it. Until then
  /// it is on the disk: the app can end while its door is closed or its agents
  /// are not there yet.
  void _takeMessage(
    String? agentName,
    FutureOr<ChatMessage> Function() read, {
    int fileCount = 0,
  }) {
    var isComplete = true;
    _queue(
      () async {
        await _bring(agentName);
        // Not before, for a page that opens closes what lies above it.
        if (!isComplete) _tell(ShareNews.incomplete);
      },
      first: () async {
        final message = await read();
        isComplete = message.files.length == fileCount;
        await _kept.add(message, agent: agentName);
      },
    );
  }

  /// Opens a chat with everything that waits.
  Future<void> _bring(String? agentName) async {
    // An earlier wish has taken it along.
    if (_kept.isEmpty) return;
    final agent = await _find(agentName);
    if (_closed.isCompleted) return;
    if (agent == null) {
      _tell(ShareNews.waits);
      unawaited(_bringLater());
      return;
    }
    final message = await _kept.take(_files);
    _open(agent, message);
    await _kept.clear();
  }

  bool _isWaiting = false;

  /// Goes on as soon as there is an agent and nothing covers the pages, such as
  /// the steps to get one.
  Future<void> _bringLater() async {
    if (_isWaiting) return;
    _isWaiting = true;
    await _finder.any(_closed.future);
    await _uncovered();
    _isWaiting = false;
    if (!_closed.isCompleted) _queue(() => _bring(_kept.agent));
  }

  Future<void> _uncovered() async {
    final done = Completer<void>();
    void look() {
      if (_navigator.place.covers.isEmpty && !done.isCompleted) done.complete();
    }

    _navigator.addListener(look);
    look();
    await Future.any([done.future, _closed.future]);
    _navigator.removeListener(look);
  }

  Future<void> _startChat(String? agentName) async {
    if (await _find(agentName) case final agent?) {
      _open(agent, const ChatMessage());
    }
  }

  void _open(AgentSummary agent, ChatMessage message) {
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
    // They are talking already.
    if (_navigator.place.covers.lastOrNull case TalkCover(:final chat)
        when chat.machineId == agent.machineId && chat.agentId == agent.id) {
      return;
    }
    _navigator.cover(TalkCover(_chatToTalk(agent)));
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
