import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/services/outside.dart' show ScannerObstacle;
import 'package:flutterclaw/device/outside/code_scanner.dart';

final class _Camera implements ScanCamera {
  final StreamController<List<String>> found = StreamController.broadcast(
    sync: true,
  );
  final List<String> calls = [];
  ScannerObstacle? obstacle;
  Completer<void>? starting;

  @override
  Stream<List<String>> get codes => found.stream;

  @override
  Future<ScannerObstacle?> start() async {
    calls.add('start');
    await starting?.future;
    return obstacle;
  }

  @override
  Future<void> stop() async => calls.add('stop');

  @override
  Future<void> close() async => calls.add('close');

  @override
  Widget view() => const SizedBox();
}

void main() {
  late _Camera camera;
  late List<String> codes;
  late List<ScannerObstacle> obstacles;

  setUp(() {
    camera = _Camera();
    codes = [];
    obstacles = [];
  });

  Future<void> pump(WidgetTester tester) => tester.pumpWidget(
    CodeScanner(
      onCode: codes.add,
      onObstacle: obstacles.add,
      createCamera: () => camera,
    ),
  );

  void leave(WidgetTester tester) => [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
  ].forEach(tester.binding.handleAppLifecycleStateChanged);

  void comeBack(WidgetTester tester) => [
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ].forEach(tester.binding.handleAppLifecycleStateChanged);

  testWidgets('says each code once', (tester) async {
    await pump(tester);
    camera.found
      ..add(['a', ''])
      ..add(['a', 'b'])
      ..add(['a']);
    expect(codes, ['a', 'b']);
    await tester.pumpWidget(const SizedBox());
    camera.found.add(['c']);
    expect(codes, ['a', 'b']);
    expect(camera.calls, ['start', 'close']);
  });

  testWidgets('is off while the app is away', (tester) async {
    await pump(tester);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(camera.calls, ['start']);
    leave(tester);
    await tester.pump();
    comeBack(tester);
    await tester.pump();
    expect(camera.calls, ['start', 'stop', 'start']);
  });

  testWidgets('tries again after the settings', (tester) async {
    camera.obstacle = ScannerObstacle.notAllowed;
    await pump(tester);
    await tester.pump();
    expect(obstacles, [ScannerObstacle.notAllowed]);
    camera.obstacle = null;
    leave(tester);
    comeBack(tester);
    await tester.pump();
    expect(obstacles, hasLength(1));
    expect(camera.calls.last, 'start');
  });

  testWidgets('goes away while the system still asks', (tester) async {
    camera
      ..starting = Completer()
      ..obstacle = ScannerObstacle.notAllowed;
    await pump(tester);
    await tester.pumpWidget(const SizedBox());
    expect(camera.calls, ['start']);
    camera.starting!.complete();
    await tester.pump();
    expect(camera.calls, ['start', 'close']);
    expect(obstacles, isEmpty);
  });
}
