import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// What the screen reader stood on. The node itself is not kept while its page
/// cannot be heard, so it is found again by what it says and where it is.
@immutable
final class ReaderPlace {
  const ReaderPlace._(this._words, this._actions, this._center);

  final String _words;
  final int _actions;
  final Offset _center;

  /// A row that says something else by now, for example that nothing in it is
  /// unread, is still about here.
  static const double _near = 24;

  /// Whether a screen reader is told about the part of the screen marked with [tag].
  static bool isHeard(BuildContext context, SemanticsTag tag) {
    var isHeard = false;
    _visit(context, tag, (_, _) => isHeard = true);
    return isHeard;
  }

  /// Null when no screen reader is on, or when it is elsewhere.
  static ReaderPlace? now(BuildContext context, SemanticsTag tag) {
    final id = ServicesBinding.instance.accessibilityFocus.value;
    if (id == null) return null;
    ReaderPlace? place;
    _visit(context, tag, (node, here) {
      if (node.id == id) place = here;
    });
    return place;
  }

  /// The number of the node that says the same, or that is in the same place and
  /// can do the same.
  int? find(BuildContext context, SemanticsTag tag) {
    int? same;
    int? near;
    var toSame = double.infinity;
    var toNear = _near;
    _visit(context, tag, (node, here) {
      final distance = (here._center - _center).distance;
      if (here._words == _words && distance < toSame) {
        same = node.id;
        toSame = distance;
      } else if (here._actions == _actions && distance < toNear) {
        near = node.id;
        toNear = distance;
      }
    });
    return same ?? near;
  }

  static void _visit(
    BuildContext context,
    SemanticsTag tag,
    void Function(SemanticsNode node, ReaderPlace here) look,
  ) {
    final root = View.pipelineOwnerOf(context)
        .semanticsOwner
        ?.rootSemanticsNode;
    if (root == null) return;
    void visit(SemanticsNode node, Matrix4 parent, {required bool isInside}) {
      final inside = isInside || (node.tags?.contains(tag) ?? false);
      final transform = switch (node.transform) {
        final own? => parent.multiplied(own),
        null => parent,
      };
      if (inside) {
        final data = node.getSemanticsData();
        look(
          node,
          ReaderPlace._(
            '${data.label}\n${data.value}\n${data.tooltip}',
            data.actions,
            MatrixUtils.transformPoint(transform, node.rect.center),
          ),
        );
      }
      node.visitChildren((child) {
        visit(child, transform, isInside: inside);
        return true;
      });
    }

    visit(root, Matrix4.identity(), isInside: false);
  }
}
