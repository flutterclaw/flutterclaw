import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:logging/logging.dart';

import '../../device/error_kind.dart';
import 'broken_part.dart';

final Logger _log = Logger('app.errors');

/// Catches what nobody else has caught, and writes it down. It stays on this
/// phone: the user can read it under *Log* and share it if they like.
void catchErrors() {
  FlutterError.onError = (details) {
    if (details.silent) return;
    _log.severe(
      'In ${details.library}: ${outlineOf(details.exception)}',
      null,
      details.stack,
    );
    if (kDebugMode) FlutterError.presentError(details);
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    _log.severe('Not caught: ${outlineOf(error)}', null, stack);
    return true;
  };
  // The red one says more to whoever is writing the app.
  if (!kDebugMode) ErrorWidget.builder = (_) => const BrokenPart();
}

/// What may be written about [error]. Mistakes in the code describe themselves;
/// all others can have words of the user or of an agent in them.
@visibleForTesting
String outlineOf(Object error) => switch (error) {
  FlutterError() ||
  AssertionError() ||
  StateError() ||
  TypeError() ||
  UnimplementedError() ||
  UnsupportedError() ||
  ConcurrentModificationError() => _firstLines('$error'),
  _ => kindOf(error),
};

String _firstLines(String text) {
  final lines = text.split('\n').take(3).join(' ');
  return lines.length <= 400 ? lines : lines.substring(0, 400);
}
