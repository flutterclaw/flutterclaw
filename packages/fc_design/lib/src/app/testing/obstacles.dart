import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../controls/lists/row_arrow.dart';
import 'glass_bars_stand_in.dart';

/// The texts that are painted below [object]. Those of a button that says its name
/// itself are not in the tree of a screen reader, but they are seen.
Iterable<RenderParagraph> shownTexts(RenderObject object) sync* {
  if (object is RenderParagraph &&
      object.hasSize &&
      Visibility.of(_placeOf(object))) {
    yield object;
  }
  final below = <RenderObject>[];
  switch (object) {
    case RenderExcludeSemantics() || RenderSemanticsAnnotations():
      object.visitChildren(below.add);
    default:
      // Leaves out what is kept and not painted.
      object.visitChildrenForSemantics(below.add);
  }
  for (final child in below) {
    yield* shownTexts(child);
  }
}

Element _placeOf(RenderObject object) =>
    (object.debugCreator! as DebugCreator).element;

/// What gets in the way of people who see, hear or move differently, found in what
/// is on the screen right now. Each is a sentence for the person who repairs it.
extension FcObstacles on WidgetTester {
  /// Targets that are too small for a finger, stops of a screen reader that have no
  /// name, buttons that do nothing for it, what it says twice, words torn apart at
  /// the end of a line, and texts that end with an ellipsis.
  ///
  /// [target] is the least height and width: 48 on Android, 44 on iOS.
  List<String> findObstacles({required double target}) => [
    ..._targets(target),
    ..._echoes(),
    for (final text in shownTexts(_root)) ...[
      if (_tornWord(text) case final word?) 'Torn word: $word',
      if (text.didExceedMaxLines) 'Cut: ${_said(text)}',
    ],
  ];

