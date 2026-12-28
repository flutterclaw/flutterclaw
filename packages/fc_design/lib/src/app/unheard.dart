import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'reader_place.dart';

/// Forgets what a screen reader was told about [child] once it cannot be heard any
/// more, because something else covers it or stands in its place, and when it moves
/// to another place in the tree.
///
/// Flutter 3.50 leaves such a part connected to the nodes around it. When something
/// changes in it, or when it moves, the next update of the semantics fails and the
/// screen reader goes on with what is not on the screen any more.
class FcUnheard extends StatefulWidget {
  const FcUnheard({
    required this.isUnheard,
    required this.child,
    this.isPage = true,
    super.key,
  });

  final bool isUnheard;

  /// Whether [child] is a page that others come to lie on. When they are gone, the
  /// screen reader goes on where it was.
  final bool isPage;

  final Widget child;

  @override
  State<FcUnheard> createState() => _FcUnheardState();
}

class _FcUnheardState extends State<FcUnheard> {
  /// On the nodes of this page, to tell them from those of others.
  late final _tag = SemanticsTag('FcUnheard ${widget.key}');
  ReaderPlace? _place;
  Timer? _timer;

  /// Android moves the focus itself when a page has gone, and would overrule us.
  /// Flutter waits for 300 ms before it sends its own wish.
  static const _androidIsDone = Duration(milliseconds: 350);

  @override
  void didUpdateWidget(FcUnheard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isUnheard == oldWidget.isUnheard || !widget.isPage) return;
    _timer?.cancel();
    if (widget.isUnheard) {
      _place = ReaderPlace.now(context, _tag);
    } else if (_place != null) {
      _awaitTurn();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  /// Until the page above has left the screen, nothing here can be heard.
  void _awaitTurn() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!mounted || widget.isUnheard) return;
    if (!ReaderPlace.isHeard(context, _tag)) return _awaitTurn();
    _timer = Timer(
      defaultTargetPlatform == TargetPlatform.android
          ? _androidIsDone
          : Duration.zero,
      _goBack,
    );
  }, debugLabel: 'FcUnheard.awaitTurn');

  void _goBack() {
    final id = _place?.find(context, _tag);
    _place = null;
    if (id == null) return;
    unawaited(
      SystemChannels.accessibility.send(
        const FocusSemanticEvent().toMap(nodeId: id),
      ),
    );
  }

  @override
  Widget build(BuildContext context) =>
      _Unheard(isUnheard: widget.isUnheard, tag: _tag, child: widget.child);
}

class _Unheard extends SingleChildRenderObjectWidget {
  const _Unheard({
    required this.isUnheard,
    required this.tag,
    required super.child,
  });

  final bool isUnheard;
  final SemanticsTag tag;

  @override
  _RenderUnheard createRenderObject(BuildContext context) =>
      _RenderUnheard(tag, isUnheard);

  @override
  void updateRenderObject(BuildContext context, _RenderUnheard renderObject) =>
      renderObject.isUnheard = isUnheard;
}

class _RenderUnheard extends RenderProxyBox {
  _RenderUnheard(this._tag, this._isUnheard);

  final SemanticsTag _tag;
  bool _isUnheard;
  set isUnheard(bool value) {
    if (value == _isUnheard) return;
    _isUnheard = value;
    if (value) clearSemantics();
  }

  @override
  void describeSemanticsConfiguration(SemanticsConfiguration config) {
    super.describeSemanticsConfiguration(config);
    config.addTagForChildren(_tag);
  }

  @override
  void detach() {
    clearSemantics();
    super.detach();
  }
}
