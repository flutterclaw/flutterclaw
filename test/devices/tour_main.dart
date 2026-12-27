/// The real app with a life that is made up, for pictures of real screens:
///
///     flutter run -t test/devices/tour_main.dart
///
/// Nothing in it is connected to anything. `tour.journey` walks through it.
library;

import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutterclaw/app/app.dart';

import 'tour_world.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final (app, place) = tourWorld(
    isNew: _start() == 'welcome',
    isAndroid: Platform.isAndroid,
  );
  runApp(
    FlutterClawApp(services: app.services, navigator: createNavigator(place)),
  );
}

/// What the journey wants to see first. A computer can set a variable of an app
/// on a simulator, and a property of the system on Android.
String _start() => Platform.isAndroid
    ? '${Process.runSync('getprop', ['debug.flutterclaw.tour']).stdout}'.trim()
    : Platform.environment['FLUTTERCLAW_TOUR'] ?? '';
