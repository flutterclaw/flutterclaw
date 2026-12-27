import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// Owns the [WidgetStatesController] of a control and rebuilds only when what
/// [select] takes from the states changes.
///
/// Material buttons change their controller while they are built, when they become
/// selected or disabled. A plain listener that calls setState then throws, so a
/// change during a build is applied after the frame.
class StatesBuilder<T> extends StatefulWidget {
  const StatesBuilder({required this.select, required this.builder, super.key});

  final T Function(Set<WidgetState> states) select;

  /// Hands the controller to the control and draws with the selected value.
  final Widget Function(
    BuildContext context,
    WidgetStatesController controller,
    T value,
  )
  builder;

  @override
  State<StatesBuilder<T>> createState() => _StatesBuilderState<T>();
}

class _StatesBuilderState<T> extends State<StatesBuilder<T>> {
  final _controller = WidgetStatesController();
  late T _value = widget.select(_controller.value);

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onChange);
  }

  void _onChange() {
    if (widget.select(_controller.value) == _value) return;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      SchedulerBinding.instance.addPostFrameCallback((_) => _apply());
    } else {
      _apply();
    }
  }

  void _apply() {
    if (!mounted) return;
    final next = widget.select(_controller.value);
    if (next != _value) setState(() => _value = next);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      widget.builder(context, _controller, _value);
}
