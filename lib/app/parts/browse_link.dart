import 'dart:async';

import 'package:flutter/widgets.dart';

import '../services/app_services.dart';
import 'attempt.dart';

/// Follows a link in a text that somebody else may have written: only to pages
/// with an encrypted connection, and to nothing else.
void browseLink(BuildContext context, WidgetRef ref, Uri address) {
  if (!address.isScheme('https')) return;
  unawaited(attempt(context, () => ref.read(outsideProvider).browse(address)));
}
