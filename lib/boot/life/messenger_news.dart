import 'dart:async';

import '../../app/state/preferences.dart' show Preference;
import '../../local/this_phone.dart' show ChannelFault, ChannelView, Live;

/// Tells the user when a messenger cannot go on without them, such as when its
/// key is not valid any more. Whoever writes there gets no answer, and on a phone
/// that nobody uses nobody would notice.
///
/// The agents themselves tell of a link that is over, with words of their own.
final class MessengerNews {
  MessengerNews({
    required this._channels,
    required this._isVisible,
    required this._known,
    required this._tell,
    required this._takeBack,
  });

  final Live<List<ChannelView>> _channels;
  final Live<bool> _isVisible;

  /// The ids of those the user has heard of. Outlives the process, which may
  /// start often until somebody has time for it.
  final Preference<String?> _known;
  final void Function(ChannelView channel) _tell;
  final void Function(String channelId) _takeBack;
  StreamSubscription<Object?>? _listening;
  StreamSubscription<Object?>? _watching;

  void start() {
    _listening = _channels.changes.listen((_) => _review());
    // What is on the screen covers what the notifications said.
    _watching = _isVisible.changes.listen((isVisible) {
      if (isVisible) _ids.forEach(_takeBack);
    });
    _review();
  }

  static const Set<ChannelFault> _toldByAgents = {
    ChannelFault.linkEnded,
    ChannelFault.accountBlocked,
  };

  Set<String> get _ids => {...?_known.value?.split(' ')};

  void _review() {
    final known = _ids;
    for (final channel in _channels.value) {
      final needsUser = channel.isEnabled && channel.state == 'needs_attention';
      if (needsUser && !_toldByAgents.contains(channel.fault)) {
        // The inbox shows it to whoever looks at the app.
        if (known.add(channel.id) && !_isVisible.value) _tell(channel);
      } else if (needsUser ||
          !channel.isEnabled ||
          channel.state == 'connected') {
        // Not yet while it only tries again: that may well fail as before.
        if (known.remove(channel.id)) _takeBack(channel.id);
      }
    }
    _known.value = known.isEmpty ? null : known.join(' ');
  }

  Future<void> close() async {
    await _listening?.cancel();
    await _watching?.cancel();
  }
}
