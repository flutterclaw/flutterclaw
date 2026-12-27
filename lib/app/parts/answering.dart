import 'package:flutter/widgets.dart';

/// Goes up from the card of a request when the user has answered it there. A
/// list then knows that nobody else did.
final class Answering extends Notification {
  const Answering({required this.isSent});

  /// False when the answer did not arrive, so that the request is open again.
  final bool isSent;
}
