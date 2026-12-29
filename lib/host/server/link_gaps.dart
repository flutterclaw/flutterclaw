import '../../app/services/server_watch.dart' show LinkGap;
import '../../local/this_phone.dart' show ChannelView;

/// When the messengers were not connected although they should have been.
final class LinkGaps {
  /// Older ones explain nothing any more.
  static const Duration kept = Duration(days: 1);

  /// A network that comes and goes must not fill the memory.
  static const int most = 100;

  final Map<String, List<LinkGap>> _gaps = {};

  /// Those that were connected when they were last seen.
  final Set<String> _up = {};

  /// Compares [channels] with how they were before.
  void take(List<ChannelView> channels, DateTime now) {
    for (final channel in channels) {
      if (!channel.isConfigured || !channel.isEnabled) {
        _up.remove(channel.id);
        _gaps.remove(channel.id);
        continue;
      }
      if (channel.state == 'connected') {
        _up.add(channel.id);
        _end(channel.id, now);
      } else if (_up.remove(channel.id)) {
        final gaps = _gaps.putIfAbsent(channel.id, () => [])
          ..add((from: now, to: null));
        if (gaps.length > most) gaps.removeAt(0);
      }
    }
  }

  void _end(String id, DateTime now) {
    final gaps = _gaps[id];
    if (gaps == null || gaps.isEmpty || gaps.last.to != null) return;
    gaps.last = (from: gaps.last.from, to: now);
  }

  List<LinkGap> of(String id, DateTime now) {
    final gaps = _gaps[id]
      ?..removeWhere(
        (gap) => switch (gap.to) {
          final to? => now.difference(to) > kept,
          null => false,
        },
      );
    return List.unmodifiable(gaps ?? const []);
  }
}
