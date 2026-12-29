import 'dart:async';
import 'dart:collection';

import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import 'page_blocking.dart';

/// Where the new window [windowId] of a page goes, on Android.
///
/// The system tells only the window itself. So there is one for a moment, which
/// loads nothing. Null when it goes nowhere in time, such as one that a page
/// writes into by itself.
Future<Uri?> whereWindowGoes(
  int windowId,
  InAppWebViewSettings settings,
  UnmodifiableListView<UserScript> scripts,
) async {
  final found = Completer<Uri?>();
  void note(WebUri? address) {
    if (found.isCompleted || address == null) return;
    if (address.isScheme('http') || address.isScheme('https')) {
      found.complete(address.uriValue);
    }
  }

  final window = HeadlessInAppWebView(
    windowId: windowId,
    initialSettings: settings,
    initialUserScripts: scripts,
    shouldOverrideUrlLoading: (_, action) async {
      note(action.request.url);
      return NavigationActionPolicy.CANCEL;
    },
    shouldInterceptRequest: (_, request) async {
      if (request.isForMainFrame ?? true) note(request.url);
      return refusal();
    },
    onCreateWindow: (_, _) => false,
    onJsAlert: (_, _) => JsAlertResponse(handledByClient: true),
    onJsConfirm: (_, _) => JsConfirmResponse(handledByClient: true),
    onJsPrompt: (_, _) => JsPromptResponse(handledByClient: true),
  );
  try {
    await window.run();
    return await found.future.timeout(
      const Duration(seconds: 3),
      onTimeout: () => null,
    );
  } finally {
    await window.dispose();
  }
}