  RenderObject get _root => renderObject(find.byKey(const ValueKey(#fcStage)));

  Iterable<String> _targets(double least) sync* {
    final screen = Offset.zero & view.physicalSize;
    final stops = semantics.simulatedAccessibilityTraversal().toSet();
    for (final node in _nodes()) {
      if (node.isMergedIntoParent || node.isInvisible) continue;
      final data = node.getSemanticsData();
      final flags = data.flagsCollection;
      if (flags.isHidden) continue;
      final name = [
        data.label,
        data.tooltip,
        data.value,
        data.hint,
      ].firstWhere((text) => text.isNotEmpty, orElse: () => '');
      if (name.isEmpty && stops.contains(node)) {
        yield 'No name: ${node.toStringShallow()}';
      }
      // What only takes a long press is a text that can be selected.
      if (!data.hasAction(ui.SemanticsAction.tap)) {
        if (flags.isButton && flags.isEnabled != ui.Tristate.isFalse) {
          yield 'Does nothing: “${name.split('\n').first}”';
        }
        continue;
      }
      final place = _areaOf(node, screen);
      // A link in a text is as high as its line.
      if (place == null || flags.isLink) continue;
      final size = place.size / view.devicePixelRatio;
      if (size.width < least - 0.01 || size.height < least - 0.01) {
        yield 'Small target: “${name.split('\n').first}” '
            '${size.width.toStringAsFixed(1)} x ${size.height.toStringAsFixed(1)}';
      }
    }
  }

  /// What a screen reader says twice, in one stop or in one and the next. Two
  /// controls of the same name are two things to do.
  Iterable<String> _echoes() sync* {
    var before = '';
    var wasControl = false;
    for (final stop in semantics.simulatedAccessibilityTraversal()) {
      final data = stop.getSemanticsData();
      final parts = [
        ...data.label.split('\n'),
        data.value,
      ].where((part) => part.isNotEmpty).toList();
      for (final (index, part) in parts.indexed) {
        if (parts.indexOf(part) < index) yield 'Said twice: “$part”';
      }
      final whole = parts.join('\n');
      final isControl = data.hasAction(ui.SemanticsAction.tap);
      if (whole.isNotEmpty && whole == before && !(isControl && wasControl)) {
        yield 'Said twice: “$whole”';
      }
      before = whole;
      wasControl = isControl;
    }
  }

  Iterable<SemanticsNode> _nodes() sync* {
    final next = [
      for (final view in binding.renderViews)
        ?view.owner!.semanticsOwner?.rootSemanticsNode,
    ];
    while (next.isNotEmpty) {
      final node = next.removeLast();
      yield node;
      node.visitChildren((child) {
        next.add(child);
        return true;
      });
    }
  }

  /// Null when an edge may cut it: then it is larger than it looks.
  static Rect? _areaOf(SemanticsNode node, Rect screen) {
    bool isInside(Rect inner, Rect outer) =>
        inner.left > outer.left + 0.01 &&
        inner.top > outer.top + 0.01 &&
        inner.right < outer.right - 0.01 &&
        inner.bottom < outer.bottom - 0.01;
    var rect = node.rect;
    for (SemanticsNode? at = node; at != null; at = at.parent) {
      if (at.transform case final transform?) {
        rect = MatrixUtils.transformRect(transform, rect);
      }
      if (at.flagsCollection.hasImplicitScrolling && !isInside(rect, at.rect)) {
        return null;
      }
    }
    return isInside(rect, screen) ? rect : null;
  }

  static String _said(RenderParagraph text) =>
      text.text.toPlainText().replaceAll('\n', ' ');

  /// Both sides of a line that ends inside of a word. A word that is longer than any
  /// line of this screen can be has to end somewhere.
  String? _tornWord(RenderParagraph paragraph) {
    final longest = view.physicalSize.width / view.devicePixelRatio - _margins;
    final text = paragraph.text.toPlainText(includeSemanticsLabels: false);
    final whole = TextSelection(baseOffset: 0, extentOffset: text.length);
    final boxes = paragraph.getBoxesForSelection(whole);
    if (boxes.isEmpty) return null;
    final width = paragraph.size.width;
    var last = double.negativeInfinity;
    for (final box in boxes) {
      final middle = (box.top + box.bottom) / 2;
      if (middle <= last + 4) continue;
      last = middle;
      final end = [
        paragraph.getPositionForOffset(Offset(-1, middle)).offset,
        paragraph.getPositionForOffset(Offset(width + 1, middle)).offset,
      ].reduce(math.max);
      if (end <= 0 || end >= text.length) continue;
      // The line that ends with an ellipsis is cut, not torn.
      if (paragraph.didExceedMaxLines &&
          middle + (box.bottom - box.top) > paragraph.size.height) {
        break;
      }
      if (_isInWord(text, end) && _wordAt(paragraph, text, end) <= longest) {
        final line = text.substring(math.max(0, end - 12), end);
        final next = text.substring(end, math.min(text.length, end + 12));
        return '$line|$next in “${text.replaceAll('\n', ' ')}”';
      }
    }
    return null;
  }

  /// Of a card and of the page around it.
  static const double _margins = 64;

  static double _wordAt(RenderParagraph paragraph, String text, int at) {
    var start = at - 1;
    while (start > 0 && _isInWord(text, start)) {
      start--;
    }
    var end = at + 1;
    while (end < text.length && _isInWord(text, end)) {
      end++;
    }
    return paragraph
        .getBoxesForSelection(
          TextSelection(baseOffset: start, extentOffset: end),
        )
        .fold(0, (sum, box) => sum + box.right - box.left);
  }

  static final _letters = RegExp(
    r'^[\p{Script=Latin}\p{Script=Cyrillic}\p{Script=Greek}\p{Script=Hangul}'
    r'\p{Script=Arabic}\p{Script=Devanagari}\p{Nd}]$',
    unicode: true,
  );

  static bool _isInWord(String text, int at) =>
      _letters.hasMatch(text[at - 1]) && _letters.hasMatch(text[at]);

  /// Symbols are characters of their fonts that no language uses.
  static final _symbol = RegExp(r'^\p{Co}+$', unicode: true);

  static final _emoji = RegExp(
    r'^[\p{Extended_Pictographic}\p{Emoji_Modifier}\u200D\uFE0F]+$',
    unicode: true,
  );

  /// So that thin letters have pixels that are not mixed with what is behind.
  static const double _fine = 4;

  /// Texts that stand out less from what is behind them than [normal], measured in
  /// the pixels of the screen. Large text and symbols need [large]. An emoji has
  /// colors of its own, the arrow of a row says nothing that its words do not, and
  /// the bars of iOS 26 are drawn by the system. What takes no touches, like a hint
  /// that lets them through, is not seen. What fades out at the edge of a list is
  /// measured again in the middle of it.
  Future<List<String>> findFaintText({
    double normal = 4.5,
    double large = 3,
  }) async {
    final found = <String>[];
    final faint = await _faintTexts(normal, large);
    for (final text in faint.keys) {
      if (!text.attached) continue;
      final place = _placeOf(text);
      if (place.findAncestorWidgetOfExactType<FcRowArrow>() != null ||
          GlassBarsStandIn.isBar(place)) {
        continue;
      }
      if (Scrollable.maybeOf(place) != null) {
        await Scrollable.ensureVisible(place, alignment: 0.5);
        await pumpAndSettle();
        if (!text.attached) continue;
      }
      if ((await _faintTexts(normal, large, only: text))[text]
          case final contrast?) {
        found.add('Faint: ${contrast.toStringAsFixed(2)} for “${_said(text)}”');
      }
    }
    return found;
  }

  Future<Map<RenderParagraph, double>> _faintTexts(
    double normal,
    double large, {
    RenderParagraph? only,
  }) async {
    final stage = _root as RenderRepaintBoundary;
    late ByteData pixels;
    late int width;
    late int height;
    await runAsync(() async {
      final image = await stage.toImage(pixelRatio: _fine);
      pixels = (await image.toByteData())!;
      width = image.width;
      height = image.height;
      image.dispose();
    });
    final found = <RenderParagraph, double>{};
    for (final text in only == null ? shownTexts(stage) : [only]) {
      final said = _said(text).trim();
      if (said.isEmpty || _emoji.hasMatch(said)) continue;
      final rect = MatrixUtils.transformRect(
        text.getTransformTo(stage),
        Offset.zero & text.size,
      );
      // What lies partly below a bar is read after scrolling.
      final whole = rect.deflate(math.min(1, rect.shortestSide / 4));
      if (![
        whole.center,
        whole.centerLeft,
        whole.centerRight,
        whole.topCenter,
        whole.bottomCenter,
      ].every((point) => _isOnTop(text, point))) {
        continue;
      }
      final counts = <int, int>{};
      final left = math.max(0, (rect.left * _fine).floor());
      final right = math.min(width, (rect.right * _fine).ceil());
      final top = math.max(0, (rect.top * _fine).floor());
      final bottom = math.min(height, (rect.bottom * _fine).ceil());
      for (var y = top; y < bottom; y++) {
        for (var x = left; x < right; x++) {
          final color = pixels.getUint32((y * width + x) * 4);
          counts[color] = (counts[color] ?? 0) + 1;
        }
      }
      if (counts.isEmpty) continue;
      final behind = counts.entries
          .reduce((a, b) => a.value >= b.value ? a : b)
          .key;
      var best = 1.0;
      for (final MapEntry(key: color, value: count) in counts.entries) {
        if (count >= 6) best = math.max(best, _contrast(color, behind));
      }
      final style = text.text.style;
      final size = text.textScaler.scale(style?.fontSize ?? 14);
      final isBold = (style?.fontWeight?.value ?? 400) >= 700;
      final isLarge = size >= 24 || (isBold && size >= 18.6);
      final least = isLarge || _symbol.hasMatch(said) ? large : normal;
      if (best < least - 0.05) found[text] = best;
    }
    return found;
  }

  bool _isOnTop(RenderParagraph text, Offset middle) =>
      hitTestOnBinding(middle).path.any((entry) => entry.target == text);

  static double _contrast(int a, int b) {
    double light(int rgba) => Color(0xFF000000 | rgba >> 8).computeLuminance();
    final (one, other) = (light(a), light(b));
    return (math.max(one, other) + 0.05) / (math.min(one, other) + 0.05);
  }
}
