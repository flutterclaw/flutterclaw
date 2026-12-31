import 'dart:async';

import 'package:flutter_inappwebview/flutter_inappwebview.dart';

/// The sign-in page of the system (`ASWebAuthenticationSession`), which hands
/// back the address of [scheme] that the page ends at. Null when it was closed.
///
/// It needs no entry for the scheme in the app, and the app never sees what is
/// typed into it.
Future<Uri?> showSignInSheet(Uri page, String scheme) async {
  final ended = Completer<Uri?>();
  final session = await WebAuthenticationSession.create(
    url: WebUri.uri(page),
    callbackURLScheme: scheme,
    onComplete: (url, error) async {
      if (!ended.isCompleted) ended.complete(url);
    },
  );
  try {
    return await session.start() ? await ended.future : null;
  } finally {
    await session.dispose();
  }
}
