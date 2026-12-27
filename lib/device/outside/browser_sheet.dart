import 'dart:async';

import 'package:flutter_inappwebview/flutter_inappwebview.dart';

/// The browser of the user above this app: the app goes on running below it,
/// and the sign-ins of the browser are there.
abstract interface class BrowserSheet {
  /// Completes when it is closed. Throws when there is no such browser.
  Future<void> show(Uri page);

  Future<void> close();
}

/// A Custom Tab on Android and SFSafariViewController on iOS, both by
/// flutter_inappwebview, which says when they are closed.
final class PluginBrowserSheet implements BrowserSheet {
  _Sheet? _open;

  @override
  Future<void> show(Uri page) async {
    await close();
    final sheet = _open = _Sheet();
    try {
      await sheet
          .open(
            url: WebUri('$page'),
            settings: ChromeSafariBrowserSettings(
              // The system could end the app while it waits for a sign-in.
              keepAliveEnabled: true,
              showTitle: true,
            ),
          )
          // Without a window, the plugin for iOS never answers.
          .timeout(const Duration(seconds: 10));
      await sheet.closed.future;
    } finally {
      if (identical(_open, sheet)) _open = null;
    }
  }

  @override
  Future<void> close() async {
    final sheet = _open;
    _open = null;
    if (sheet == null || sheet.closed.isCompleted) return;
    if (sheet.isOpened()) await sheet.close();
    sheet.end();
  }
}

final class _Sheet extends ChromeSafariBrowser {
  final Completer<void> closed = Completer();

  void end() {
    if (!closed.isCompleted) closed.complete();
  }

  @override
  void onClosed() => end();
}
