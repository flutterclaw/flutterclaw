import 'dart:async';
import 'dart:collection';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import 'inapp_settings.dart';
import 'page_picture.dart';
import 'page_world_runner.dart';
import 'quiet_failure.dart';
import 'shown_view.dart';
import 'web_engine.dart';

/// A page of the plugin. It begins without a window, is handed to a widget when
/// the user goes on with it, and lives on without a window afterwards.
final class InAppPage implements EnginePage {
  InAppPage({
    required this._listener,
    required this.isAndroid,
    required this._isRouted,
    required this._homeHosts,
    required this._pixelRatio,
  });

  final PageListener _listener;
  final bool isAndroid;
  final bool _isRouted;
  final Set<String> _homeHosts;
  final double Function() _pixelRatio;

  final InAppWebViewKeepAlive _keptAlive = InAppWebViewKeepAlive();
  final Completer<void> _ready = Completer();
  late final HeadlessInAppWebView _headless = _makeHeadless();
  late final PageWorldRunner _runner = PageWorldRunner(
    (source) async => await _controller?.evaluateJavascript(source: source),
  );
  late final QuietFailure _quietFailure = QuietFailure(
    isLoading: () async => await _controller?.isLoading() ?? true,
    onStopped: () => _listener.onFailed('The connection failed.'),
  );
  InAppWebViewController? _controller;

  /// Whether a widget has taken it over at least once.
  bool _wasShown = false;
  bool _isClosed = false;

  /// iOS loads the address of a refused window in the page that asked for it.
  String? _refusedWindow;

  Future<void> start() async {
    await _headless.run();
    _controller = _headless.webViewController;
    // The rules of iOS are compiled before anything is loaded, and nothing is
    // loaded when that fails.
    await _ready.future.timeout(const Duration(seconds: 10));
  }

  late final InAppWebViewSettings _settings = pageSettings(
    isAndroid: isAndroid,
    isRouted: _isRouted,
    homeHosts: _homeHosts,
  );
  late final UnmodifiableListView<UserScript> _scripts = pageUserScripts(
    isAndroid: isAndroid,
  );

  HeadlessInAppWebView _makeHeadless() => HeadlessInAppWebView(
    initialSize: pageSize,
    initialUrlRequest: URLRequest(url: WebUri('about:blank')),
    initialSettings: _settings,
    initialUserScripts: _scripts,
    onLoadStart: _onLoadStart,
    onPageCommitVisible: _onCommit,
    onLoadStop: _onLoadStop,
    onUpdateVisitedHistory: _onHistory,
    onReceivedError: _onError,
    onTitleChanged: _onTitle,
    shouldOverrideUrlLoading: _onNavigation,
    shouldInterceptRequest: isAndroid ? _onRequest : null,
    onCreateWindow: _onWindow,
    onDownloadStarting: _onDownload,
    onJsAlert: _onAlert,
    onJsConfirm: _onConfirm,
    onJsPrompt: _onPrompt,
    onJsBeforeUnload: _onBeforeUnload,
    onPermissionRequest: _onPermission,
    onGeolocationPermissionsShowPrompt: _onPlace,
    onShowFileChooser: _onFileChooser,
    onRenderProcessGone: (_, _) => _listener.onCrashed(),
    onWebContentProcessDidTerminate: (_) => _listener.onCrashed(),
  );

