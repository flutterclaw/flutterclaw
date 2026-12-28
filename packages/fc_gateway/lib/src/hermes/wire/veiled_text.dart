import '../../path_stream.dart';
import 'replay_ring.dart';
import 'session_feed.dart';

/// A text of a turn that arrives piece by piece and leaves without the
/// directories of the phone.
final class VeiledText {
  VeiledText(this._feed, this.block, this._paths, {this.isCounted = false});

  final SessionFeed _feed;
  final DeltaBlock block;
  final PathStream _paths;

  /// Whether each piece says where it starts. Clients drop what they have by
  /// that, so it counts the text as it is sent.
  final bool isCounted;
  int _sent = 0;

  void add(String piece) => _publish(_paths.add(piece));

  /// Sends what waited, when nothing more belongs to the text.
  void close() => _publish(_paths.close());

  void _publish(String text) {
    if (text.isEmpty) return;
    _feed.publishText(block, text, offset: isCounted ? _sent : null);
    _sent += text.length;
  }
}
