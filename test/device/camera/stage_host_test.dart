import 'package:fc_design/fc_design.dart';
import 'package:fc_design/testing.dart';
import 'package:fc_phone/fc_phone.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/device/camera/capture_show.dart';
import 'package:flutterclaw/device/camera/stage_host.dart';
import 'package:flutterclaw/words/words.dart';

void main() {
  late StageController controller;
  var stops = 0;

  setUp(() {
    controller = StageController();
    stops = 0;
  });

  Future<void> pump(WidgetTester tester) => tester.pumpWidget(
    FcApp(
      routerConfig: singlePageRouter(const SizedBox()),
      title: 'test',
      localizationsDelegates: Words.localizationsDelegates,
      supportedLocales: Words.supportedLocales,
      builder: (context, child) =>
          CameraStageHost(controller: controller, child: child!),
    ),
  );

  CaptureShow show() => CaptureShow(
    kind: CaptureKind.videoWithSound,
    askedBy: 'Claw',
    onStop: () => stops++,
  );

  testWidgets('it says who films, and Stop, back and leaving end it', (
    tester,
  ) async {
    expect(() => controller.open(show()), throwsA(isA<PhoneUnavailable>()));
    await pump(tester);
    final shown = show();
    controller.open(shown);
    shown.show(CapturePhase.countdown, seconds: 3);
    await tester.pump();
    expect(find.text('Claw is filming and recording sound'), findsOne);
    expect(find.text('Starting in 3 s'), findsOne);
    await tester.tap(find.text('Stop'));
    expect(stops, 1);
    await tester.binding.handlePopRoute();
    expect(stops, 2);
    Future<void> swipe(String method, [Object? arguments]) =>
        tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          'flutter/backgesture',
          const StandardMethodCodec().encodeMethodCall(
            MethodCall(method, arguments),
          ),
          (_) {},
        );
    await swipe('startBackGesture', {
      'touchOffset': [1.0, 100.0],
      'progress': 0.0,
      'swipeEdge': 0,
    });
    await swipe('commitBackGesture');
    expect(stops, 3);
    tester.binding
      ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
      ..handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    expect(stops, 4);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    controller.close(shown);
    await tester.pump();
    expect(find.text('Stop'), findsNothing);
  });
}
