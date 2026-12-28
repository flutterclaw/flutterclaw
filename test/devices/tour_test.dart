/// Walks through `tour.journey` without a phone, so that a word that changes is
/// noticed here and not on the machines that have simulators.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../support/app_harness.dart';
import 'journey.dart';
import 'tour_world.dart';
import 'walker.dart';

void main() {
  final text = File('test/devices/tour.journey').readAsStringSync();
  for (final (traits, look) in const [
    ({'ios', 'phone'}, AppLooks.cupertino),
    ({'android', 'phone'}, AppLooks.material),
    ({'android', 'tablet'}, AppLooks.tablet),
  ]) {
    group(traits.join(' '), () {
      for (final chapter in readJourney(text, traits: traits)) {
        testWidgets(chapter.name, (tester) async {
          final semantics = tester.ensureSemantics();
          for (final step in chapter.steps) {
            try {
              await _take(step, tester, look, isIos: traits.contains('ios'));
            } on TestFailure catch (failure) {
              fail('$step\n${failure.message}');
            }
          }
          semantics.dispose();
        });
      }
    });
  }
}

Future<void> _take(
  JourneyStep step,
  WidgetTester tester,
  FcLook look, {
  required bool isIos,
}) async {
  final walker = Walker(tester, size: look.size, isIos: isIos);
  switch (step.verb) {
    case 'open':
      final (app, place) = tourWorld(
        isNew: step.argument == 'welcome',
        isAndroid: !isIos,
      );
      await app.pump(tester, at: place, look: look, settle: false);
    case 'tap':
      await walker.tap(step.argument);
    case 'see':
      await walker.see(step.argument);
    case 'write':
      await walker.write(step.argument);
    case 'back':
      await walker.goBack();
    case 'drag':
      final [direction, ...from] = step.argument.split(' ');
      await walker.drag(direction, from.isEmpty ? null : from.join(' '));
    case 'shot' || 'turn':
      break;
    default:
      fail('Unknown step');
  }
  await walker.rest();
}
