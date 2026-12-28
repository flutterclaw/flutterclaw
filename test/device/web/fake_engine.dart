import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutterclaw/device/web/web_engine.dart';

/// A browser that does what the test says.
final class FakeEngine implements WebEngine {
  /// What was asked of it, in order.
  final List<String> calls = [];
  final List<FakePage> pages = [];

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
  Future<EnginePage> open(PageListener listener, Set<String> homeHosts) async {
    _call(['open', ...homeHosts].join(' '));
    await opening?.future;
    final page = FakePage(listener);
    pages.add(page);
    return page;
  }

  @override
  Future<void> clear() async => _call('clear');
}

final class FakePage implements EnginePage {
  FakePage(this.listener);

  final PageListener listener;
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
  Future<Object?> run(String body, Map<String, Object?> arguments) async =>
      await onRun?.call(body, arguments);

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
