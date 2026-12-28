import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../controls/button.dart';
import '../../controls/feedback/spinner.dart';
import '../../controls/overlays/overlay.dart';
import '../../foundation/colors.dart';
import '../../foundation/icons.dart';
import '../../foundation/metrics.dart';
import '../../foundation/motion.dart';
import '../../foundation/theme.dart';
import '../../foundation/whole_words.dart';
import '../quiet.dart';
import '../strings.dart';
import 'attachment.dart';

/// Shows pictures on the whole screen, one at a time.
///
/// Pinch or tap twice to look closer, swipe or use the arrow keys for the next
/// one, pull down, tap the cross or press Escape to leave.
Future<void> showFcPictures(
  BuildContext context, {
  required List<FcAttachment> pictures,
  int initial = 0,
  ValueChanged<FcAttachment>? onShare,
}) {
  final navigator = Navigator.of(context, rootNavigator: true);
  final surroundings = Surroundings.of(context, navigator);
  // Pictures are looked at in the dark, whatever the rest of the app does.
  final fc = context.fc.copyWith(
    colors: FcColors.ios(
      brightness: Brightness.dark,
      highContrast: context.colors.highContrast,
    ),
  );
  return navigator.push(
    PageRouteBuilder<void>(
      opaque: false,
      fullscreenDialog: true,
      transitionDuration: const Duration(milliseconds: 220),
      reverseTransitionDuration: const Duration(milliseconds: 180),
      pageBuilder: (context, _, _) => surroundings.wrap(
        FcTheme(
          data: fc,
          child: _Viewer(
            pictures: pictures,
            initial: initial,
            onShare: onShare,
          ),
        ),
      ),
      transitionsBuilder: (context, animation, _, child) => FadeTransition(
        opacity: animation,
        child: fc.motion.reduced
            ? child
            : ScaleTransition(
                scale: animation.drive(
                  Tween<double>(
                    begin: 0.94,
                    end: 1,
                  ).chain(CurveTween(curve: Curves.easeOutCubic)),
                ),
                child: child,
              ),
      ),
    ),
  );
}

class _Viewer extends StatefulWidget {
  const _Viewer({
    required this.pictures,
    required this.initial,
    required this.onShare,
  });

  final List<FcAttachment> pictures;
  final int initial;
  final ValueChanged<FcAttachment>? onShare;

  @override
  State<_Viewer> createState() => _ViewerState();
}

class _ViewerState extends State<_Viewer> {
  late final _pages = PageController(initialPage: widget.initial);
  late var _index = widget.initial;
  var _zoomed = false;
  var _bars = true;
  var _pulled = 0.0;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _go(int step) {
    final next = _index + step;
    if (next < 0 || next >= widget.pictures.length) return;
    _pages.jumpToPage(next);
  }

  void _onPullEnd(DragEndDetails details) {
    if (_pulled.abs() > 90 || details.primaryVelocity!.abs() > 700) {
      Navigator.of(context).pop();
    } else {
      setState(() => _pulled = 0);
    }
  }

