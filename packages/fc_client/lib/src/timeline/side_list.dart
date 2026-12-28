import 'dart:collection';

import '../api/timeline.dart';

/// The items of a chat with some more between them.
///
/// The items are not copied, so that a long chat costs no more than a short one.
final class SideList extends ListBase<TimelineItem> {
  /// Each of [_sides] stands before the item with the index `at` of [_items].
  /// They have to be in order.
  SideList(this._items, this._sides);

  final List<TimelineItem> _items;
  final List<({int at, SideItem item})> _sides;

  @override
  int get length => _items.length + _sides.length;

  @override
  TimelineItem operator [](int index) {
    // There are only a few of them.
    for (var before = _sides.length; before > 0; before--) {
      final (:at, :item) = _sides[before - 1];
      final own = at + before - 1;
      if (index == own) return item;
      if (index > own) return _items[index - before];
    }
    return _items[index];
  }

  @override
  set length(int _) => _refuse();

  @override
  void operator []=(int index, TimelineItem value) => _refuse();

  static Never _refuse() =>
      throw UnsupportedError('The items of a timeline cannot be changed');
}
