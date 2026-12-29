import 'package:flutter/widgets.dart';

import '../../app/parts/attempt.dart';
import '../../app/services/outside.dart';

/// The addresses of the project and of what it builds on.
abstract final class Links {
  static final Uri source = Uri.https('github.com', '/flutterclaw/flutterclaw');
  static final Uri releases = Uri.https(
    'github.com',
    '/flutterclaw/flutterclaw/releases',
  );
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

  /// A mail to us about an answer, which the user reads and sends. It begins with
  /// what we need to know, the same in every language.
  static Uri answerReport(String text, {String? model}) {
    // Not every app for mail takes an address of any length.
    final start = text.characters.take(4000).toString();
    final body = [
      if (model != null) 'Model: $model',
      start,
      if (start.length < text.length) '[…]',
    ].join('\n\n');
    // Not `queryParameters`, which would write a plus for every space.
    return Uri(
      scheme: 'mailto',
      path: 'contact@flutterclaw.ai',
      query:
          'subject=${Uri.encodeComponent('Report of an answer')}'
          '&body=${Uri.encodeComponent(body)}',
    );
  }
}

/// Shows [page] above the app.
Future<void> browse(BuildContext context, Outside outside, Uri page) =>
    attempt(context, () => outside.browse(page));

/// Shares [text] from the button of [context].
Future<void> shareText(BuildContext context, Outside outside, String text) =>
    attempt(context, () => outside.share(text: text, from: context));
