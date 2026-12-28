import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// What the user has copied in another app, and what a field does with it. Also plays
/// the menu of iOS 16 and later, and another app that can work with a selected text.
///
/// The system has that menu if `tester.platformDispatcher` says so with
/// `supportsShowingSystemContextMenu`.
final class Copied {
  Copied(this._tester, {this.text, this.hasPicture = false}) {
    final messenger = _tester.binding.defaultBinaryMessenger
      ..setMockMethodCallHandler(SystemChannels.platform, _answer)
      ..setMockMethodCallHandler(
        SystemChannels.processText,
        (call) async => call.method == 'ProcessText.queryTextActions'
            ? {'org.other/.Define': 'Define'}
            : null,
      );
    addTearDown(
      () => messenger
        ..setMockMethodCallHandler(SystemChannels.platform, null)
        ..setMockMethodCallHandler(SystemChannels.processText, null),
    );
  }

  final WidgetTester _tester;
  String? text;

  /// Whether it is a picture. [text] can be there as well.
  bool hasPicture;

  /// Until then the phone does not say whether it is a picture.
  Completer<void>? delay;

  /// How often somebody has asked whether it is a picture.
  int looks = 0;

  /// What was read, which is when a system asks the user or tells them.
  final List<String> reads = [];

  /// What iOS was asked to show in its own menu, one list for every time.
  final List<List<Map<Object?, Object?>>> menus = [];

  /// The items of the last one: the words of ours, and the kind of those that the
  /// system names itself.
  List<Object?> get menu => [
    for (final item in menus.last) item['title'] ?? item['type'],
  ];

  Future<bool> look() async {
    looks++;
    await delay?.future;
    return hasPicture;
  }

  Future<bool> takePicture() async {
    reads.add('picture');
    return hasPicture;
  }

  Future<Object?> _answer(MethodCall call) async {
    switch (call.method) {
      case 'Clipboard.hasStrings':
        return {'value': text != null};
      case 'Clipboard.getData':
        reads.add('text');
        return text == null ? null : {'text': text};
      case 'ContextMenu.showSystemContextMenu':
        final arguments = call.arguments as Map<Object?, Object?>;
        menus.add((arguments['items']! as List).cast());
    }
    return null;
  }

  /// Presses the item [word] of ours in the menu of iOS, which then closes it.
  Future<void> press(String word) async {
    final item = menus.last.singleWhere((item) => item['title'] == word);
    for (final call in [
      MethodCall('ContextMenu.onPerformCustomAction', [0, item['id']]),
      const MethodCall('ContextMenu.onDismissSystemContextMenu', [0]),
    ]) {
      await _tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        SystemChannels.platform.name,
        SystemChannels.platform.codec.encodeMethodCall(call),
        (_) {},
      );
    }
    await _tester.pumpAndSettle();
  }
}
