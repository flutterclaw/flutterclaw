import 'dart:async';

import 'package:fc_phone/fc_phone.dart' show PageLoads;
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:logging/logging.dart';

import '../error_kind.dart';
import 'inapp_settings.dart';
import 'page_blocking.dart';
import 'quiet_failure.dart';
import 'web_engine.dart';

final Logger _log = Logger('app.device.web');

/// What a page of the plugin asks and tells, put into the words of
/// [PageListener].
final class PageAnswers {
  PageAnswers({
    required this._listener,
    required this.isAndroid,
    required this._blocked,
    required this._controller,
    required this._load,
    required this._whereTo,
  });

  final PageListener _listener;
  final bool isAndroid;
  final Set<PageLoads> _blocked;
  final InAppWebViewController? Function() _controller;
  final Future<void> Function(Uri address) _load;

  /// Where the new window with that number goes, on Android.
  final Future<Uri?> Function(int windowId) _whereTo;

  /// Completes when the empty page is there with which it begins.
  final Completer<void> isReady = Completer();
  bool isClosed = false;
  late final QuietFailure quietFailure = QuietFailure(
    isLoading: () async => await _controller()?.isLoading() ?? true,
    onStopped: () => _listener.onFailed('The connection failed.'),
  );

  /// iOS loads the address of a refused window in the page that asked for it.
  String? _refusedWindow;

  void onLoadStart(InAppWebViewController _, WebUri? _) {
    _listener.onStarted();
    if (isAndroid) {
      // There it says that the document has changed, on iOS that it will.
      unawaited(_locate());
    } else {
      quietFailure.watch();
    }
  }

  void onCommit(InAppWebViewController _, WebUri? _) => unawaited(_locate());

  void onHistory(InAppWebViewController _, WebUri? _, bool? _) =>
      unawaited(_locate());

  Future<void> onLoadStop(InAppWebViewController _, WebUri? _) async {
    quietFailure.stop();
    if (!isReady.isCompleted) return isReady.complete();
    await _locate();
    _listener.onFinished();
  }

  /// Asks the document itself. No page can take over `location`.
  Future<void> _locate() async {
    try {
      final href = await _controller()
          ?.evaluateJavascript(
            source: 'location.href',
            contentWorld: isAndroid ? null : ourWorld,
          )
          .timeout(const Duration(seconds: 3));
      if (isClosed || href is! String) return;
      if (Uri.tryParse(href) case final address?) _listener.onMoved(address);
    } on Exception {
      // The document is gone or hangs. The next one tells.
    }
  }

  void onError(
    InAppWebViewController _,
    WebResourceRequest request,
    WebResourceError error,
  ) {
    // iOS only reports the page itself, and does not say so.
    if (!(request.isForMainFrame ?? !isAndroid)) return;
    // Given up for another address.
    if (error.type == WebResourceErrorType.CANCELLED) return;
    quietFailure.stop();
    _listener.onFailed(error.description);
  }

  void onTitle(InAppWebViewController _, String? title) =>
      _listener.onTitle(title ?? '');

  Future<NavigationActionPolicy> onNavigation(
    InAppWebViewController _,
    NavigationAction action,
  ) async {
    final address = action.request.url;
    if (address == null) return NavigationActionPolicy.CANCEL;
    if (action.isForMainFrame && _refusedWindow == address.rawValue) {
      _refusedWindow = null;
      return NavigationActionPolicy.CANCEL;
    }
    if (!isAndroid) {
      if (action.shouldPerformDownload ?? false) {
        _listener.onDownload(address.uriValue, _nameOf(address));
        return NavigationActionPolicy.CANCEL;
      }
      if (!action.isForMainFrame && action.targetFrame == null) {
        // A link to a new window. Refused here, the window is never made.
        if (_listener.onWindow(address.uriValue)) await _load(address.uriValue);
        return NavigationActionPolicy.CANCEL;
      }
    }
    return await _listener.mayOpen(
          address.uriValue,
          isMainFrame: action.isForMainFrame,
        )
        ? NavigationActionPolicy.ALLOW
        : NavigationActionPolicy.CANCEL;
  }

