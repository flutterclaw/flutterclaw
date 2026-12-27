import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../app/refresh_apple.dart';
import '../../controls/feedback/spinner.dart';
import '../../foundation/metrics.dart';
import '../../foundation/theme.dart';
import 'controller.dart';
import 'entrance.dart';
import 'jump_button.dart';
import 'position.dart';
import 'viewport.dart';

export 'controller.dart' show FcReadingPlace, FcTranscriptController;

/// The messages of a conversation.
///
/// At the end it follows what is added and what grows, in the same frame.
/// Anywhere else nothing moves what is being read: older messages that load, a
/// reply that grows, a fold that opens, a picture that arrives, the keyboard,
/// or another width. Only messages near the screen exist, however long the
/// conversation is.
///
/// It fills its space and lets content scroll below the bars that
/// `MediaQuery.paddingOf` tells about.
class FcTranscript extends StatefulWidget {
  const FcTranscript({
    required this.ids,
    required this.itemBuilder,
    this.controller,
    this.gap,
    this.countsAsNew,
    this.hasOlder = false,
    this.onLoadOlder,
    this.empty,
    super.key,
  });

  /// From the oldest to the newest, each once. A message keeps its id.
  final List<String> ids;

  final Widget Function(BuildContext context, String id) itemBuilder;

  final FcTranscriptController? controller;

  /// The space between two messages. Six steps without it.
  final double Function(String above, String below)? gap;

  /// Whether a message that is added counts for the button that leads to the
  /// end. All do without it.
  final bool Function(String id)? countsAsNew;

  /// Whether there are messages before the first one.
  final bool hasOlder;

  /// Called once when the reader comes near the first message.
  final VoidCallback? onLoadOlder;

  /// Shown while there are no messages.
  final Widget? empty;

  /// Keeps the widget of [context] where it is on the screen while the message
  /// around it changes its size. A fold calls this before it opens.
  static void keepStill(BuildContext context) {
    final scope = context.getInheritedWidgetOfExactType<_TranscriptScope>();
    final box = context.findRenderObject();
    if (scope != null && box is RenderBox) {
      scope.state._position?.keepStill(box);
    }
  }

  /// What a message wants to remember while it is scrolled away, like an open
  /// fold. Null outside of a transcript.
  static Map<Object, Object>? memoryOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<_TranscriptScope>()?.state._memory;

  @override
  State<FcTranscript> createState() => _FcTranscriptState();
}

