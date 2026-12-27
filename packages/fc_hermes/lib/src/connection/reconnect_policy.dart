import 'package:fc_core/fc_core.dart';

/// When to try again after a connection was lost.
final class ReconnectPolicy {
  ReconnectPolicy({ReconnectBackoff? foreground, ReconnectBackoff? background})
    : _foreground = foreground ?? ReconnectBackoff(),
      _background =
          background ??
          ReconnectBackoff(
            base: const Duration(seconds: 30),
            cap: const Duration(minutes: 5),
          );

  final ReconnectBackoff _foreground;
  final ReconnectBackoff _background;
  bool isForeground = true;

  ReconnectBackoff get _current => isForeground ? _foreground : _background;

  Duration next() => _current.next();

  void connectionClosed(Duration lifetime) {
    _foreground.connectionClosed(lifetime);
    _background.connectionClosed(lifetime);
  }

  void reset() {
    _foreground.reset();
    _background.reset();
  }
}
