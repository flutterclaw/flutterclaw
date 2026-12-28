import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:fc_native/fc_native.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/services/app_lock.dart' show Door;
import 'package:flutterclaw/app/state/preferences.dart';
import 'package:flutterclaw/boot/window/lock_page.dart';

import '../support/app_harness.dart';
import 'user.dart' show englishWords;

const _chat = 'Trip to Lisbon';

/// In the tree at all, drawn or not.
Finder _anywhere(String text) => find.text(text, skipOffstage: false);
final _door = find.byType(LockPage);
final _unlock = find.text(englishWords.bootLockUnlock);

TestApp _locked({
  LockAfter after = LockAfter.atOnce,
  NativeUnlock? person,
  bool isAndroid = true,
}) {
  final app = TestApp(
    isAndroid: isAndroid,
    preferences: {
      'welcomed': true,
      'app_lock': true,
      'app_lock_after': after.name,
    },
  )..fillWithSamples();
  app.owner.person = person;
  return app;
}

extension on WidgetTester {
  void leave() {
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      binding.handleAppLifecycleStateChanged(state);
    }
  }

  void comeBack() {
    for (final state in [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      binding.handleAppLifecycleStateChanged(state);
    }
  }

  /// All that a screen reader can find.
  List<String> get readable {
    final labels = <String>[];
    bool visit(SemanticsNode node) {
      labels.add(node.label);
      node.visitChildren(visit);
      return true;
    }

    visit(binding.renderViews.first.owner!.semanticsOwner!.rootSemanticsNode!);
    return labels;
  }

  bool reads(String text) => readable.any((label) => label.contains(text));
}

