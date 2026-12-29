import 'package:fc_runtime/fc_runtime.dart';
import 'package:logging/logging.dart';

import '../adapter/channel_adapter.dart';

final Logger _log = Logger('fc.channels');

/// Tells the owner once that a channel has ended for good, which nobody would
/// notice otherwise: it stops answering, and whoever writes gets no word.
final class StopNotice {
  StopNotice(this._runtime, ChannelKind kind)
    : _name = kind.name,
      _id = 'channel-${kind.id}',
      _key = 'channels.${kind.id}.told_stopped';

  final ClawRuntime _runtime;
  final String _name;

  /// The app opens the page of the channel when somebody taps on it.
  final String _id;
  final String _key;

  /// Call it whenever [problem], what the owner has to do something about, may
  /// have changed. [isOver] says that there is nothing left to tell: the channel
  /// works again, is turned off or was removed.
  void look(ChannelProblem? problem, {required bool isOver}) {
    final told = _runtime.storage.read(_key);
    if (isOver) {
      if (told == null) return;
      _runtime.storage.write(_key, null);
      return _runtime.host.notifier.dismiss(_id);
    }
    final say = _runtime.say;
    final text = switch (problem?.fault) {
      ChannelFault.linkEnded => say(
        'This phone is not linked to {name} any more. Your agent answers there '
        'again after you link it.',
        {'name': _name},
      ),
      ChannelFault.accountBlocked => say(
        '{name} has blocked the number. Your agent cannot answer there.',
        {'name': _name},
      ),
      _ => null,
    };
    final fault = problem?.fault.name;
    if (text == null || told == fault) return;
    _runtime.storage.write(_key, fault);
    try {
      _runtime.host.notifier.show(
        HostNotice(
          kind: NoticeKind.failure,
          id: _id,
          agentId: '',
          title: say('{name} has stopped', {'name': _name}),
          body: text,
        ),
      );
    } on Exception catch (error) {
      _log.warning('A notice was not shown: ${error.runtimeType}');
    }
  }
}
