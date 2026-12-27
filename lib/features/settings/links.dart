import 'package:flutter/widgets.dart';

import '../../app/parts/attempt.dart';
import '../../app/services/outside.dart';

/// The addresses of the project and of what it builds on.
abstract final class Links {
  static final Uri source = Uri.https('github.com', '/flutterclaw/flutterclaw');
  static final Uri issues = Uri.https(
    'github.com',
    '/flutterclaw/flutterclaw/issues',
  );
  static final Uri privacy = Uri.https(
    'github.com',
    '/flutterclaw/flutterclaw/blob/master/docs/privacy.md',
  );
  static final Uri hermes = Uri.https(
    'github.com',
    '/NousResearch/hermes-agent',
  );
  static final Uri openClaw = Uri.https('github.com', '/openclaw/openclaw');
}

/// Shows [page] above the app.
Future<void> browse(BuildContext context, Outside outside, Uri page) =>
    attempt(context, () => outside.browse(page));

/// Shares [text] from the button of [context].
Future<void> shareText(BuildContext context, Outside outside, String text) =>
    attempt(context, () => outside.share(text: text, from: context));
