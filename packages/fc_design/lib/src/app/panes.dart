import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import '../foundation/metrics.dart';
import '../foundation/theme.dart';
import 'held_insets.dart';
import 'layout.dart';
import 'native/native_chrome.dart';
import 'pane_material.dart';
import 'route.dart';
import 'shell_scope.dart';

/// A list and what was chosen from it: side by side when there is room, one at a
/// time when there is not.
///
/// Alone, the details come and go like any page of the platform, with its back
/// gesture. All panes keep their state when the window changes.
class FcPanes extends StatefulWidget {
  const FcPanes({
    required this.list,
    required this.empty,
    this.details = const [],
    this.inspector,
    this.onBack,
    super.key,
  });

  final Widget list;

  /// What was chosen, and the pages opened from there, the top one last. Give
  /// each a key that identifies what it shows.
  final List<Widget> details;

  /// Next to the details, on the largest windows only.
  final Widget? inspector;

  /// Stands in for [details] next to the list while nothing is chosen.
  final Widget empty;

  /// The user went back from the last of [details]. The app must then build this
  /// widget without it.
  final VoidCallback? onBack;

  /// Whether the detail is shown next to the list, below or at the place where
  /// `FcPanes` is built. A list then marks its chosen row.
  static bool isSplit(BuildContext context) => FcLayout.of(context).split;

  /// Whether there is room for an [inspector]. Without it the app offers the same
  /// as a page or a sheet.
  static bool showsInspector(BuildContext context) {
    final layout = FcLayout.of(context);
    if (!layout.split || layout.fold != null) return false;
    // The window as the shell sees it. A pane only knows its own size, and the
    // sidebar of the system is reported as an inset.
    final window = ShellScope.maybeOf(context)?.outer ?? MediaQuery.of(context);
    final inset = Directionality.of(context) == TextDirection.ltr
        ? window.padding.left
        : window.padding.right;
    return _hasInspector(
      window.size.width - math.max(layout.navigation.width, inset),
      layout,
    );
  }

  static bool _hasInspector(double room, FcLayout layout) =>
      layout.width == FcWidth.large &&
      room - _listWidth - _inspectorWidth >= _narrowestDetail;

  static const double _listWidth = 360;
  static const double _inspectorWidth = 320;
  static const double _narrowestDetail = 360;

  @override
  State<FcPanes> createState() => _FcPanesState();
}

class _FcPanesState extends State<FcPanes> {
  final _list = GlobalKey();
  final _stack = GlobalKey<NavigatorState>();
  final _nested = GlobalKey<NavigatorState>();

  /// One key per detail, so that the same detail moves between the layouts while
  /// another one starts afresh.
  final List<GlobalKey> _keys = [];

  /// How many details the user has left without the app having said so yet.
  int _left = 0;

  int get _shown => widget.details.length - _left;

  /// The pages inside keep their insets below a sheet, so the panes have to as well.
  final _insets = HeldInsets();
  Listenable? _settled;

  @override
  void initState() {
    super.initState();
    _keys.addAll([for (final _ in widget.details) GlobalKey()]);
  }

  @override
  void didUpdateWidget(FcPanes oldWidget) {
    super.didUpdateWidget(oldWidget);
    final before = oldWidget.details;
    final now = widget.details;
    var changed = before.length != now.length;
    for (var i = 0; i < now.length; i++) {
      if (i >= _keys.length) {
        _keys.add(GlobalKey());
      } else if (!Widget.canUpdate(before[i], now[i])) {
        _keys[i] = GlobalKey();
        changed = true;
      }
    }
    _keys.length = now.length;
    if (changed) _left = 0;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final settled = context.fc.language == DesignLanguage.glass
        ? NativeChromeScope.maybeOf(context)?.settled
        : null;
    if (settled == _settled) return;
    _settled?.removeListener(_onSettled);
    _settled = settled?..addListener(_onSettled);
    _insets.forget();
  }

  @override
  void dispose() {
    _settled?.removeListener(_onSettled);
    super.dispose();
  }

  void _onSettled() {
    if (_insets.settled()) setState(() {});
  }

  void _onRemoved(Page<Object?> page) {
    // Also called for pages the app has taken away itself.
    if (page.key != ValueKey(_shown - 1)) return;
    // Until the app rebuilds without it, or the page would come back.
    setState(() => _left++);
    widget.onBack?.call();
  }

  /// [covered] by another page of the same navigator.
  Widget _pane(
    int index,
    Widget child, {
    GlobalKey? key,
    bool covered = false,
    double? start,
    double? width,
    bool split = false,
    VoidCallback? onBack,
  }) => FcPaneScope(
    index: index,
    start: start,
    width: width,
    split: split,
    covers: index > 0 && !split,
    onBack: onBack,
    child: key == null
        ? child
        : _SemanticsReset(key: key, covered: covered, child: child),
  );

  @override
  Widget build(BuildContext context) {
    final layout = FcLayout.of(context);
    return FcLayoutScope(
      // A pane reports its own size, so the answer has to come from here.
      layout: layout,
      child: FcActiveScope(
        active: FcActiveScope.of(context),
        child: layout.split ? _buildSplit(layout) : _buildStack(context),
      ),
    );
  }

