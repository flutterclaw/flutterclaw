import 'dart:async';
import 'dart:collection';

import 'package:fc_phone/fc_phone.dart' show PageDress;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import 'inapp_settings.dart';
import 'page_answers.dart';
import 'page_cookies.dart';
import 'page_window.dart';
import 'page_world_runner.dart';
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
    required this._dress,
    required this.userAgent,
    required this.cookies,
    required this._pixelRatio,
  });

  final PageListener _listener;
  final bool isAndroid;
  final bool _isRouted;
  final Set<String> _homeHosts;
  final PageDress _dress;

  @override
  final String userAgent;

  @override
  final PageCookies cookies;
  final double Function() _pixelRatio;

  final InAppWebViewKeepAlive _keptAlive = InAppWebViewKeepAlive();
  late final HeadlessInAppWebView _headless = _makeHeadless();
  late final PageWorldRunner _runner = PageWorldRunner(
    (source) async => await _controller?.evaluateJavascript(source: source),
  );
  late final PageAnswers _answers = PageAnswers(
    listener: _listener,
    isAndroid: isAndroid,
    blocked: _dress.blocked,
    controller: () => _controller,
    load: load,
    whereTo: (windowId) => whereWindowGoes(windowId, _settings, _scripts),
  );
  InAppWebViewController? _controller;

  /// Whether a widget has taken it over at least once.
  bool _wasShown = false;

  Future<void> start() async {
    await _headless.run();
    _controller = _headless.webViewController;
    // The rules of iOS are compiled before anything is loaded, and nothing is
    // loaded when that fails.
    await _answers.isReady.future.timeout(const Duration(seconds: 10));
  }

  late final InAppWebViewSettings _settings = pageSettings(
    isAndroid: isAndroid,
    isRouted: _isRouted,
    homeHosts: _homeHosts,
    userAgent: userAgent,
    blocked: _dress.blocked,
  );
  late final UnmodifiableListView<UserScript> _scripts = pageUserScripts(
    isAndroid: isAndroid,
  );

  HeadlessInAppWebView _makeHeadless() => HeadlessInAppWebView(
    initialSize: Size(_dress.width.toDouble(), _dress.height.toDouble()),
    initialUrlRequest: URLRequest(url: WebUri('about:blank')),
    initialSettings: _settings,
    initialUserScripts: _scripts,
    onLoadStart: _answers.onLoadStart,
    onPageCommitVisible: _answers.onCommit,
    onLoadStop: _answers.onLoadStop,
    onUpdateVisitedHistory: _answers.onHistory,
    onReceivedError: _answers.onError,
    onTitleChanged: _answers.onTitle,
    shouldOverrideUrlLoading: _answers.onNavigation,
    shouldInterceptRequest: isAndroid ? _answers.onRequest : null,
    onCreateWindow: _answers.onWindow,
    onDownloadStarting: _answers.onDownload,
    onJsAlert: _answers.onAlert,
    onJsConfirm: _answers.onConfirm,
    onJsPrompt: _answers.onPrompt,
    onJsBeforeUnload: _answers.onBeforeUnload,
    onPermissionRequest: _answers.onPermission,
    onGeolocationPermissionsShowPrompt: _answers.onPlace,
    onShowFileChooser: _answers.onFileChooser,
    onRenderProcessGone: (_, _) => _listener.onCrashed(),
    onWebContentProcessDidTerminate: (_) => _listener.onCrashed(),
  );

  @override
  Widget view({required VoidCallback onGone}) => ShownView(
    onGone: () {
      // The controller of the widget is of no use any more, but the view of the
      // system lives on under the same name.
      _controller = _answers.isClosed
          ? null
          : _controllerFor(_headless.platform.id);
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
      onLoadStart: _answers.onLoadStart,
      onPageCommitVisible: _answers.onCommit,
      onLoadStop: _answers.onLoadStop,
      onUpdateVisitedHistory: _answers.onHistory,
      onReceivedError: _answers.onError,
      onTitleChanged: _answers.onTitle,
      shouldOverrideUrlLoading: _answers.onNavigation,
      shouldInterceptRequest: isAndroid ? _answers.onRequest : null,
      onCreateWindow: _answers.onWindow,
      onDownloadStarting: _answers.onDownload,
      onJsAlert: _answers.onAlert,
      onJsConfirm: _answers.onConfirm,
      onJsPrompt: _answers.onPrompt,
      onJsBeforeUnload: _answers.onBeforeUnload,
      onPermissionRequest: _answers.onPermission,
      onGeolocationPermissionsShowPrompt: _answers.onPlace,
      onShowFileChooser: _answers.onFileChooser,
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

  // Orders of the agent.

  @override
  Future<void> load(Uri address) async => await _controller?.loadUrl(
    urlRequest: URLRequest(url: WebUri('$address')),
  );

  @override
  Future<void> stop() async {
    _answers.quietFailure.stop();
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
  Future<bool> forward() async {
    if (!(await _controller?.canGoForward() ?? false)) return false;
    await _controller?.goForward();
    return true;
  }

  @override
  Future<Object?> run(
    String body,
    Map<String, Object?> arguments, {
    bool isOfPage = false,
    bool Function()? isWanted,
  }) async {
    if (isAndroid) {
      return _runner.run(
        body,
        arguments,
        isWanted: () => !_answers.isClosed && (isWanted?.call() ?? true),
      );
    }
    final result = await _controller?.callAsyncJavaScript(
      functionBody: body,
      arguments: arguments,
      contentWorld: isOfPage ? ContentWorld.PAGE : ourWorld,
    );
    if (result == null) throw const ScriptFailed('There is no page.');
    if (result.error case final error?) throw ScriptFailed(error);
    return result.value;
  }

  static const String _starting = 'start';

  @override
  Future<void> startWith(List<String> scripts) async {
    final controller = _controller;
    await controller?.removeUserScriptsByGroupName(groupName: _starting);
    for (final script in scripts) {
      await controller?.addUserScript(
        userScript: UserScript(
          groupName: _starting,
          source: script,
          injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
          forMainFrameOnly: false,
          contentWorld: ContentWorld.PAGE,
        ),
      );
    }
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
    if (_answers.isClosed) return;
    _answers.isClosed = true;
    _answers.quietFailure.stop();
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