  @override
  Widget build(BuildContext context) {
    // The next picture is where the pages come from.
    final right = Directionality.of(context) == TextDirection.ltr ? 1 : -1;
    final colors = context.colors;
    final insets = MediaQuery.paddingOf(context);
    final words = context.chatStrings;
    final count = widget.pictures.length;
    final share = widget.onShare;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () => _go(-right),
        const SingleActivator(LogicalKeyboardKey.arrowRight): () => _go(right),
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.maybePop(context),
      },
      child: Focus(
        autofocus: true,
        child: AnnotatedRegion<SystemUiOverlayStyle>(
          value: SystemUiOverlayStyle.light,
          child: ColoredBox(
            color: colors.page.withValues(
              alpha: (1 - _pulled.abs() / 500).clamp(0.4, 1),
            ),
            child: Stack(
              fit: StackFit.expand,
              children: [
                GestureDetector(
                  onTap: () => setState(() => _bars = !_bars),
                  onVerticalDragUpdate: _zoomed
                      ? null
                      : (drag) => setState(() => _pulled += drag.delta.dy),
                  onVerticalDragEnd: _zoomed ? null : _onPullEnd,
                  excludeFromSemantics: true,
                  child: Transform.translate(
                    offset: Offset(0, _pulled),
                    child: PageView.builder(
                      controller: _pages,
                      physics: _zoomed
                          ? const NeverScrollableScrollPhysics()
                          : null,
                      itemCount: count,
                      onPageChanged: (index) => setState(() {
                        _index = index;
                        _zoomed = false;
                      }),
                      itemBuilder: (context, index) => _Zoom(
                        picture: widget.pictures[index],
                        onZoom: (value) {
                          if (value != _zoomed) {
                            setState(() => _zoomed = value);
                          }
                        },
                      ),
                    ),
                  ),
                ),
                Positioned(
                  left: insets.left + FcSpace.x2,
                  right: insets.right + FcSpace.x2,
                  top: insets.top + FcSpace.x1,
                  child: _Bars(
                    // A screen reader cannot tap the picture to get them back.
                    shown:
                        MediaQuery.accessibleNavigationOf(context) ||
                        (_bars && _pulled == 0),
                    child: Row(
                      children: [
                        FcIconButton(
                          icon: FcIcon.close,
                          label: words.close,
                          kind: FcButtonKind.secondary,
                          tint: quietTint(colors),
                          onPressed: () => Navigator.of(context).pop(),
                        ),
                        Expanded(
                          child: count < 2
                              ? const SizedBox.shrink()
                              : Semantics(
                                  liveRegion: true,
                                  child: WholeWords(
                                    words.position(_index + 1, count),
                                    textAlign: TextAlign.center,
                                    style: context.type.headline.copyWith(
                                      color: colors.text,
                                    ),
                                  ),
                                ),
                        ),
                        if (share != null)
                          FcIconButton(
                            icon: FcIcon.share,
                            label: words.share,
                            kind: FcButtonKind.secondary,
                            tint: quietTint(colors),
                            onPressed: () => share(widget.pictures[_index]),
                          )
                        else
                          // Keeps the number in the middle.
                          SizedBox(width: context.fc.target),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Bars extends StatelessWidget {
  const _Bars({required this.shown, required this.child});

  final bool shown;
  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedOpacity(
    opacity: shown ? 1 : 0,
    duration: context.fc.motion.duration(FcMove.fade),
    child: IgnorePointer(ignoring: !shown, child: child),
  );
}

class _Zoom extends StatefulWidget {
  const _Zoom({required this.picture, required this.onZoom});

  final FcAttachment picture;
  final ValueChanged<bool> onZoom;

  @override
  State<_Zoom> createState() => _ZoomState();
}

class _ZoomState extends State<_Zoom> with SingleTickerProviderStateMixin {
  static const _close = 2.5;

  final _view = TransformationController();
  late final _move = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 240),
  )..addListener(_onMove);
  late Matrix4 _from;
  late Matrix4 _to;
  var _tap = Offset.zero;
  var _isZoomed = false;

  @override
  void initState() {
    super.initState();
    _view.addListener(_report);
  }

  @override
  void dispose() {
    _move.dispose();
    _view.dispose();
    super.dispose();
  }

  void _report() {
    final zoomed = _view.value.getMaxScaleOnAxis() > 1.01;
    if (zoomed != _isZoomed) {
      setState(() => _isZoomed = zoomed);
      widget.onZoom(zoomed);
    }
  }

  void _onMove() {
    final t = Curves.easeOutCubic.transform(_move.value);
    _view.value = Matrix4Tween(begin: _from, end: _to).transform(t);
  }

  void _onDoubleTap() {
    _from = _view.value.clone();
    _to = _isZoomed
        ? Matrix4.identity()
        : (Matrix4.identity()
            ..translateByDouble(
              -_tap.dx * (_close - 1),
              -_tap.dy * (_close - 1),
              0,
              1,
            )
            ..scaleByDouble(_close, _close, _close, 1));
    if (context.fc.motion.reduced) {
      _view.value = _to;
    } else {
      _move.forward(from: 0);
    }
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    onDoubleTapDown: (details) => _tap = details.localPosition,
    onDoubleTap: _onDoubleTap,
    excludeFromSemantics: true,
    child: InteractiveViewer(
      transformationController: _view,
      // One finger turns the page until the picture is larger than the screen.
      panEnabled: _isZoomed,
      maxScale: 6,
      child: Center(
        child: Image(
          image: widget.picture.image!,
          semanticLabel: widget.picture.name,
          fit: BoxFit.contain,
          frameBuilder: (context, child, frame, wasSynchronous) =>
              frame == null && !wasSynchronous ? const FcSpinner() : child,
          errorBuilder: (context, _, _) => WholeWords(
            context.chatStrings.missingImage,
            style: context.type.body.copyWith(color: context.colors.text),
          ),
        ),
      ),
    ),
  );
}