  @override
  Widget view({required VoidCallback onGone}) => ShownView(
    onGone: () {
      // The controller of the widget is of no use any more, but the view of the
      // system lives on under the same name.
      _controller = _isClosed ? null : _controllerFor(_headless.platform.id);
      onGone();
    },
    child: InAppWebView(
      headlessWebView: _headless,
      keepAlive: _keptAlive,
      initialSettings: _settings,
      initialUserScripts: _scripts,
      onWebViewCreated: (controller) {
        _wasShown = true;
        _controller = controller;
      },
      onLoadStart: _onLoadStart,
      onPageCommitVisible: _onCommit,
      onLoadStop: _onLoadStop,
      onUpdateVisitedHistory: _onHistory,
      onReceivedError: _onError,
      onTitleChanged: _onTitle,
      shouldOverrideUrlLoading: _onNavigation,
      shouldInterceptRequest: isAndroid ? _onRequest : null,
      onCreateWindow: _onWindow,
      onDownloadStarting: _onDownload,
      onJsAlert: _onAlert,
      onJsConfirm: _onConfirm,
      onJsPrompt: _onPrompt,
      onJsBeforeUnload: _onBeforeUnload,
      onPermissionRequest: _onPermission,
      onGeolocationPermissionsShowPrompt: _onPlace,
      onShowFileChooser: _onFileChooser,
      onRenderProcessGone: (_, _) => _listener.onCrashed(),
      onWebContentProcessDidTerminate: (_) => _listener.onCrashed(),
    ),
  );

  InAppWebViewController _controllerFor(String id) =>
      InAppWebViewController.fromPlatformCreationParams(
        params: PlatformInAppWebViewControllerCreationParams(
          id: id,
          webviewParams: _headless.platform.params,
        ),
      );

  // Answers to the page.

  void _onLoadStart(InAppWebViewController _, WebUri? _) {
    _listener.onStarted();
    if (isAndroid) {
      // There it says that the document has changed, on iOS that it will.
      unawaited(_locate());
    } else {
      _quietFailure.watch();
    }
  }

  void _onCommit(InAppWebViewController _, WebUri? _) => unawaited(_locate());

  void _onHistory(InAppWebViewController _, WebUri? _, bool? _) =>
      unawaited(_locate());

  Future<void> _onLoadStop(InAppWebViewController _, WebUri? _) async {
    _quietFailure.stop();
    if (!_ready.isCompleted) return _ready.complete();
    await _locate();
    _listener.onFinished();
  }

  /// Asks the document itself. No page can take over `location`.
  Future<void> _locate() async {
    try {
      final href = await _controller
          ?.evaluateJavascript(
            source: 'location.href',
            contentWorld: isAndroid ? null : ourWorld,
          )
          .timeout(const Duration(seconds: 3));
      if (_isClosed || href is! String) return;
      if (Uri.tryParse(href) case final address?) _listener.onMoved(address);
    } on Exception {
      // The document is gone or hangs. The next one tells.
    }
  }

  void _onError(
    InAppWebViewController _,
    WebResourceRequest request,
    WebResourceError error,
  ) {
    // iOS only reports the page itself, and does not say so.
    if (!(request.isForMainFrame ?? !isAndroid)) return;
    // Given up for another address.
    if (error.type == WebResourceErrorType.CANCELLED) return;
    _quietFailure.stop();
    _listener.onFailed(error.description);
  }

  void _onTitle(InAppWebViewController _, String? title) =>
      _listener.onTitle(title ?? '');

