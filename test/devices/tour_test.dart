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
        await tester.tapAt(await _reach(step.argument));
      case 'see':
        _find(step.argument);
      case 'write':
        tester.testTextInput.enterText(step.argument);
      case 'back':
        await _goBack();
      case 'drag':
        final [direction, ...from] = step.argument.split(' ');
        await _drag(
          direction == 'up' ? -1 : 1,
          from.isEmpty ? null : _middleOf(_find(from.join(' '))),
        );
      case 'shot' || 'turn':
        break;
      default:
        fail('Unknown step');
    }
    await _rest();
  }

  Future<void> _goBack() => traits.contains('ios')
      ? tester.tapAt(_middleOf(_find('Back', toTap: true)))
      : tester.binding.handlePopRoute();

  Future<void> _drag(int direction, [Offset? from]) => tester.dragFrom(
    from ?? look.size.center(Offset.zero),
    Offset(0, direction * look.size.height / 3),
  );

  /// Where to touch [name], which is moved into view first.
  Future<Offset> _reach(String name) async {
    for (var tries = 0; ; tries++) {
      final node = _find(name, toTap: true);
      final middle = _middleOf(node);
      final isOnTop = tester
          .hitTestOnBinding(middle)
          .path
          .any(
            (entry) => switch (entry.target) {
              final RenderObject object => object.debugSemantics == node,
              _ => false,
            },
          );
      if (isOnTop || tries == 6) return middle;
      await _drag(-1);
      await _rest();
    }
  }

  /// Long enough for a page to arrive. Orbs never come to rest.
  Future<void> _rest() async {
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  /// What a screen reader calls [name]: exactly, or at the beginning, or
  /// somewhere.
  SemanticsNode _find(String name, {bool toTap = false}) {
    final all = find.semantics
        .byPredicate((node) => _said(node).isNotEmpty)
        .evaluate()
        .where((node) => !node.isInvisible)
        .toList();
    bool canTap(SemanticsNode node) {
      final data = node.getSemanticsData();
      return data.hasAction(SemanticsAction.tap) ||
          data.flagsCollection.isTextField;
    }

    for (final fits in <bool Function(String)>[
      (said) => said == name,
      (said) => said.startsWith(name),
      (said) => said.contains(name),
    ]) {
      final found = all.where((node) => _said(node).any(fits)).toList();
      final best = toTap ? found.where(canTap).lastOrNull : null;
      if (best ?? found.lastOrNull case final node?) return node;
    }
    fail('“$name” is not there. There are: ${all.map(_said).toList()}');
  }

  List<String> _said(SemanticsNode node) {
    final data = node.getSemanticsData();
    return [
      for (final text in [
        data.label,
        data.value,
        data.tooltip,
        // A test on iOS does not see it, and VoiceOver may be told not to say it.
        if (!traits.contains('ios')) data.hint,
      ])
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
