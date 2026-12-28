import 'package:flutter/widgets.dart';

import '../../foundation/icons.dart';
import '../../foundation/motion.dart';
import '../../foundation/theme.dart';
import '../quiet.dart';
import '../transcript/transcript.dart';

/// A title that opens what is below it. The title stays where it is on the screen,
/// wherever in the conversation it stands.
///
/// The content does not exist while it is closed.
class Foldable extends StatefulWidget {
  const Foldable({
    required this.header,
    required this.body,
    this.id,
    this.initiallyOpen = false,
    this.onUnfold,
    super.key,
  });

  /// Remembers inside of a transcript whether it is open, also while the message
  /// is scrolled away. Null forgets.
  final Object? id;

  final bool initiallyOpen;

  /// Called when somebody opens it.
  final VoidCallback? onUnfold;

  /// Builds the title, which calls `toggle`.
  final Widget Function(BuildContext context, bool open, VoidCallback toggle)
  header;

  final WidgetBuilder body;

  @override
  State<Foldable> createState() => _FoldableState();
}

class _FoldableState extends State<Foldable>
    with SingleTickerProviderStateMixin {
  late final AnimationController _size;
  late bool _open;

  Object? get _key => widget.id == null ? null : ('fold', widget.id);

  @override
  void initState() {
    super.initState();
    final known = _key == null ? null : FcTranscript.memoryOf(context)?[_key];
    _open = known is bool ? known : widget.initiallyOpen;
    _size = AnimationController(
      vsync: this,
      value: _open ? 1 : 0,
      duration: const Duration(milliseconds: 280),
    )..addStatusListener(_onStatus);
  }

  @override
  void dispose() {
    _size.dispose();
    super.dispose();
  }

  void _onStatus(AnimationStatus status) {
    if (status == AnimationStatus.dismissed && mounted) setState(() {});
  }

  void _toggle() {
    FcTranscript.keepStill(context);
    setState(() => _open = !_open);
    if (_key case final key?) FcTranscript.memoryOf(context)?[key] = _open;
    if (_open) widget.onUnfold?.call();
    if (context.fc.motion.reduced) {
      _size.value = _open ? 1 : 0;
    } else {
      _open ? _size.forward() : _size.reverse();
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      widget.header(context, _open, _toggle),
      if (_open || !_size.isDismissed)
        SizeTransition(
          sizeFactor: _size.drive(CurveTween(curve: Curves.easeInOutCubic)),
          alignment: Alignment.topCenter,
          child: FadeTransition(
            opacity: _size.drive(CurveTween(curve: Curves.easeIn)),
            child: Builder(builder: widget.body),
          ),
        ),
    ],
  );
}

/// The arrow of something that folds: forward when closed, down when open.
class FoldArrow extends StatelessWidget {
  const FoldArrow({required this.open, this.size = 18, this.color, super.key});

  final bool open;

  /// On Android. See [arrowSize].
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final forward = Directionality.of(context) == TextDirection.ltr;
    return AnimatedRotation(
      turns: open ? (forward ? 0.25 : -0.25) : 0,
      duration: context.fc.motion.duration(FcMove.quick),
      curve: Curves.easeInOutCubic,
      child: FcIconView(
        FcIcon.next,
        size: arrowSize(context, material: size),
        color: color ?? context.colors.textSecondary,
      ),
    );
  }
}