  Widget _buildStack(BuildContext context) {
    final canPop = ModalRoute.canPopOf(context) ?? false;
    return _navigator(_stack, [
      fcPage(
        key: const ValueKey('list'),
        child: _pane(
          0,
          widget.list,
          key: _list,
          covered: _shown > 0,
          onBack: canPop ? () => Navigator.maybePop(context) : null,
        ),
      ),
      for (var i = 0; i < _shown; i++)
        fcPage(
          key: ValueKey(i),
          child: _pane(
            1,
            widget.details[i],
            key: _keys[i],
            covered: i < _shown - 1,
          ),
        ),
    ]);
  }

  Widget _navigator(GlobalKey<NavigatorState> key, List<Page<Object?>> pages) =>
      NavigatorPopHandler<Object?>(
        // The back button is for the destination that is on the screen.
        enabled: Visibility.of(context),
        onPopWithResult: (_) => key.currentState?.maybePop(),
        child: HeroControllerScope.none(
          child: Navigator(key: key, onDidRemovePage: _onRemoved, pages: pages),
        ),
      );

  Widget _buildSplit(FcLayout layout) => LayoutBuilder(
    builder: (context, constraints) {
      final media = _settled == null
          ? MediaQuery.of(context)
          : _insets.of(
              MediaQuery.of(context),
              active: FcActiveScope.of(context),
            );
      final padding = media.padding;
      final ltr = Directionality.of(context) == TextDirection.ltr;
      final startInset = ltr ? padding.left : padding.right;
      final total = constraints.maxWidth;
      // Where this widget begins, from the start edge of the window.
      final offset = media.size.width - total;
      final fold = layout.fold;
      final listWidth = switch (fold) {
        final fold? =>
          (ltr ? fold.left : media.size.width - fold.right) - offset,
        null => startInset + FcPanes._listWidth,
      };
      final gap = fold?.width ?? 0;
      final inspector =
          fold == null && FcPanes._hasInspector(total - startInset, layout)
          ? widget.inspector
          : null;
      final inspectorWidth = inspector == null ? 0.0 : FcPanes._inspectorWidth;
      final detailWidth = total - listWidth - gap - inspectorWidth;

      final apple = context.fc.isApple;
      // Margins and columns inside follow the width of the pane. A screen reader
      // goes through one after the other: without a node around it, a page in one
      // of them would silence the others, like a dialog does.
      Widget inset(
        Widget child, {
        required double width,
        bool start = true,
        bool end = true,
      }) => MediaQuery(
        data: media
            .copyWith(size: Size(width, media.size.height))
            .removePadding(
              removeLeft: ltr ? start : end,
              removeRight: ltr ? end : start,
            ),
        child: Semantics(
          container: true,
          explicitChildNodes: true,
          child: apple
              ? child
              : MaterialPane(
                  // The rail has space of its own at its end.
                  start: start || offset == 0 ? MaterialPane.gap : 0,
                  end: end ? 0 : MaterialPane.gap,
                  child: child,
                ),
        ),
      );
      final hasDetail = _shown > 0;
      return Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: listWidth,
            child: inset(
              width: listWidth - startInset,
              start: false,
              _pane(
                0,
                widget.list,
                key: _list,
                split: true,
                start: offset,
                width: listWidth,
              ),
            ),
          ),
          if (gap > 0) SizedBox(width: gap),
          SizedBox(
            width: detailWidth,
            child: _Divided(
              child: inset(
                width: detailWidth,
                end: inspector != null,
                // What was chosen changes in place; only what is opened from there
                // comes as another page.
                _navigator(_nested, [
                  for (var i = 0; i < math.max(1, _shown); i++)
                    fcPage(
                      key: ValueKey(i),
                      child: _pane(
                        1,
                        hasDetail ? widget.details[i] : widget.empty,
                        key: hasDetail ? _keys[i] : null,
                        covered: i < _shown - 1,
                        split: true,
                        start: offset + listWidth + gap,
                        width: detailWidth,
                      ),
                    ),
                ]),
              ),
            ),
          ),
          if (inspector != null)
            SizedBox(
              width: inspectorWidth,
              child: _Divided(
                child: inset(
                  width: inspectorWidth,
                  end: false,
                  _pane(
                    2,
                    inspector,
                    split: true,
                    start: offset + total - inspectorWidth,
                    width: inspectorWidth,
                  ),
                ),
              ),
            ),
        ],
      );
    },
  );
}

/// Forgets what a screen reader was told about a page once another one covers it,
/// and when it moves to another place in the tree.
///
/// Flutter 3.50 leaves a page connected to the nodes around it while another one or
/// a menu covers it. When the page then moves, those nodes are gone and the next
/// update of the semantics fails.
class _SemanticsReset extends SingleChildRenderObjectWidget {
  const _SemanticsReset({required this.covered, super.key, super.child});

  final bool covered;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderSemanticsReset(covered);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderSemanticsReset renderObject,
  ) => renderObject.covered = covered;
}

class _RenderSemanticsReset extends RenderProxyBox {
  _RenderSemanticsReset(this._covered);

  bool _covered;
  set covered(bool value) {
    if (value == _covered) return;
    _covered = value;
    if (value) clearSemantics();
  }

  @override
  void detach() {
    clearSemantics();
    super.detach();
  }
}

/// The hairline between two panes of iOS. Android has the ground between them.
class _Divided extends StatelessWidget {
  const _Divided({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => context.fc.isApple
      ? DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            border: BorderDirectional(
              start: BorderSide(color: context.colors.line, width: 0.5),
            ),
          ),
          child: child,
        )
      : child;
}
