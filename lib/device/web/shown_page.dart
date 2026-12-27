import 'package:fc_core/fc_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// A page that an agent hands to the user.
@immutable
final class ShownPage {
  const ShownPage({
    required this.address,
    required this.askedBy,
    required this.reason,
    required this.view,
  });

  /// Where the page is. It changes while the user goes on.
  final ValueListenable<Uri?> address;

  /// The name of the agent.
  final String askedBy;

  /// What the agent says about it.
  final String reason;

  /// The page itself. Build it once.
  final Widget Function() view;
}

/// Shows a page and completes when the user is done, with false when they closed
/// it instead. [end] takes it away.
typedef ShowPage = Future<bool> Function(ShownPage page, CancelToken end);
