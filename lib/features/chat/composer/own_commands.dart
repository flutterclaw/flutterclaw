import 'dart:async';

import 'package:fc_client/fc_client.dart' show MachineKind;

import '../../../app/parts/attempt.dart';
import '../../../app/services/app_services.dart';
import '../../../local/this_phone.dart';
import '../chat_acts.dart';

/// Knows which commands the user runs with `/sh` in this chat, also when they
/// come back to it, so that a long one can be stopped.
mixin OwnCommands<W extends ConsumerStatefulWidget> on ConsumerState<W> {
  /// What is over by then does not flash a line.
  static const _patience = Duration(seconds: 1);

  ChatActs get acts;

  StreamSubscription<List<RunningCommand>>? _following;
  String? _chatId;
  Timer? _waiting;
  List<RunningCommand> _all = const [];

  /// Those that take a while.
  List<RunningCommand> ownCommands = const [];

  /// To be called with each build: a new chat gets its name late.
  void followOwnCommands() {
    final chatId = acts.chat.chatId;
    if (chatId == _chatId || acts.machine.kind != MachineKind.phone) return;
    _chatId = chatId;
    unawaited(_following?.cancel());
    _following = ref
        .read(thisPhoneProvider)
        .shellCommands
        .running(chatId)
        .listen(_onRunning, onError: (Object _) => _onRunning(const []));
  }

  void _onRunning(List<RunningCommand> running) {
    _all = [
      for (final command in running)
        if (command.isOfUser) command,
    ];
    if (_all.isEmpty) {
      _waiting?.cancel();
      _waiting = null;
      if (ownCommands.isNotEmpty) _show();
    } else if (ownCommands.isNotEmpty) {
      _show();
    } else {
      _waiting ??= Timer(_patience, _show);
    }
  }

  void _show() {
    _waiting = null;
    setState(() => ownCommands = _all);
  }

  void stopOwnCommand(String id) => unawaited(
    attempt(context, () => ref.read(thisPhoneProvider).shellCommands.stop(id)),
  );

  @override
  void dispose() {
    _waiting?.cancel();
    unawaited(_following?.cancel());
    super.dispose();
  }
}