  Future<NavigationActionPolicy> _onNavigation(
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
        if (_listener.onWindow(address.uriValue)) await load(address.uriValue);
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

  Future<WebResourceResponse?> _onRequest(
    InAppWebViewController _,
    WebResourceRequest request,
  ) async {
    final isAllowed = await _listener.mayLoad(
      request.url.uriValue,
      isMainFrame: request.isForMainFrame ?? false,
    );
    return isAllowed
        ? null
        : WebResourceResponse(
            contentType: 'text/plain',
            statusCode: 403,
            reasonPhrase: 'Refused',
            data: Uint8List(0),
          );
  }

  bool _onWindow(InAppWebViewController _, CreateWindowAction action) {
    final address = action.request.url;
    // On Android the address is that of the link under the finger, if any.
    final opensHere = _listener.onWindow(address?.uriValue);
    if (isAndroid) {
      if (opensHere && address != null) unawaited(load(address.uriValue));
    } else if (!opensHere) {
      _refusedWindow = address?.rawValue;
    }
    return false;
  }

  DownloadStartResponse _onDownload(
    InAppWebViewController _,
    DownloadStartRequest request,
  ) {
    _quietFailure.stop();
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

  JsAlertResponse _onAlert(InAppWebViewController _, JsAlertRequest request) =>
      JsAlertResponse(
        handledByClient: !_listener.onDialog(request.message ?? ''),
      );

  JsConfirmResponse _onConfirm(
    InAppWebViewController _,
    JsConfirmRequest request,
  ) => JsConfirmResponse(
    handledByClient: !_listener.onDialog(request.message ?? ''),
    action: JsConfirmResponseAction.CANCEL,
  );

  JsPromptResponse _onPrompt(
    InAppWebViewController _,
    JsPromptRequest request,
  ) => JsPromptResponse(
    handledByClient: !_listener.onDialog(request.message ?? ''),
    action: JsPromptResponseAction.CANCEL,
  );

  /// "Leave this page?" is always answered with yes: a page could keep the agent
  /// from ever leaving it.
  JsBeforeUnloadResponse _onBeforeUnload(
    InAppWebViewController _,
    JsBeforeUnloadRequest _,
  ) => JsBeforeUnloadResponse(
    handledByClient: true,
    action: JsBeforeUnloadResponseAction.CONFIRM,
  );

  PermissionResponse _onPermission(
    InAppWebViewController _,
    PermissionRequest request,
  ) => PermissionResponse(
    resources: request.resources,
    action: PermissionResponseAction.DENY,
  );

  GeolocationPermissionShowPromptResponse _onPlace(
    InAppWebViewController _,
    String origin,
  ) => GeolocationPermissionShowPromptResponse(origin: origin, allow: false);

  ShowFileChooserResponse _onFileChooser(
    InAppWebViewController _,
    ShowFileChooserRequest _,
  ) => ShowFileChooserResponse(handledByClient: !_listener.onFileChooser());

  // Orders of the agent.

  @override
  Future<void> load(Uri address) async => await _controller?.loadUrl(
    urlRequest: URLRequest(url: WebUri('$address')),
  );

  @override
  Future<void> stop() async {
    _quietFailure.stop();
    await _controller?.stopLoading();
  }

  @override
  Future<bool> back() async {
    final history = await _controller?.getCopyBackForwardList();
    final at = history?.currentIndex ?? 0;
    final before = at > 0 ? history?.list?.elementAtOrNull(at - 1) : null;
    if (before == null || before.url?.rawValue == 'about:blank') return false;
    await _controller?.goBack();
    return true;
  }

  @override
  Future<Object?> run(String body, Map<String, Object?> arguments) async {
    if (isAndroid) {
      return _runner.run(body, arguments, isWanted: () => !_isClosed);
    }
    final result = await _controller?.callAsyncJavaScript(
      functionBody: body,
      arguments: arguments,
      contentWorld: ourWorld,
    );
    if (result == null) throw const ScriptFailed('There is no page.');
    if (result.error case final error?) throw ScriptFailed(error);
    return result.value;
  }

  @override
  Future<Uint8List?> picture(int width) async =>
      await _controller?.takeScreenshot(
        screenshotConfiguration: ScreenshotConfiguration(
          compressFormat: CompressFormat.JPEG,
          quality: 80,
          // In logical pixels on both systems, which then multiply it.
          snapshotWidth: width / _pixelRatio(),
        ),
      );

  @override
  Future<Size?> size() async {
    final size = await run('return [innerWidth, innerHeight];', const {});
    return switch (size) {
      [final num width, final num height] when width >= 1 && height >= 1 =>
        Size(width.toDouble(), height.toDouble()),
      _ => null,
    };
  }

  @override
  Future<void> resize(Size size) async {
    if (!_wasShown) await _headless.setSize(size);
  }

  @override
  Future<void> close() async {
    if (_isClosed) return;
    _isClosed = true;
    _quietFailure.stop();
    final controller = _controller;
    _controller = null;
    if (_wasShown) {
      await InAppWebViewController.disposeKeepAlive(_keptAlive);
      controller?.dispose();
    } else {
      await _headless.dispose();
    }
  }
}
