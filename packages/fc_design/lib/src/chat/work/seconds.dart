import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// Builds with the time that has passed since a moment, or that is left until one,
/// at every full second.
///
/// Waits with a single timer from one second to the next, and only while the text
/// is really painted: a hidden tab, a message scrolled away and an app in the
/// background cost nothing.
class SecondsBuilder extends StatefulWidget {
  /// Counts up from [moment].
  const SecondsBuilder.since(this.moment, {required this.builder, super.key})
    : down = false,
      from = null,
      onEnd = null;

  /// Counts down to [moment]. Before the last [from] it is built once, with the
  /// whole time that is left.
  const SecondsBuilder.until(
    this.moment, {
    required this.builder,
    this.from,
    this.onEnd,
    super.key,
  }) : down = true;

  final DateTime moment;
  final bool down;
  final Duration? from;

  /// Called when nothing is left. Never during a build.
  final VoidCallback? onEnd;

  /// The time is never negative, and full seconds except at the very start.
  final Widget Function(BuildContext context, Duration time) builder;

  @override
  State<SecondsBuilder> createState() => _SecondsBuilderState();
}

class _SecondsBuilderState extends State<SecondsBuilder>
    with WidgetsBindingObserver {
  static const _second = Duration(seconds: 1);

  Timer? _timer;
  var _painted = true;
  var _ended = false;
  var _count = 0;

  Duration get _time {
    final now = clock.now();
    final time = widget.down
        ? widget.moment.difference(now)
        : now.difference(widget.moment);
    return time.isNegative ? Duration.zero : time;
  }

  bool get _visible =>
      TickerMode.valuesOf(context).enabled &&
      switch (WidgetsBinding.instance.lifecycleState) {
        null || AppLifecycleState.resumed || AppLifecycleState.inactive => true,
        _ => false,
      };

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _painted = true;
    _schedule();
  }

  @override
  void didUpdateWidget(SecondsBuilder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.moment != widget.moment || oldWidget.down != widget.down) {
      _ended = false;
      _schedule();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final waiting = _timer != null;
    _schedule();
    if (!waiting && _timer != null) setState(() => _count++);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.dispose();
  }

  void _schedule() {
    _timer?.cancel();
    _timer = null;
    if (!_visible || _ended) return;
    final time = _time;
    final Duration wait;
    if (!widget.down) {
      wait = _second - _rest(time);
    } else if (time == Duration.zero) {
      _ended = true;
      if (widget.onEnd case final onEnd?) scheduleMicrotask(onEnd);
      return;
    } else if (widget.from case final from? when time > from) {
      wait = time - from;
    } else {
      wait = _rest(time) == Duration.zero ? _second : _rest(time);
    }
    _timer = Timer(wait, _tick);
  }

  static Duration _rest(Duration time) =>
      Duration(microseconds: time.inMicroseconds % _second.inMicroseconds);

  void _tick() {
    _timer = null;
    // Nobody has seen the last one. The next paint starts it again.
    if (!_painted) return;
    _painted = false;
    setState(() => _count++);
    _schedule();
  }

  void _onPaint() {
    _painted = true;
    if (_timer != null || _ended) return;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _timer != null) return;
      _schedule();
      if (_timer != null) setState(() => _count++);
    }, debugLabel: 'SecondsBuilder.resume');
  }

  @override
  Widget build(BuildContext context) => _PaintWatch(
    count: _count,
    onPaint: _onPaint,
    child: widget.builder(context, _time),
  );
}

/// Tells when its child is painted, at least once for every new [count].
class _PaintWatch extends SingleChildRenderObjectWidget {
  const _PaintWatch({
    required this.count,
    required this.onPaint,
    required super.child,
  });

  final int count;
  final VoidCallback onPaint;

  @override
  _RenderPaintWatch createRenderObject(BuildContext context) =>
      _RenderPaintWatch(count, onPaint);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderPaintWatch renderObject,
  ) => renderObject
    ..count = count
    ..onPaint = onPaint;
}

class _RenderPaintWatch extends RenderProxyBox {
  _RenderPaintWatch(this._count, this.onPaint);

  int _count;
  set count(int value) {
    if (_count == value) return;
    _count = value;
    markNeedsPaint();
  }

  VoidCallback onPaint;

  @override
  void paint(PaintingContext context, Offset offset) {
    super.paint(context, offset);
    onPaint();
  }
}
