/// The browsers that a page can be told it is in.
enum PageBrowser { chrome, safari }

/// What the normal browser of the phone says that it is, made out of what a web
/// view says. Many sites turn away web views, sign-ins among them.
///
/// [version] is that of iOS, such as `18.5`, which Safari shares. Web views
/// leave it out there.
String normalAgent(String webView, {String? version}) {
  if (version == null) {
    // Chrome keeps the kind of the phone and its exact version to itself.
    return agentOf(PageBrowser.chrome, isDesktop: false, normal: webView);
  }
  if (webView.contains('Safari/')) return webView;
  // An iPad can take itself for a Mac.
  if (!webView.contains('Mobile/')) {
    return '$webView Version/$version Safari/605.1.15';
  }
  return webView.replaceFirst(
    RegExp(r'Mobile/\w+$'),
    'Version/$version Mobile/15E148 Safari/604.1',
  );
}

/// What [browser] says on a phone or a computer. The versions are those of
/// [normal], the browser of this phone, as far as it has them.
String agentOf(
  PageBrowser browser, {
  required bool isDesktop,
  required String normal,
}) {
  final chrome = RegExp(r'Chrome/(\d+)').firstMatch(normal)?[1] ?? '145';
  final safari = RegExp(r'Version/([\d.]+)').firstMatch(normal)?[1] ?? '18.5';
  return switch ((browser, isDesktop)) {
    (PageBrowser.chrome, true) =>
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
          '(KHTML, like Gecko) Chrome/$chrome.0.0.0 Safari/537.36',
    (PageBrowser.chrome, false) =>
      'Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 '
          '(KHTML, like Gecko) Chrome/$chrome.0.0.0 Mobile Safari/537.36',
    (PageBrowser.safari, true) =>
      'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 '
          '(KHTML, like Gecko) Version/$safari Safari/605.1.15',
    (PageBrowser.safari, false) =>
      'Mozilla/5.0 (iPhone; CPU iPhone OS 18_5 like Mac OS X) '
          'AppleWebKit/605.1.15 (KHTML, like Gecko) Version/$safari '
          'Mobile/15E148 Safari/604.1',
  };
}

/// The browser that says [agent].
PageBrowser browserOf(String agent) =>
    agent.contains('Chrome/') ? PageBrowser.chrome : PageBrowser.safari;
