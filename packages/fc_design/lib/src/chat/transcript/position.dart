import 'dart:math' as math;
import 'dart:ui' show clampDouble;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import 'quiet_metrics.dart';
import 'reading_spot.dart';

/// What the position asks the list about while that is being laid out.
abstract interface class TranscriptLayout {
  /// The extent of everything above and below the point where offsets are zero.
  double get above;
  double get below;

  /// The messages that have a place, from top to bottom.
  Iterable<TranscriptItemBox> get items;

  /// Runs [read] so that it may look at sizes during layout.
  void measure(VoidCallback read);
}

/// The box of one message.
abstract interface class TranscriptItemBox implements RenderBox {
  String get id;
  double get extent;

  /// The distance of its top from the point where offsets are zero, or null
  /// when it is not laid out.
  double? get top;
}

/// A scroll position that thinks in content instead of numbers.
///
/// At the end it stays at the end in the same frame in which something grows.
/// Anywhere else it keeps what is being read where it is, whatever changes its
/// size above or below.
final class TranscriptPosition extends ScrollPositionWithSingleContext
    with QuietMetrics {
  TranscriptPosition({
    required super.physics,
    required super.context,
    required this.onSettled,
    ScrollPosition? oldPosition,
  }) : super(
         initialPixels: 0,
         keepScrollOffset: false,
         oldPosition: oldPosition,
       ) {
    if (oldPosition case final TranscriptPosition old) {
      _following = old._following;
      topInset = old.topInset;
      _layout = old._layout;
      _seen = old._seen;
      _start = old._start;
    }
  }

  /// Called after a layout and after scrolling, never twice per frame.
  final VoidCallback onSettled;

  /// Covered by bars at the top. What is being read begins below it.
  double topInset = 0;

  TranscriptLayout? _layout;
  var _following = true;
  List<({TranscriptItemBox item, double top})> _seen = const [];
  ({double? pixels})? _start = (pixels: null);
  var _sliding = false;
  var _glideIn = false;
  var _reported = false;

  // While a layout is running.
  var _pixels = 0.0;
  var _distance = 0.0;
  var _inRange = true;
  var _correcting = false;
  int _reference = 0;
  ReadingSpot? _spot;
  ({RenderBox box, double y, Duration? since})? _held;

  /// Where messages were that this layout has thrown away, and in them what
  /// decides about the position.
  final _left = Map<TranscriptItemBox, double>.identity();
  double? _spotLeft;
  double? _heldLeft;

  static const _tolerance = 0.001;
  static const _holdFor = Duration(seconds: 1);

  /// Whether the position moves along with the end.
  bool get following => _following;

  /// How far below the end is.
  double get distance =>
      hasContentDimensions ? math.max(0, maxScrollExtent - pixels) : 0;

  /// How far below the view the layout has to reach. Where the end is on its way in,
  /// its height decides about the position, and an estimate of it could change with
  /// the position in turn.
  double get ahead => _following ? math.max(0, _distance) : 0;

  /// The first message that is not covered, and how far its top is below the
  /// place where reading begins.
  ({String id, double offset})? get place {
    if (_following || !hasPixels) return null;
    final line = pixels + topInset;
    for (final (:item, :top) in _seen) {
      if (top + item.extent > line) return (id: item.id, offset: top - line);
    }
    return null;
  }

  /// Opens at the end, or at the offset [at], with the next layout.
  void open([double? at]) {
    _start = (pixels: at);
    _seen = const [];
    _held = null;
    _following = at == null;
  }

  /// Lets what is about to be added slide in from below.
  void slide() {
    if (_following && hasContentDimensions) _sliding = true;
  }

  /// Lets the end slide in from below after [open], as if everything in between
  /// had been scrolled through.
  void glideIn() => _sliding = _glideIn = true;

  /// Moves to the end and stays there.
  void toEnd({required bool animate}) {
    _held = null;
    _following = true;
    if (!animate || distance < 1) {
      jumpTo(maxScrollExtent);
    } else {
      _slideDown(distance);
    }
  }

  /// Keeps [box] where it is while the content around it changes its size, even
  /// at the end.
  void keepStill(RenderBox box) {
    final item = _itemAround(box);
    final top = item?.top;
    if (item == null || top == null) return;
    if (activity?.isScrolling ?? false) goIdle();
    _held = (box: box, y: top + _inside(box, item) - pixels, since: null);
    _following = false;
  }

  static TranscriptItemBox? _itemAround(RenderObject box) {
    RenderObject? parent = box;
    while (parent != null && parent is! TranscriptItemBox) {
      parent = parent.parent;
    }
    return parent as TranscriptItemBox?;
  }

  // Layout, in the order in which these are called.

  void startLayout(TranscriptLayout layout) {
    _layout = layout;
    _pixels = pixels;
    _spot = null;
    _left.clear();
    _spotLeft = _heldLeft = null;
    final held = _held;
    if (held != null) {
      final now = SchedulerBinding.instance.currentFrameTimeStamp;
      if (held.since == null) {
        _held = (box: held.box, y: held.y, since: now);
      } else if (now - held.since! > _holdFor) {
        _held = null;
      }
    }
    if (!hasContentDimensions) return;
    if (_held == null && _start == null && pixels >= maxScrollExtent - 1) {
      _following = true;
    }
    _inRange =
        pixels <= maxScrollExtent + _tolerance &&
        pixels >= minScrollExtent - _tolerance;
    _distance = activity!.isScrolling ? maxScrollExtent - pixels : 0;
    final line = pixels + topInset;
    _reference = _seen.indexWhere((seen) => seen.top + seen.item.extent > line);
  }

  /// Whether [item] is cut by the line where reading begins, so that what is
  /// inside of it decides about the position.
  bool isCut(TranscriptItemBox item) {
    if (_following || _held != null || _start != null || _spot != null) {
      return false;
    }
    if (_reference < 0 || _reference >= _seen.length) return false;
    final seen = _seen[_reference];
    return identical(seen.item, item) && seen.top < _pixels + topInset - 1;
  }

  /// Called just before the layout of [item] changes.
  void look(TranscriptItemBox item, {required bool sameWidth}) {
    final top = _seen[_reference].top;
    _spot = ReadingSpot.find(
      item,
      line: _pixels + topInset - top,
      end: _pixels + viewportDimension - top,
      sameWidth: sameWidth,
      y: top - _pixels,
    );
  }

  /// Called before [item] is thrown away, because its new size has moved it far
  /// from the screen.
  void leave(TranscriptItemBox item) {
    final top = item.top;
    if (top == null) return;
    _left[item] = top;
    if (_held case final held? when _itemAround(held.box) == item) {
      _heldLeft = top + _inside(held.box, item);
    }
    if (_spot case final spot? when spot.exists) {
      if (identical(_seen[_reference].item, item)) {
        _spotLeft = top + spot.offset;
      }
    }
  }

  static double _inside(RenderBox box, RenderBox item) =>
      MatrixUtils.transformPoint(box.getTransformTo(item), Offset.zero).dy;

  @override
  void correctBy(double correction) {
    super.correctBy(correction);
    // The list has found out that everything is elsewhere.
    if (_correcting) return;
    _left.updateAll((_, top) => top + correction);
    if (_spotLeft case final top?) _spotLeft = top + correction;
    if (_heldLeft case final top?) _heldLeft = top + correction;
  }

  @override
  bool applyViewportDimension(double viewportDimension) {
    final first = !hasViewportDimension;
    final result = super.applyViewportDimension(viewportDimension);
    // The end is about here. Saves a round of layout.
    if (first && _start != null) {
      correctPixels(_start!.pixels ?? -viewportDimension);
    }
    return result;
  }

  @override
  bool applyContentDimensions(double minScrollExtent, double maxScrollExtent) {
    final layout = _layout!;
    final min = -layout.above;
    // Content that does not fill the view stands at its top.
    final max = math.max(min, layout.below - viewportDimension);
    var wanted = pixels;
    layout.measure(() => wanted = _settle(min, max));
    if ((wanted - pixels).abs() > _tolerance) {
      _correcting = true;
      correctBy(wanted - pixels);
      _correcting = false;
      return false;
    }
    return super.applyContentDimensions(min, max);
  }

  double _settle(double min, double max) {
    if (_start case (pixels: final start?)) {
      return clampDouble(start, min, max);
    }
    if (_following) {
      if (_sliding) {
        // What is on the screen stays there, and the rest comes in from below.
        _distance = _glideIn
            ? viewportDimension * 0.8
            : clampDouble(max - pixels - _shift(), 0, viewportDimension * 0.8);
      }
      return math.max(min, max - _distance);
    }
    final wanted = pixels + _shift();
    return _inRange ? clampDouble(wanted, min, max) : wanted;
  }

  /// How far what is being read has moved on the screen.
  double _shift() {
    if (_held case (:final box, :final y, since: _)) {
      final item = box.attached ? _itemAround(box) : null;
      final top = item?.top;
      final now = top == null ? _heldLeft : top + _inside(box, item!);
      if (now != null) return now - pixels - y;
    }
    if (_reference < 0) return 0;
    var next = _reference;
    if (_spot case final spot?) {
      final top = spot.exists ? _seen[_reference].item.top : null;
      final now = top == null ? _spotLeft : top + spot.offset;
      if (now != null && spot.y + spot.remaining > topInset) {
        return now - pixels - spot.y;
      }
      // It has become so short that nothing of it can be seen where it was.
      next++;
    }
    for (final (:item, :top) in _seen.skip(next)) {
      final now = (item.attached ? item.top : null) ?? _left[item];
      if (now != null) return (now - pixels) - (top - _pixels);
    }
    return 0;
  }

  void endLayout() {
    _start = null;
    _spot = null;
    if (_held case final held? when !held.box.attached) _held = null;
    _seen = [
      for (final item in _layout!.items)
        if (item.top case final top?) (item: item, top: top),
    ];
    if (_sliding) {
      _sliding = _glideIn = false;
      final distance = _distance;
      if (distance > 1) {
        SchedulerBinding.instance.addPostFrameCallback((_) {
          if (_following && context.notificationContext != null) {
            _slideDown(distance);
          }
        }, debugLabel: 'TranscriptPosition.slide');
      }
    }
    _report();
  }

  void _report() {
    if (_reported) return;
    _reported = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _reported = false;
      if (context.notificationContext != null) onSettled();
    }, debugLabel: 'TranscriptPosition.report');
  }

  // The size is handled above; the physics must not have another opinion.
  @override
  bool correctForNewDimensions(
    ScrollMetrics oldPosition,
    ScrollMetrics newPosition,
  ) => true;

  // Scrolling.

  void _slideDown(double from) => beginActivity(_SlideToEnd(this, from: from));

  @override
  double setPixels(double newPixels) {
    final before = pixels;
    final overscroll = super.setPixels(newPixels);
    _track(before);
    return overscroll;
  }

  @override
  void forcePixels(double value) {
    final before = pixels;
    super.forcePixels(value);
    _track(before);
  }

  void _track(double before) {
    if (activity is _SlideToEnd || !hasContentDimensions) return;
    _held = null;
    final distance = maxScrollExtent - pixels;
    if (pixels < before && distance > 1) {
      _following = false;
    } else if (pixels > before && distance < 24) {
      _following = true;
    }
  }
}

/// Moves to the end, wherever that is by now.
final class _SlideToEnd extends DrivenScrollActivity {
  _SlideToEnd(TranscriptPosition super.position, {required super.from})
    : super(
        to: 0,
        duration: const Duration(milliseconds: 350),
        curve: Curves.easeOutCubic,
        vsync: position.context.vsync,
      );

  @override
  bool applyMoveTo(double value) {
    // The list gets another position when the window changes on the way.
    final position = delegate as TranscriptPosition;
    position.setPixels(position.maxScrollExtent - value);
    return true;
  }

  // The first touch may stop it.
  @override
  bool get shouldIgnorePointer => false;

  @override
  double get velocity => -super.velocity;
}
