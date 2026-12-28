/// The real app with a life that is made up, for pictures of real screens:
///
///     flutter run -t test/devices/tour_main.dart
///
/// Nothing in it is connected to anything. `tour.journey` walks through it.
library;

import 'dart:io';

import 'package:clock/clock.dart';
import 'package:flutter/widgets.dart';
import 'package:flutterclaw/app/app.dart';

import 'tour_world.dart';

void main() {
  final (app, place) = tourWorld(
    isNew: _start() == 'welcome',
    isAndroid: Platform.isAndroid,
  );
  final start = DateTime.now();
  DateTime now() => app.now.add(DateTime.now().difference(start));
  // On the day of the sample life, or its work would have gone on for months.
  withClock(Clock(now), () {
    WidgetsFlutterBinding.ensureInitialized();
    runApp(
      FlutterClawApp(services: app.services, navigator: createNavigator(place)),
    );
  });
}

/// What the journey wants to see first. It sets a property of the system on
/// Android. A simulator shares the files of its computer.
String _start() {
  if (Platform.isAndroid) {
    final property = Process.runSync('getprop', ['debug.flutterclaw.tour']);
    return '${property.stdout}'.trim();
  }
  final file = File('/tmp/flutterclaw-tour');
  return file.existsSync() ? file.readAsStringSync() : '';
}
