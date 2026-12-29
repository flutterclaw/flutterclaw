import 'dart:async';
import 'dart:typed_data';

import 'package:fc_phone/fc_phone.dart' show PageDress, WebCookie, WebCookies;
import 'package:flutter/widgets.dart';
import 'package:flutterclaw/device/web/web_engine.dart';

/// A browser that does what the test says.
final class FakeEngine implements WebEngine {
  /// What was asked of it, in order.
  final List<String> calls = [];
  final List<FakePage> pages = [];

  @override
  final FakeCookies cookies = FakeCookies();

  /// Holds up [open].
  Completer<void>? opening;

  /// Thrown by the next call.
  Exception? nextError;

  void _call(String call) {
    calls.add(call);
    if (nextError case final error?) {
      nextError = null;
      throw error;
    }
  }

  @override
  Future<void> route(Uri? proxy) async => _call('route $proxy');

  @override
  Future<EnginePage> open(
    PageListener listener,
    Set<String> homeHosts,
    PageDress dress,
  ) async {
    _call(['open', ...homeHosts].join(' '));
    await opening?.future;
    final page = FakePage(listener, dress, cookies);
    pages.add(page);
    return page;
  }

  @override
  Future<void> clear() async => _call('clear');
}

final class FakePage implements EnginePage {
  FakePage(this.listener, this.dress, this.cookies);

  final PageListener listener;
  final PageDress dress;
  List<String> starts = const [];
  @override
  final FakeCookies cookies;

  @override
  String get userAgent => dress.userAgent ?? 'Normal/1';
  final List<String> calls = [];

  /// What happens when an address is loaded. The usual page comes at once.
  void Function(Uri address)? onLoad;
  FutureOr<Object?> Function(String body, Map<String, Object?> arguments)?
  onRun;
  bool hasHistory = false;
  Uint8List? jpeg = Uint8List.fromList([1, 2, 3]);
  VoidCallback? onGone;
  bool isClosed = false;

  /// Holds up [close].
  Completer<void>? closing;

  void arrive(Uri address) {
    listener
      ..onStarted()
      ..onMoved(address)
      ..onFinished();
  }

  @override
  Future<void> load(Uri address) async {
    calls.add('load $address');
    (onLoad ?? arrive)(address);
  }

  @override
  Future<void> stop() async => calls.add('stop');

  @override
  Future<bool> back() async {
    calls.add('back');
    if (hasHistory) arrive(Uri.parse('https://before.example/'));
    return hasHistory;
  }

  @override
  Future<bool> forward() async {
    calls.add('forward');
    if (hasHistory) arrive(Uri.parse('https://after.example/'));
    return hasHistory;
  }

  @override
  Future<Object?> run(
    String body,
    Map<String, Object?> arguments, {
    bool isOfPage = false,
    bool Function()? isWanted,
  }) async {
    if (isOfPage) {
      calls.add('in page');
      this.isWanted = isWanted;
    }
    return await onRun?.call(body, arguments);
  }

  /// Whether somebody still waits for the last script of the page.
  bool Function()? isWanted;

  @override
  Future<void> startWith(List<String> scripts) async => starts = scripts;

  @override
  Future<Uint8List?> picture(int width) async {
    calls.add('picture $width');
    return jpeg;
  }

  @override
  Future<Size?> size() async => const Size(400, 800);

  @override
  Future<void> resize(Size size) async =>
      calls.add('resize ${size.width.round()}x${size.height.round()}');

  @override
  Widget view({required VoidCallback onGone}) {
    this.onGone = onGone;
    return const Placeholder();
  }

  @override
  Future<void> close() async {
    await closing?.future;
    isClosed = true;
    calls.add('close');
  }
}

final class FakeCookies implements WebCookies {
  final Map<Uri, List<WebCookie>> jar = {};

  @override
  Future<List<WebCookie>> of(Uri page) async => jar[page] ?? const [];

  @override
  Future<bool> set(Uri page, WebCookie cookie) async {
    (jar[page] ??= []).add(cookie);
    return true;
  }

  @override
  Future<void> delete(Uri page, WebCookie cookie) async =>
      jar[page]?.remove(cookie);
}
