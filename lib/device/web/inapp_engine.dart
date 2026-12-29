import 'dart:io' show Platform;

import 'package:fc_phone/fc_phone.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import 'inapp_page.dart';
import 'page_cookies.dart';
import 'web_engine.dart';

/// [WebEngine] with the plugin flutter_inappwebview.
final class InAppEngine implements WebEngine {
  InAppEngine({required this.isAndroid, required this._pixelRatio});

  final bool isAndroid;

  /// Pixels of the screen per logical pixel.
  final double Function() _pixelRatio;

  /// Nobody listens there, and no app may (ports below 1024 are the system's).
  static final Uri _nowhere = Uri.parse('http://127.0.0.1:1');

  /// Whether pages load through the proxy. False on iOS before 17.
  bool _isRouted = false;

  @override
  Future<void> route(Uri? proxy) async {
    // The plugin does not say when Android cannot do it.
    if (isAndroid &&
        !(await WebViewFeature.isFeatureSupported(
              WebViewFeature.PROXY_OVERRIDE,
            ) &&
            await WebViewFeature.isFeatureSupported(
              WebViewFeature.DOCUMENT_START_SCRIPT,
            ))) {
      throw const PhoneUnavailable(
        Obstacle.unsupported,
        'The Android System WebView of this phone is too old for the browser. '
        'The user can update it in the Play Store.',
      );
    }
    try {
      await ProxyController.instance().setProxyOverride(
        settings: ProxySettings(
          proxyRules: [
            ProxyRule(url: '${proxy ?? _nowhere}', allowFailover: false),
          ],
          // Android leaves out this phone and its neighbors otherwise.
          removeImplicitRules: true,
        ),
      );
      _isRouted = true;
    } on MissingPluginException {
      // The plugin offers it on iOS from 17 on. There, the rules of
      // `homeAddressFilters` stand in for it.
      _isRouted = false;
    }
  }

  @override
  late final PageCookies cookies = PageCookies(isAndroid: isAndroid);

  String? _normalAgent;

  /// What Chrome or Safari of this phone says.
  Future<String> _agentOf(PageDress dress) async =>
      dress.userAgent ??
      (_normalAgent ??= normalAgent(
        await InAppWebViewController.getDefaultUserAgent(),
        version: isAndroid
            ? null
            : RegExp(r'\d+(\.\d+)?')
                  .firstMatch(Platform.operatingSystemVersion)?[0],
      ));

  @override
  Future<EnginePage> open(
    PageListener listener,
    Set<String> homeHosts,
    PageDress dress,
  ) async {
    if (isAndroid) {
      await ServiceWorkerController.setAllowContentAccess(false);
      await ServiceWorkerController.setAllowFileAccess(false);
    }
    final page = InAppPage(
      listener: listener,
      isAndroid: isAndroid,
      isRouted: _isRouted,
      homeHosts: homeHosts,
      dress: dress,
      userAgent: await _agentOf(dress),
      cookies: cookies,
      pixelRatio: _pixelRatio,
    );
    try {
      await page.start();
    } on Object {
      // The system has it already, and nobody else knows of it.
      await page.close();
      rethrow;
    }
    return page;
  }

  @override
  Future<void> clear() async {
    await CookieManager.instance().deleteAllCookies();
    if (isAndroid) {
      await WebStorageManager.instance().deleteAllData();
    } else {
      await WebStorageManager.instance().removeDataModifiedSince(
        dataTypes: WebsiteDataType.ALL,
        date: DateTime.fromMillisecondsSinceEpoch(0),
      );
    }
    await InAppWebViewController.clearAllCache();
  }
}
