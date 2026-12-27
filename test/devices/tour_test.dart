/// Walks through `tour.journey` without a phone, so that a word that changes is
/// noticed here and not on the machines that have simulators.
library;

import 'dart:io';

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_harness.dart';
import 'journey.dart';
import 'tour_world.dart';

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
              await _Walker(tester, traits, look).take(step);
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

final class _Walker {
  const _Walker(this.tester, this.traits, this.look);

  final WidgetTester tester;
  final Set<String> traits;
  final FcLook look;

  Future<void> take(JourneyStep step) async {
    switch (step.verb) {
      case 'open':
        final isAndroid = traits.contains('android');
        final (app, place) = tourWorld(
          isNew: step.argument == 'welcome',
          isAndroid: isAndroid,
        );
        await app.pump(tester, at: place, look: look, settle: false);
      case 'tap':
        await tester.tapAt(_find(step.argument, toTap: true));
      case 'see':
        _find(step.argument);
      case 'write':
        tester.testTextInput.enterText(step.argument);
      case 'back':
        await _goBack();
      case 'burst':
        await _goBack();
      case 'drag':
        final height = look.size.height / 3;
        await tester.dragFrom(
          look.size.center(Offset.zero),
          Offset(0, step.argument == 'up' ? -height : height),
        );
      case 'shot' || 'turn':
        break;
      default:
        fail('Unknown step');
    }
    await _rest();
  }

  Future<void> _goBack() => traits.contains('ios')
      ? tester.tapAt(_find('Back', toTap: true))
      : tester.binding.handlePopRoute();

  /// Long enough for a page to arrive. Orbs never come to rest.
  Future<void> _rest() async {
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  /// The middle of what a screen reader calls [name]: exactly, or at the
  /// beginning, or somewhere.
  Offset _find(String name, {bool toTap = false}) {
    final all = find.semantics
        .byPredicate((node) => _said(node).isNotEmpty)
        .evaluate()
        .where((node) => !node.isInvisible)
        .toList();
    bool canTap(SemanticsNode node) =>
        node.getSemanticsData().hasAction(SemanticsAction.tap);
    for (final fits in <bool Function(String)>[
      (said) => said == name,
      (said) => said.startsWith(name),
      (said) => said.contains(name),
    ]) {
      final found = all.where((node) => _said(node).any(fits)).toList();
      final best = toTap ? found.where(canTap).lastOrNull : null;
      if (best ?? found.lastOrNull case final node?) return _middleOf(node);
    }
    fail('“$name” is not there. There are: ${all.map(_said).toList()}');
  }

  static List<String> _said(SemanticsNode node) {
    final data = node.getSemanticsData();
    return [
      for (final text in [data.label, data.value, data.hint])
        if (text.isNotEmpty) text,
    ];
  }

  Offset _middleOf(SemanticsNode node) {
    var point = node.rect.center;
    for (SemanticsNode? at = node; at != null; at = at.parent) {
      final transform = at.transform;
      if (transform != null) {
        point = MatrixUtils.transformPoint(transform, point);
      }
    }
    return point / tester.view.devicePixelRatio;
  }
}
