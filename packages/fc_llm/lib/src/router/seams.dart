import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

/// Addresses and waits that tests replace. Apps use the defaults.
@immutable
final class RouterSeams {
  const RouterSeams({
    this.wait = _wait,
    this.silenceLimit,
    this.finishGrace = const Duration(seconds: 3),
    this.drainLimit = const Duration(seconds: 2),
    this.openRouterSite = 'https://openrouter.ai',
    this.chatGptIssuer = 'https://auth.openai.com',
    this.openCodeOrigin = 'https://opencode.ai',
    this.modelsUrl = 'https://models.dev/api.json',
  });

  /// Waits, or throws a [CancelledException].
  final Future<void> Function(Duration duration, CancelToken cancel) wait;

  /// Replaces the limits that depend on the model.
  final Duration? silenceLimit;

  /// How long to wait for the usage once an answer is complete.
  final Duration finishGrace;

  /// How long the server may take to end the response after its last event.
  /// Longer waits cost more than opening a new connection.
  final Duration drainLimit;
  final String openRouterSite;
  final String chatGptIssuer;
  final String openCodeOrigin;
  final String modelsUrl;

  static Future<void> _wait(Duration duration, CancelToken cancel) =>
      cancel.delay(duration);
}
