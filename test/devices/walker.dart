import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

const _frame = Duration(milliseconds: 50);

/// Uses a page in a test the way the drivers do it on a phone: by the names of
/// what a screen reader finds.
final class Walker {
  const Walker(
    this.tester, {
    required this.size,
    required this.isIos,
    this.patience = Duration.zero,
    this.pause = const Duration(seconds: 1),
  });

  final WidgetTester tester;

  /// Of the window.
  final Size size;
  final bool isIos;

  /// How long something may take to come. A world that is made up has everything
  /// at once.
  final Duration patience;

  /// Long enough for a page to arrive. Orbs never come to rest.
  final Duration pause;

  /// Waits until something is called [name].
  Future<SemanticsNode> see(String name, {Duration? patience}) async {
    final watch = Stopwatch()..start();
    while (true) {
      if (look(name) case final node?) return node;
      if (watch.elapsed >= (patience ?? this.patience)) {
        fail('“$name” is not there. There are: ${_all().map(said).toList()}');
      }
      await tester.pump(_frame);
    }
  }

  Future<void> tap(String name) async => tester.tapAt(await _reach(name));

  /// Writes into the field that has the focus, or is about to get it.
  Future<void> write(String text) async {
    final watch = Stopwatch()..start();
    while (!tester.testTextInput.hasAnyClients && watch.elapsed < patience) {
      await tester.pump(_frame);
    }
    tester.testTextInput.enterText(text);
  }

  Future<void> goBack() async {
    if (!isIos) return tester.binding.handlePopRoute().then((_) {});
    await tester.tapAt(middleOf(await see('Back')));
  }

  /// Moves the finger by a third of the window, beginning at what is called
  /// [name] or in the middle.
  Future<void> drag(String direction, [String? name]) async {
    final start = name == null
        ? size.center(Offset.zero)
        : middleOf(await see(name));
    final way = size.height / 3;
    await tester.dragFrom(start, Offset(0, direction == 'up' ? -way : way));
  }

  Future<void> rest() async {
    for (var gone = Duration.zero; gone < pause; gone += _frame) {
      await tester.pump(_frame);
    }
  }

  /// Where to touch [name], which is moved into view first. What a long list has
  /// not built yet is further down.
  Future<Offset> _reach(String name) async {
    final watch = Stopwatch()..start();
    for (var tries = 0; ;) {
      final node = look(name, toTap: true);
      final middle = node == null ? null : middleOf(node);
      if (middle != null && _isOnTop(node!, middle)) return middle;
      if (tries == 0 && watch.elapsed < patience ~/ 10) {
        await tester.pump(_frame);
        continue;
      }
      if (tries == 8) return middleOf(await see(name));
      tries++;
      await drag('up');
      await rest();
    }
  }

  bool _isOnTop(SemanticsNode node, Offset middle) => tester
      .hitTestOnBinding(middle)
      .path
      .any(
        (entry) => switch (entry.target) {
          final RenderObject object => object.debugSemantics == node,
          _ => false,
        },
      );

  /// What a screen reader calls [name]: exactly, or at the beginning, or
  /// somewhere.
  SemanticsNode? look(String name, {bool toTap = false}) {
    final all = _all();
    for (final fits in <bool Function(String)>[
      (said) => said == name,
      (said) => said.startsWith(name),
      (said) => said.contains(name),
    ]) {
      final found = all.where((node) => said(node).any(fits)).toList();
      final best = toTap ? found.where(_canTap).lastOrNull : null;
      if (best ?? found.lastOrNull case final node?) return node;
    }
    return null;
  }

  List<SemanticsNode> _all() => find.semantics
      .byPredicate((node) => said(node).isNotEmpty)
      .evaluate()
      .where((node) => !node.isInvisible)
      .toList();

  bool _canTap(SemanticsNode node) {
    final data = node.getSemanticsData();
    return data.hasAction(SemanticsAction.tap) ||
        data.flagsCollection.isTextField;
  }

  List<String> said(SemanticsNode node) {
    final data = node.getSemanticsData();
    return [
      for (final text in [
        data.label,
        data.value,
        data.tooltip,
        // A test on iOS does not see it, and VoiceOver may be told not to say it.
        if (!isIos) data.hint,
      ])
        if (text.isNotEmpty) text,
    ];
  }

  Offset middleOf(SemanticsNode node) {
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