  Future<WebResourceResponse?> onRequest(
    InAppWebViewController _,
    WebResourceRequest request,
  ) async {
    final isMainFrame = request.isForMainFrame ?? false;
    if (!isMainFrame && _blocked.contains(partOf(request))) return refusal();
    final isAllowed = await _listener.mayLoad(
      request.url.uriValue,
      isMainFrame: isMainFrame,
    );
    return isAllowed ? null : refusal();
  }

  bool onWindow(InAppWebViewController _, CreateWindowAction action) {
    if (isAndroid) {
      if (_isFollowing) return false;
      _listener.onWindowAsked();
      unawaited(_follow(action.windowId));
      return true;
    }
    final address = action.request.url;
    if (!_listener.onWindow(address?.uriValue)) {
      _refusedWindow = address?.rawValue;
    }
    return false;
  }

  /// A page that opens windows in a loop gets no more than one at a time.
  bool _isFollowing = false;

  Future<void> _follow(int windowId) async {
    _isFollowing = true;
    Uri? address;
    try {
      address = await _whereTo(windowId);
    } on Exception catch (error) {
      _log.info('A window could not be followed: ${kindOf(error)}');
    } finally {
      _isFollowing = false;
      if (!isClosed && _listener.onWindow(address) && address != null) {
        await _load(address);
      }
    }
  }

  DownloadStartResponse onDownload(
    InAppWebViewController _,
    DownloadStartRequest request,
  ) {
    quietFailure.stop();
    _listener.onDownload(
      request.url.uriValue,
      request.suggestedFilename ?? _nameOf(request.url),
    );
    return DownloadStartResponse(handled: true);
  }

  static String _nameOf(WebUri address) {
    final parts = address.uriValue.pathSegments;
    return parts.isEmpty ? '' : parts.last;
  }

  JsAlertResponse onAlert(InAppWebViewController _, JsAlertRequest request) =>
      JsAlertResponse(
        handledByClient: !_listener.onDialog(request.message ?? ''),
      );

  JsConfirmResponse onConfirm(
    InAppWebViewController _,
    JsConfirmRequest request,
  ) => JsConfirmResponse(
    handledByClient: !_listener.onDialog(request.message ?? ''),
    action: JsConfirmResponseAction.CANCEL,
  );

  JsPromptResponse onPrompt(InAppWebViewController _, JsPromptRequest request) {
    final question = request.message ?? '';
    if (_listener.answerTo(question) case final answer?) {
      return JsPromptResponse(
        handledByClient: true,
        action: JsPromptResponseAction.CONFIRM,
        value: answer,
      );
    }
    return JsPromptResponse(
      handledByClient: !_listener.onDialog(question),
      action: JsPromptResponseAction.CANCEL,
    );
  }

  /// "Leave this page?" is always answered with yes: a page could keep the agent
  /// from ever leaving it.
  JsBeforeUnloadResponse onBeforeUnload(
    InAppWebViewController _,
    JsBeforeUnloadRequest _,
  ) => JsBeforeUnloadResponse(
    handledByClient: true,
    action: JsBeforeUnloadResponseAction.CONFIRM,
  );

  PermissionResponse onPermission(
    InAppWebViewController _,
    PermissionRequest request,
  ) => PermissionResponse(
    resources: request.resources,
    action: PermissionResponseAction.DENY,
  );

  GeolocationPermissionShowPromptResponse onPlace(
    InAppWebViewController _,
    String origin,
  ) => GeolocationPermissionShowPromptResponse(origin: origin, allow: false);

  ShowFileChooserResponse onFileChooser(
    InAppWebViewController _,
    ShowFileChooserRequest _,
  ) => ShowFileChooserResponse(handledByClient: !_listener.onFileChooser());
}