class _FcTranscriptState extends State<FcTranscript>
    implements TranscriptActions {
  late final _scroll = _Scroll(_onSettled);
  final _memory = <Object, Object>{};

  /// Where each message is in the list.
  var _index = const <String, int>{};

  /// The first message below the point where offsets are zero. Messages before
  /// it are laid out upward from there, so that adding at either end moves
  /// nothing.
  var _split = 0;

  /// Changes when the split moves, which starts the list anew.
  var _generation = 0;

  /// Messages that rise into their place when they are built.
  final _entering = <String>{};

  var _unseen = 0;
  var _away = false;
  String? _askedFor;

  late SliverChildDelegate _above;
  late SliverChildDelegate _below;

  TranscriptPosition? get _position =>
      _scroll.hasClients ? _scroll.position as TranscriptPosition : null;

  @override
  void initState() {
    super.initState();
    widget.controller?.attach(this);
    _indexIds();
    final place = widget.controller?.initialPlace;
    _scroll.opening = place;
    _open(place);
    _makeDelegates();
  }

  @override
  void didUpdateWidget(FcTranscript oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller?.detach(this);
      widget.controller?.attach(this);
    }
    if (!listEquals(oldWidget.ids, widget.ids)) _onIds(oldWidget.ids);
    _makeDelegates();
  }

  @override
  void dispose() {
    widget.controller?.detach(this);
    _scroll.dispose();
    super.dispose();
  }

  void _indexIds() =>
      _index = {for (final (index, id) in widget.ids.indexed) id: index};

  /// Decides around which message the list is laid out.
  void _open(FcReadingPlace? place) {
    final index = place == null ? null : _index[place.id];
    _split = index ?? widget.ids.length;
    _generation++;
    _entering.clear();
    _scroll.opening = index == null ? null : place;
    _position?.open(index == null ? null : _scroll.pixelsFor(place!));
  }

  void _onIds(List<String> before) {
    final old = _index;
    _indexIds();
    // Messages that arrive after the page has opened are how it opens.
    if (before.isEmpty) return _open(widget.controller?.initialPlace);

    // The split stays between the same messages, or the nearest that are left.
    var split = 0;
    for (var i = _split - 1; i >= 0; i--) {
      if (_index[before[i]] case final index?) {
        split = index + 1;
        break;
      }
    }
    if (split == 0) {
      final next = before.skip(_split).map((id) => _index[id]).nonNulls;
      if (next.isEmpty) return _open(null);
      split = next.first;
    }
    _split = split;

    var added = 0;
    final following = _position?.following ?? true;
    for (final id in widget.ids.reversed) {
      if (old.containsKey(id)) break;
      if (following) _entering.add(id);
      if (widget.countsAsNew?.call(id) ?? true) added++;
    }
    if (!following) {
      _unseen += added;
    } else if (_entering.isNotEmpty && !context.fc.motion.reduced) {
      _position?.slide();
    }
  }

  void _makeDelegates() {
    final count = widget.ids.length;
    _above = SliverChildBuilderDelegate(
      (context, index) => _item(_split - 1 - index),
      childCount: _split,
      findChildIndexCallback: (key) {
        final index = _index[(key as ValueKey<String>).value];
        return index == null || index >= _split ? null : _split - 1 - index;
      },
      addRepaintBoundaries: false,
      addSemanticIndexes: false,
    );
    _below = SliverChildBuilderDelegate(
      (context, index) => _item(_split + index),
      childCount: count - _split,
      findChildIndexCallback: (key) {
        final index = _index[(key as ValueKey<String>).value];
        return index == null || index < _split ? null : index - _split;
      },
      addRepaintBoundaries: false,
      addSemanticIndexes: false,
    );
  }

  Widget _item(int index) {
    final id = widget.ids[index];
    final next = index + 1 < widget.ids.length ? widget.ids[index + 1] : null;
    return TranscriptItem(
      key: ValueKey(id),
      id: id,
      position: _position!,
      child: Builder(
        builder: (context) {
          final margin = FcWidth.of(context).margin;
          final insets = MediaQuery.paddingOf(context);
          return Padding(
            // The gap belongs to the message above it: then the first message
            // does not change when an older one comes before it.
            padding: EdgeInsets.only(
              left: margin + insets.left,
              right: margin + insets.right,
              bottom: next == null
                  ? 0
                  : widget.gap?.call(id, next) ?? FcSpace.x6,
            ),
            child: Align(
              alignment: Alignment.topCenter,
              heightFactor: 1,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: FcSpace.column),
                child: SizedBox(
                  width: double.infinity,
                  child: Entrance(
                    play: () => _entering.remove(id),
                    child: MediaQuery.removePadding(
                      context: context,
                      removeLeft: true,
                      removeTop: true,
                      removeRight: true,
                      removeBottom: true,
                      child: widget.itemBuilder(context, id),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  /// After a frame in which the content or the position changed.
  void _onSettled() {
    final position = _position;
    if (!mounted || position == null || !position.hasContentDimensions) return;
    final away =
        !position.following &&
        position.distance > position.viewportDimension * 0.25;
    final unseen = position.following ? 0 : _unseen;
    if (away != _away || unseen != _unseen || unseen > 0 != _showsUnseen) {
      setState(() {
        _away = away;
        _unseen = unseen;
      });
      _showsUnseen = unseen > 0;
      widget.controller?.changed();
    }
    final first = widget.ids.firstOrNull;
    if (widget.hasOlder &&
        first != null &&
        first != _askedFor &&
        position.pixels - position.minScrollExtent <
            position.viewportDimension * 1.5) {
      _askedFor = first;
      widget.onLoadOlder?.call();
    }
  }

  var _showsUnseen = false;

  @override
  bool get atEnd => !_away;

  @override
  int get unseen => _unseen;

  @override
  FcReadingPlace? get place => switch (_position?.place) {
    (:final id, :final offset) => FcReadingPlace(id, offset: offset),
    null => null,
  };

  @override
  void toEnd({required bool animate}) {
    final position = _position;
    if (position == null) return;
    final glide = animate && !context.fc.motion.reduced;
    if (position.distance <= position.viewportDimension * 2.5) {
      return position.toEnd(animate: glide);
    }
    // Too far to scroll through: start again close to the end.
    setState(() {
      _open(null);
      _makeDelegates();
    });
    if (glide) position.glideIn();
  }

  @override
  void show(FcReadingPlace place) {
    if (!_index.containsKey(place.id)) return;
    setState(() {
      _open(place);
      _makeDelegates();
    });
  }

  bool _onScroll(ScrollUpdateNotification notification) {
    // Pulling the text down puts the keyboard away.
    if (notification.depth == 0 &&
        notification.dragDetails != null &&
        notification.scrollDelta! < 0 &&
        MediaQuery.viewInsetsOf(context).bottom > 0) {
      FocusManager.instance.primaryFocus?.unfocus();
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final insets = MediaQuery.paddingOf(context);
    _scroll.topInset = insets.top + FcSpace.x3;
    _position?.topInset = _scroll.topInset;
    if (widget.ids.isEmpty) return widget.empty ?? const SizedBox.expand();

    Widget list = NotificationListener<ScrollUpdateNotification>(
      onNotification: _onScroll,
      child: Scrollable(
        controller: _scroll,
        physics: const AlwaysScrollableScrollPhysics(),
        viewportBuilder: (context, offset) => TranscriptViewport(
          offset: offset as TranscriptPosition,
          center: ValueKey(('below', _generation)),
          slivers: [
            SliverToBoxAdapter(
              child: SizedBox(
                height:
                    insets.top + (widget.hasOlder ? FcSpace.x12 : FcSpace.x4),
                child: widget.hasOlder
                    ? const Align(
                        alignment: Alignment.bottomCenter,
                        child: Padding(
                          padding: EdgeInsets.only(bottom: FcSpace.x4),
                          child: FcSpinner(),
                        ),
                      )
                    : null,
              ),
            ),
            TranscriptSliver(
              key: ValueKey(('above', _generation)),
              delegate: _above,
              position: offset,
            ),
            TranscriptSliver(
              key: ValueKey(('below', _generation)),
              delegate: _below,
              position: offset,
            ),
            SliverToBoxAdapter(
              child: SizedBox(height: insets.bottom + FcSpace.x4),
            ),
          ],
        ),
      ),
    );
    if (context.fc.isApple) {
      list = AppleScrollbar(controller: _scroll, child: list);
    }
    return _TranscriptScope(
      state: this,
      child: Stack(
        fit: StackFit.expand,
        children: [
          list,
          Positioned(
            left: insets.left,
            right: insets.right,
            bottom: insets.bottom + FcSpace.x2,
            child: Center(
              heightFactor: 1,
              child: JumpButton(
                shown: _away || _unseen > 0,
                unseen: _unseen,
                onPressed: () => toEnd(animate: true),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TranscriptScope extends InheritedWidget {
  const _TranscriptScope({required this.state, required super.child});

  final _FcTranscriptState state;

  @override
  bool updateShouldNotify(_TranscriptScope oldWidget) => false;
}

final class _Scroll extends ScrollController {
  _Scroll(this.onSettled);

  final VoidCallback onSettled;
  FcReadingPlace? opening;
  double topInset = 0;

  double pixelsFor(FcReadingPlace place) => -topInset - place.offset;

  @override
  ScrollPosition createScrollPosition(
    ScrollPhysics physics,
    ScrollContext context,
    ScrollPosition? oldPosition,
  ) {
    final position = TranscriptPosition(
      physics: physics,
      context: context,
      onSettled: onSettled,
      oldPosition: oldPosition,
    )..topInset = topInset;
    if (oldPosition == null && opening != null) {
      position.open(pixelsFor(opening!));
    }
    return position;
  }
}
