import 'dart:collection';

import '../api/timeline.dart';

/// The items of a timeline as they are at one moment.
///
/// A long chat shares its front between all lists that were ever made of it:
/// items are only added behind it, where the older lists do not look. A new list
/// therefore costs as much as its back, not as much as the chat.
final class ItemList extends ListBase<TimelineItem> {
  ItemList(this._front, this._back) : _frontLength = _front.length;

  final List<TimelineItem> _front;
  final int _frontLength;
  final List<TimelineItem> _back;

  /// Whether [other] shows the same. This compares no more than the backs, so
  /// it can miss that two lists with other fronts are equal.
  bool isSameAs(List<TimelineItem> other) {
    if (other is! ItemList ||
        !identical(_front, other._front) ||
        _frontLength != other._frontLength ||
        _back.length != other._back.length) {
      return false;
    }
    for (var i = 0; i < _back.length; i++) {
      if (!identical(_back[i], other._back[i])) return false;
    }
    return true;
  }

  @override
  int get length => _frontLength + _back.length;

  @override
  TimelineItem operator [](int index) =>
      index < _frontLength ? _front[index] : _back[index - _frontLength];

  @override
  set length(int _) => _refuse();

  @override
  void operator []=(int index, TimelineItem value) => _refuse();

  static Never _refuse() =>
      throw UnsupportedError('The items of a timeline cannot be changed');
}
