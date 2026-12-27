import 'package:flutter/services.dart';
// ignore: depend_on_referenced_packages
import 'package:flutter_inappwebview_ios/flutter_inappwebview_ios.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/device/web/inapp_engine.dart';

// The plugin remembers its platform, so Android has a file of its own.
void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;

  void answer(String name, Future<Object?> Function(MethodCall call) handler) {
    final channel = MethodChannel(
      'com.pichillilorenzo/flutter_inappwebview_$name',
    );
    messenger.setMockMethodCallHandler(channel, handler);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  }

  setUp(IOSInAppWebViewPlatform.registerWith);

  test('goes on without a proxy on an old iOS', () async {
    answer('proxycontroller', (_) async => throw MissingPluginException());
    await InAppEngine(
      isAndroid: false,
      pixelRatio: () => 1,
    ).route(Uri.parse('http://127.0.0.1:4711'));
  });

  test('forgets cookies, storage and cache', () async {
    final calls = <String>[];
    for (final name in ['cookiemanager', 'webstoragemanager', 'manager']) {
      answer(name, (call) async {
        calls.add('$name ${call.method}');
        return true;
      });
    }
    await InAppEngine(isAndroid: false, pixelRatio: () => 1).clear();
    expect(calls, [
      'cookiemanager deleteAllCookies',
      'webstoragemanager removeDataModifiedSince',
      'manager clearAllCache',
    ]);
  });
}