void main() {
  testWidgets('the first look asks by itself, and builds nothing before', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final app = _locked();
    await app.pump(tester, hasDoor: true, settle: false);
    await tester.pump(const Duration(seconds: 1));
    expect(app.owner.asked, [englishWords.bootLockReason]);
    expect(_door, findsOneWidget);
    expect(find.byType(Navigator, skipOffstage: false), findsNothing);
    expect(tester.reads(_chat), isFalse);
    app.owner.answer(NativeUnlock.yes);
    await tester.pumpAndSettle();
    expect(_door, findsNothing);
    expect(find.text(_chat), findsOneWidget);
    expect(tester.reads(_chat), isTrue);
    semantics.dispose();
  });

  testWidgets('a no is quiet, and the button asks again', (tester) async {
    final app = _locked(person: NativeUnlock.cancelled);
    await app.pump(tester, hasDoor: true);
    expect(app.owner.asked, hasLength(1));
    expect(find.text(englishWords.bootLockRefused), findsNothing);
    app.owner.person = NativeUnlock.refused;
    await tester.tap(_unlock);
    await tester.pumpAndSettle();
    expect(find.text(englishWords.bootLockRefused), findsOneWidget);
    app.owner.person = NativeUnlock.yes;
    await tester.tap(_unlock);
    await tester.pumpAndSettle();
    expect(find.text(_chat), findsOneWidget);
  });

  testWidgets('nothing is shown on the way back, not for one frame', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final app = _locked(person: NativeUnlock.yes);
    await app.pump(tester, hasDoor: true);
    expect(app.owner.cover, isNotNull);

    app.owner
      ..person = null
      ..away = const Duration(seconds: 2);
    final decision = Completer<void>();
    app.owner.delay = decision.future;
    tester.leave();
    final reveals = app.owner.reveals;
    tester.comeBack();
    // Nobody knows yet how long it was.
    await tester.pump();
    expect(find.text(_chat), findsNothing);
    expect(_unlock, findsNothing);
    expect(tester.reads(_chat), isFalse);
    expect(app.owner.reveals, reveals);

    decision.complete();
    await tester.pump();
    await tester.pump();
    expect(find.text(_chat), findsNothing);
    expect(_unlock, findsOneWidget);
    expect(tester.reads(_chat), isFalse);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    expect(app.owner.reveals, reveals + 1);
    expect(app.owner.asked, hasLength(2));
    semantics.dispose();
  });

  testWidgets('a short visit elsewhere changes nothing', (tester) async {
    final app = _locked(after: LockAfter.minute, person: NativeUnlock.yes);
    await app.pump(tester, hasDoor: true);
    final page = tester.element(find.text(_chat));
    app.owner.away = const Duration(seconds: 59);
    tester
      ..leave()
      ..comeBack();
    await tester.pumpAndSettle();
    expect(tester.element(find.text(_chat)), same(page));
    expect(app.owner.asked, hasLength(1));
    expect(app.owner.reveals, 1);
  });

  testWidgets('a question of the system above the app is no absence', (
    tester,
  ) async {
    final app = _locked(person: NativeUnlock.yes);
    await app.pump(tester, hasDoor: true);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(find.text(_chat), findsOneWidget);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(app.owner.asked, hasLength(1));
  });

  testWidgets('sheets and what was typed wait behind the door', (tester) async {
    final app = _locked(person: NativeUnlock.yes);
    await app.pump(tester, hasDoor: true);
    unawaited(
      showFcSheet<void>(
        app.navigator.state!.context,
        title: 'Plans',
        builder: (_) => const FcTextField(label: 'Secret', autofocus: true),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText), 'a surprise');
    expect(tester.testTextInput.isVisible, isTrue);

    app.owner
      ..person = NativeUnlock.cancelled
      ..away = const Duration(minutes: 1);
    tester
      ..leave()
      ..comeBack();
    await tester.pumpAndSettle();
    expect(find.text('Plans'), findsNothing);
    expect(find.text('a surprise'), findsNothing);
    expect(tester.testTextInput.isVisible, isFalse);
    // Keys go nowhere either.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    // Opened in the meantime, by an agent or a link.
    app.navigator.cover(const SettingsCover());
    await tester.pumpAndSettle();
    expect(find.text(englishWords.settingsPrivacy), findsNothing);
    expect(_anywhere('a surprise'), findsOneWidget);

    app.owner.person = NativeUnlock.yes;
    await tester.tap(_unlock);
    await tester.pumpAndSettle();
    expect(app.navigator.place.covers, [const SettingsCover()]);
    expect(_anywhere('a surprise'), findsOneWidget);
    app.navigator.uncover();
    await tester.pumpAndSettle();
    expect(find.text('a surprise'), findsOneWidget);
  });

  testWidgets('the sidebar beside a sheet waits there as well', (tester) async {
    final app = _locked(person: NativeUnlock.yes, isAndroid: false);
    await app.pump(tester, look: AppLooks.iPad, hasDoor: true);
    showFcSheet<void>(
      app.navigator.state!.context,
      title: 'Plans',
      builder: (_) => const SizedBox(),
    ).ignore();
    await tester.pumpAndSettle();
    final sidebar = find.text(englishWords.appRoutines);
    final sheet = tester.getRect(find.text('Plans'));
    expect(sidebar, findsOneWidget);

    app.owner
      ..person = NativeUnlock.cancelled
      ..away = const Duration(minutes: 1);
    tester
      ..leave()
      ..comeBack();
    await tester.pumpAndSettle();
    expect(find.text('Plans'), findsNothing);
    expect(sidebar, findsNothing);

    app.owner.person = NativeUnlock.yes;
    await tester.tap(_unlock);
    await tester.pumpAndSettle();
    expect(sidebar, findsOneWidget);
    expect(tester.getRect(find.text('Plans')), sheet);
  });

  testWidgets('back leaves the app, and no page behind the door', (
    tester,
  ) async {
    final calls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method.startsWith('SystemNavigator')) calls.add(call);
        return null;
      },
    );
    final app = _locked(person: NativeUnlock.yes);
    await app.pump(
      tester,
      at: const Place().covered(const SettingsCover()),
      hasDoor: true,
    );
    app.owner
      ..person = NativeUnlock.cancelled
      ..away = const Duration(minutes: 1);
    tester
      ..leave()
      ..comeBack();
    await tester.pumpAndSettle();
    // Gestures of Android are then for the system.
    expect(
      calls.last,
      isMethodCall('SystemNavigator.setFrameworkHandlesBack', arguments: false),
    );
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(calls.last.method, 'SystemNavigator.pop');
    expect(app.navigator.place.covers, [const SettingsCover()]);

    app.owner.person = NativeUnlock.yes;
    await tester.tap(_unlock);
    await tester.pumpAndSettle();
    expect(
      calls.last,
      isMethodCall('SystemNavigator.setFrameworkHandlesBack', arguments: true),
    );
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(app.navigator.place.covers, isEmpty);
  });

  testWidgets('alerts of iOS do not lie above the door', (tester) async {
    FcNativeDialogs.debugAvailable = true;
    addTearDown(() => FcNativeDialogs.debugAvailable = null);
    final calls = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('ai.flutterclaw/design/dialogs'),
      (call) async {
        calls.add(call.method);
        return null;
      },
    );
    final app = _locked(person: NativeUnlock.yes, isAndroid: false);
    await app.pump(tester, look: AppLooks.glass, hasDoor: true);
    app.owner
      ..person = NativeUnlock.cancelled
      ..away = const Duration(minutes: 1);
    tester
      ..leave()
      ..comeBack();
    await tester.pumpAndSettle();
    expect(calls, ['close']);
    final answer = showFcConfirm(
      app.navigator.state!.context,
      title: 'Delete it?',
      confirm: 'Delete',
    );
    await tester.pumpAndSettle();
    expect(calls, ['close']);
    expect(find.text('Delete it?'), findsNothing);
    app.owner.person = NativeUnlock.yes;
    await tester.tap(_unlock);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(await answer, isTrue);
  });

  testWidgets('news are not read aloud behind the door', (tester) async {
    final app = _locked(person: NativeUnlock.yes, isAndroid: false);
    await app.pump(tester, look: AppLooks.glass, hasDoor: true);
    // The window has set its own features. It clears them at the end.
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(supportsAnnounce: true);
    await tester.pump();
    BuildContext inside() => app.navigator.state!.context;
    expect(MediaQuery.supportsAnnounceOf(inside()), isTrue);
    app.owner
      ..person = NativeUnlock.cancelled
      ..away = const Duration(minutes: 1);
    tester
      ..leave()
      ..comeBack();
    await tester.pumpAndSettle();
    expect(MediaQuery.supportsAnnounceOf(inside()), isFalse);
  });

  testWidgets('without a screen lock it says what happened', (tester) async {
    final app = _locked()..owner.way = NativeLockKind.none;
    await app.pump(tester, hasDoor: true);
    expect(find.text(englishWords.bootLockGoneTitle), findsOneWidget);
    expect(find.text(_chat), findsNothing);
    await tester.tap(find.text(englishWords.bootLockSetUp));
    expect(app.lockSetUps, 1);
    await tester.tap(find.text(englishWords.bootLockWithout));
    await tester.pumpAndSettle();
    expect(find.text(_chat), findsOneWidget);
    expect(app.preferences.isLocked.value, isFalse);
    expect(app.owner.cover, isNull);
  });

  testWidgets('nothing moves in front of the door', (tester) async {
    final app = _locked(person: NativeUnlock.cancelled);
    await app.pump(tester, hasDoor: true);
    expect(app.lock.state.value.door, Door.closed);
    expect(tester.binding.hasScheduledFrame, isFalse);
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    await expectLater(tester, meetsGuideline(textContrastGuideline));
  });

  group('pictures', () {
    const largest = FcLook(
      DesignLanguage.glass,
      textScale: 3.1,
      padding: EdgeInsets.only(top: 59, bottom: 34),
    );
    for (final look in [...AppLooks.all, largest]) {
      for (final (name, person, way) in [
        ('door', NativeUnlock.cancelled, NativeLockKind.touch),
        ('refused', NativeUnlock.refused, NativeLockKind.touch),
        ('gone', NativeUnlock.yes, NativeLockKind.none),
      ]) {
        testWidgets('$name ${look.name}', (tester) async {
          final app = _locked(
            person: person,
            isAndroid: look.language == DesignLanguage.material,
          )..owner.way = way;
          await app.pump(tester, look: look, hasDoor: true, picture: true);
          expect(tester.takeException(), isNull);
          await tester.shoot('lock/$name ${look.name}');
        });
      }
    }
  });
}
